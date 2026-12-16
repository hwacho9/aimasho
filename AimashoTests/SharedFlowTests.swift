#if DEBUG
import XCTest
@testable import Aimasho

final class SharedFlowTests: XCTestCase {
    @MainActor
    func testFirebaseEmulatorRoundTrip() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1",
                          "Start the local Firebase emulators and set AIMASHO_EMULATOR_HOST=127.0.0.1")
        try await exerciseSharing(ownerService: FirebaseDiaryService.forTestingEmulator(),
                                  guestService: FirebaseDiaryService.forTestingEmulator())
    }

    @MainActor
    func testTwoFriendsSharePhotosAndDecorateTheSameHour() async throws {
        let server = MemoryDiaryServer()
        try await exerciseSharing(ownerService: MemoryClient(uid: "owner", server: server),
                                  guestService: MemoryClient(uid: "guest", server: server))
        XCTAssertEqual(server.conflicts, 1)
    }

    /// Both clients have separate on-disk archives. Only the transport changes between tests.
    @MainActor
    private func exerciseSharing(ownerService: any DiaryService, guestService: any DiaryService) async throws {
        guard UserDefaults.diaryPreferences !== UserDefaults.standard else {
            return XCTFail("The sharing test requires an isolated companion directory")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = try client(in: root.appendingPathComponent("owner.json"), service: ownerService)
        let guest = try client(in: root.appendingPathComponent("guest.json"), service: guestService)
        defer {
            for book in owner.archive.books + guest.archive.books {
                book.photos.forEach { PhotoFiles.remove($0.source) }
            }
        }

        let id = try await owner.createShared(title: "카페", date: .now, name: "민")
        let invite = try await owner.inviteShared(id: id)
        let link = DiaryLink.url(token: invite.token)
        let token = try XCTUnwrap(DiaryLink.token(from: link.absoluteString))
        let preview = try await guest.previewShared(token: token)
        XCTAssertEqual(preview.id, id)
        XCTAssertEqual(preview.title, "카페")
        XCTAssertEqual(preview.memberCount, 1)
        XCTAssertFalse(preview.joined)
        XCTAssertTrue(guest.archive.books.isEmpty)
        let joined = try await guest.joinShared(token: token, name: "민")
        XCTAssertEqual(joined, id)
        try await owner.syncOnce(id: id)
        let friend = try XCTUnwrap(owner.archive.current?.people.first { $0 != 0 })
        XCTAssertEqual(owner.archive.current?.people.count, 2)
        XCTAssertEqual(guest.archive.current?.people.count, 2)

        // Neither a matching nickname nor a different minute changes photo attribution.
        try await capture("soda", minute: 10, in: id, on: owner)
        try await capture("beach", minute: 45, in: id, on: guest)
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        let photos = try XCTUnwrap(owner.archive.current?.pictures(at: 12))
        XCTAssertEqual(photos.map(\.time), ["12:10", "12:45"])
        XCTAssertEqual(photos.map(\.person), [0, friend])
        XCTAssertEqual(guest.archive.current?.pictures(at: 12).map(\.id), photos.map(\.id))
        XCTAssertEqual(guest.archive.current?.photos.last?.person, 0)
        XCTAssertTrue(photos.allSatisfy { PhotoFiles.image($0.source) != nil })

        // Both clients start editing from the same revision. The second writer must rebase.
        let sticker = DiarySticker(kind: "sun", x: 0.3, y: 0.5)
        XCTAssertTrue(owner.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "또 오자")) } })
        XCTAssertTrue(guest.update { $0.edit(12) { $0.stickers.append(sticker) } })
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        if guest.archive.current?.hasPendingEdits == true { try await guest.syncOnce(id: id) }
        try await owner.syncOnce(id: id)
        for client in [owner, guest] {
            let book = try XCTUnwrap(client.archive.current)
            XCTAssertFalse(book.hasPendingEdits)
            XCTAssertEqual(book.scene(at: 12).notes.map(\.body), ["또 오자"])
            XCTAssertEqual(book.scene(at: 12).stickers, [sticker])
        }

        XCTAssertTrue(owner.update { $0.edit(12) { $0.notes[0].move(x: 0.25, y: 0.8, page: 0) } })
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        XCTAssertEqual(guest.archive.current?.scene(at: 12).notes.first?.x, 0.25)
        XCTAssertEqual(guest.archive.current?.scene(at: 12).notes.first?.y, 0.8)

        let guestPhoto = try XCTUnwrap(photos.last)
        XCTAssertTrue(guest.update { $0.retime(guestPhoto.id, minute: 13 * 60 + 1) })
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.archive.current?.hours, [12, 13])
        XCTAssertTrue(guest.update { $0.remove(guestPhoto.id) })
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.archive.current?.photos.map(\.time), ["12:10"])
        XCTAssertThrowsError(try PhotoFiles.storedJPEG(guestPhoto.source))

        // A new outing with the same Firebase identity belongs on the same friend's shelf.
        let next = try await owner.createShared(title: "산책", date: .now, name: "민")
        let secondInvite = try await owner.inviteShared(id: next)
        _ = try await guest.joinShared(token: secondInvite.token, name: "별명")
        try await owner.syncOnce(id: next)
        let shelf = LibraryIndex(books: owner.archive.books, group: CompanionGroup([friend]))
        XCTAssertEqual(Set(shelf.books.map(\.id)), Set([id, next]))

        // A shot from Home must remain private even when the last open diary was shared.
        try await capture("window", minute: 5, in: nil, on: owner)
        XCTAssertNil(owner.archive.current?.sharing)
        XCTAssertEqual(owner.archive.current?.photos.count, 1)
        try await owner.syncOnce(id: next)
        try await guest.syncOnce(id: next)
        XCTAssertEqual(guest.archive.current?.photos.count, 0)
    }

    @MainActor
    func testForegroundListenerWakesForLocalEditsAndReceivesPeerChanges() async throws {
        guard UserDefaults.diaryPreferences !== UserDefaults.standard else {
            return XCTFail("The sharing test requires an isolated companion directory")
        }
        let server = MemoryDiaryServer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = try client(in: root.appendingPathComponent("a.json"), service: MemoryClient(uid: "a", server: server))
        let guest = try client(in: root.appendingPathComponent("b.json"), service: MemoryClient(uid: "b", server: server))
        let id = try await owner.createShared(title: "산책", date: .now, name: "하늘")
        let invite = try await owner.inviteShared(id: id)
        _ = try await guest.joinShared(token: invite.token, name: "바다")
        let clients = [owner, guest]
        for store in clients { store.syncDriver.observe(store, foreground: true, focus: id) }
        defer { for store in clients { store.syncDriver.observe(store, foreground: false, focus: nil) } }

        try await eventually { clients.allSatisfy { $0.syncDriver.listener != nil } }
        XCTAssertTrue(guest.update { $0.edit(12) { $0.title = "점심" } })
        try await eventually { owner.archive.current?.scene(at: 12).title == "점심" }
        XCTAssertTrue(owner.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "맛있다")) } })
        try await eventually { guest.archive.current?.scene(at: 12).notes.first?.body == "맛있다" }
        XCTAssertTrue(clients.allSatisfy { $0.syncIssues.isEmpty })
    }

    @MainActor
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for live diary updates")
    }

    @MainActor
    private func client(in url: URL, service: any DiaryService) throws -> DiaryStore {
        let disk = DiaryDisk(url: url)
        try disk.save(DiaryArchive(books: []))
        return DiaryStore(disk: disk, service: service)
    }

    @MainActor
    private func capture(_ resource: String, minute: Int, in id: UUID?, on store: DiaryStore) async throws {
        let file = try XCTUnwrap(Resources.url(resource, "jpg"))
        let photo = try PhotoFiles.prepare(Data(contentsOf: file))
        let time = try XCTUnwrap(Calendar.current.date(bySettingHour: 12, minute: minute, second: 0, of: .now))
        let spread = await store.capture(photo, at: time, lang: .ko, sharedID: id)
        XCTAssertEqual(spread?.hour, 12)
    }
}

/// A deterministic shared transport for ordinary tests. Authorization and wire validation
/// are exercised against Firebase by testFirebaseEmulatorRoundTrip and the server suite.
@MainActor private final class MemoryDiaryServer {
    var books: [UUID: SharedSnapshot] = [:]
    var links: [String: UUID] = [:]
    var images: [UUID: Data] = [:]
    var conflicts = 0

    func update(_ id: UUID, _ change: (inout SharedSnapshot) -> Void) throws -> SharedSnapshot {
        guard var state = books[id] else { throw DiaryServiceError.forbidden }
        change(&state)
        state.revision += 1
        books[id] = state
        return state
    }
}

@MainActor private struct MemoryClient: DiaryService {
    let uid: String
    let server: MemoryDiaryServer

    func userID() async throws -> String { uid }

    func create(id: UUID, title: String, date: Int, dayZone: String, name: String) async throws -> SharedSnapshot {
        let state = SharedSnapshot(id: id, title: title, date: date, dayZone: dayZone, owner: uid, revision: 1,
                                   members: [SharedMember(uid: uid, name: name)], photos: [], scenes: [])
        server.books[id] = state
        return state
    }

    func invite(id: UUID) async throws -> DiaryInvite {
        let token = id.uuidString + "-invite"
        server.links[token] = id
        return DiaryInvite(token: token, expiresAt: Int(Date().timeIntervalSince1970) + 60)
    }

    func preview(token: String) async throws -> DiaryPreview {
        guard let id = server.links[token], let book = server.books[id] else { throw DiaryServiceError.invalidInvite }
        return DiaryPreview(id: id, title: book.title, memberCount: book.members.count,
                            joined: book.members.contains { $0.uid == uid }, redeemed: false,
                            expiresAt: Int(Date().timeIntervalSince1970) + 60)
    }

    func join(token: String, name: String) async throws -> SharedSnapshot {
        guard let id = server.links.removeValue(forKey: token) else { throw DiaryServiceError.invalidInvite }
        return try server.update(id) { $0.members.append(SharedMember(uid: uid, name: name)) }
    }

    func read(id: UUID, revision: Int?) async throws -> SharedSnapshot {
        while let state = server.books[id] {
            if state.revision != revision { return state }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw DiaryServiceError.forbidden
    }

    func image(id: UUID, photoID: UUID) async throws -> Data {
        guard let jpeg = server.images[photoID] else { throw DiaryServiceError.invalidResponse }
        return jpeg
    }

    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data) async throws -> SharedSnapshot {
        server.images[photoID] = jpeg
        return try server.update(id) { $0.photos.append(SharedPhoto(id: photoID, minute: minute, uid: uid)) }
    }

    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot {
        server.images[photoID] = nil
        return try server.update(id) { $0.photos.removeAll { $0.id == photoID } }
    }

    func retime(id: UUID, photoID: UUID, minute: Int) async throws -> SharedSnapshot {
        return try server.update(id) { book in
            if let index = book.photos.firstIndex(where: { $0.id == photoID }) { book.photos[index].minute = minute }
        }
    }

    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot {
        guard server.books[id]?.revision == revision else {
            server.conflicts += 1
            throw DiaryServiceError.conflict
        }
        return try server.update(id) { book in
            book.scenes.removeAll { $0.hour == scene.hour }
            book.scenes.append(scene)
        }
    }
}
#endif
