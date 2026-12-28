#if DEBUG
import XCTest
@testable import Aimasho

final class SharedFlowTests: XCTestCase {
    @MainActor
    func testCancelledNotificationDoesNotChangeTheActiveDiary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = MemoryClient(uid: "owner", server: MemoryDiaryServer())
        let store = try client(in: root.appendingPathComponent("owner"), service: service)
        let target = try await store.createShared(title: "Park", date: .now, name: "Me")
        let current = try await store.createShared(title: "Lunch", date: .now, name: "Me")
        let request = Task { @MainActor in try await store.openShared(id: target) }
        request.cancel()
        _ = await request.result
        XCTAssertEqual(store.archive.activeID, current)
        store.reload()
        XCTAssertEqual(store.archive.activeID, current)
    }

    @MainActor
    func testEmptyDiaryCanShareAndClearAPlaceBeforeItsFirstPhoto() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MemoryDiaryServer()
        let owner = try client(in: root.appendingPathComponent("owner"), service: MemoryClient(uid: "owner", server: server))
        let original = DiaryBook(title: "Walk", date: .now, people: [0], dayZone: "Asia/Tokyo")
        let hour = try XCTUnwrap(original.hours.first)
        XCTAssertTrue(owner.commit { $0.insert(original) })
        try await owner.enableSharing(original, name: "Ren")
        XCTAssertFalse(try XCTUnwrap(owner.book(original.id)).hasPendingEdits)
        XCTAssertTrue(owner.update { XCTAssertTrue($0.setPagePlace("Park", at: hour, page: 0)) })
        owner.reload()
        try await owner.syncOnce(id: original.id)
        XCTAssertEqual(server.books[original.id]?.scenes.first?.pagePlaces, [0: "Park"])
        XCTAssertTrue(owner.update { XCTAssertTrue($0.setPagePlace(nil, at: hour, page: 0)) })
        try await owner.syncOnce(id: original.id)
        owner.reload()
        let restored = try XCTUnwrap(owner.book(original.id))
        XCTAssertTrue(restored.scenes.isEmpty)
        XCTAssertFalse(restored.hasPendingEdits)
        XCTAssertTrue(server.images.isEmpty)
    }

    @MainActor
    func testSharingAnExistingDiaryKeepsTheOriginalPhotosAndPageAcrossRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MemoryDiaryServer()
        let owner = try client(in: root.appendingPathComponent("owner"), service: MemoryClient(uid: "owner", server: server))
        let guest = try client(in: root.appendingPathComponent("guest"), service: MemoryClient(uid: "guest", server: server))
        let source = try Data(contentsOf: XCTUnwrap(Resources.url("beach", "jpg")))
        let original = try PhotoFiles.prepare(source)
        let cropped = try PhotoFiles.cropped(original, using: PhotoCrop(aspect: .portrait, zoom: 2))
        let first = DiaryPhoto(source: try PhotoFiles.write(cropped), minute: 605, person: 0, isPick: true, place: "Pier")
        defer { PhotoFiles.remove(first.source) }
        let second = DiaryPhoto(source: try PhotoFiles.write(original), minute: 620, person: 0)
        defer {
            PhotoFiles.remove(second.source)
            guest.archive.books.flatMap(\.photos).forEach { PhotoFiles.remove($0.source) }
        }
        let note = DiaryNote(person: 0, body: "첫 파도", x: 0.3, y: 0.7, page: 0)
        let sticker = DiarySticker(kind: "sun", x: 0.5, y: 0.4)
        var book = DiaryBook(title: "Sea", date: Date(timeIntervalSince1970: 1_790_000_000), people: [0],
                             place: "Waikiki", photos: [first, second], paperID: "meadow", dayZone: "Pacific/Honolulu")
        book.edit(10) { $0 = DiaryScene(title: "Morning", notes: [note], stickers: [sticker], pagePlaces: [0: "Beach"]) }
        book.edit(11) { $0.pagePlaces = [0: "Aquarium"] }
        XCTAssertTrue(book.swapPhotos(first.id, second.id, at: 10, page: 0))
        let other = DiaryBook(title: "Keep local", date: .now, people: [0])
        XCTAssertTrue(owner.commit {
            $0.insert(other)
            $0.insert(book)
        })

        try await owner.enableSharing(book, name: "Ren")
        owner.reload()
        XCTAssertEqual(owner.archive.books.map(\.id), [book.id, other.id])
        XCTAssertEqual(owner.archive.activeID, book.id)
        XCTAssertEqual(owner.book(other.id), other)
        XCTAssertEqual(Set(server.books.keys), [book.id])
        XCTAssertTrue(server.links.isEmpty)
        XCTAssertEqual(owner.book(book.id)?.sharing?.base.members.map(\.uid), ["owner"])
        for _ in 0..<(book.photos.count + book.scenes.count) where owner.book(book.id)?.hasPendingEdits == true {
            try await owner.syncOnce(id: book.id)
        }
        owner.reload()
        let shared = try XCTUnwrap(owner.book(book.id))
        XCTAssertFalse(shared.hasPendingEdits)
        XCTAssertEqual(shared.photos, book.photos)
        XCTAssertEqual(shared.scenes, book.scenes)
        XCTAssertEqual(shared.paperID, book.paperID)
        XCTAssertEqual(try PhotoFiles.storedJPEG(first.source), cropped.jpeg)
        XCTAssertEqual(server.images[first.id], try PhotoFiles.sharingJPEG(first.source))

        let invite = try await owner.inviteShared(id: book.id)
        let preview = try await guest.previewShared(token: invite.token)
        XCTAssertEqual(preview.id, book.id)
        XCTAssertFalse(preview.joined)
        XCTAssertTrue(guest.archive.books.isEmpty)
        let joined = try await guest.joinShared(token: invite.token, name: "Aoi")
        XCTAssertEqual(joined, book.id)
        let received = try XCTUnwrap(guest.book(joined))
        XCTAssertEqual(received.title, book.title)
        XCTAssertEqual(received.place, book.place)
        XCTAssertEqual(received.date, book.date)
        XCTAssertEqual(received.dayZone, book.dayZone)
        XCTAssertEqual(received.pagePhotos(at: 10, page: 0).map(\.id), [second.id, first.id])
        XCTAssertEqual(received.photos.first?.place, "Pier")
        XCTAssertEqual(received.scene(at: 10).pagePlaces, [0: "Beach"])
        XCTAssertEqual(received.scene(at: 11).pagePlaces, [0: "Aquarium"])
        XCTAssertTrue(received.photos.allSatisfy { $0.person != 0 && PhotoFiles.image($0.source) != nil })
        XCTAssertTrue(received.picks.isEmpty)
        XCTAssertEqual(received.scene(at: 10).title, "Morning")
        XCTAssertEqual(received.scene(at: 10).stickers, [sticker])
        var attributed = note
        attributed.person = try XCTUnwrap(received.sharing?.people["owner"])
        XCTAssertEqual(received.scene(at: 10).notes, [attributed])
    }

    @MainActor
    func testChangedDiaryAndFailedSharingDoNotPublishOrReplaceLocalEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MemoryDiaryServer()
        let owner = try client(in: root.appendingPathComponent("owner"), service: MemoryClient(uid: "owner", server: server))
        let original = DiaryBook(title: "Trip", date: .now, people: [0])
        XCTAssertTrue(owner.commit { $0.insert(original) })
        XCTAssertTrue(owner.update { $0.edit(11) { $0.notes = [DiaryNote(person: 0, body: "New note")] } })
        let latest = try XCTUnwrap(owner.archive.current)
        do {
            try await owner.enableSharing(original, name: "Ren")
            XCTFail("An old confirmation cannot share entries added since it was shown")
        } catch is DiaryServiceError {}
        XCTAssertTrue(server.books.isEmpty)
        server.createError = .unavailable
        do {
            try await owner.enableSharing(latest, name: "Ren")
            XCTFail("A failed remote create must not mark the diary as shared")
        } catch DiaryServiceError.unavailable {}
        owner.reload()
        XCTAssertEqual(owner.archive.books, [latest])
        XCTAssertTrue(server.books.isEmpty)
        XCTAssertTrue(server.links.isEmpty)
        server.createError = nil
        try await owner.enableSharing(latest, name: "Ren")
        XCTAssertEqual(owner.archive.books.map(\.id), [latest.id])
        XCTAssertTrue(owner.book(latest.id)?.sharing?.isOwner == true)
        XCTAssertEqual(owner.book(latest.id)?.scenes, latest.scenes)
    }

    @MainActor
    func testSharingCannotDropMissingFilesOrPublishToAnExistingAudience() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MemoryDiaryServer()
        let service = MemoryClient(uid: "owner", server: server)
        let owner = try client(in: root.appendingPathComponent("owner"), service: service)
        let missing = DiaryPhoto(source: UUID().uuidString + ".jpg", minute: 620, person: 0)
        var book = DiaryBook(title: "Walk", date: Date(timeIntervalSince1970: 1_790_000_000),
                             people: [0], photos: [missing], dayZone: "Asia/Tokyo")
        book.edit(10) { $0.notes = [DiaryNote(person: 0, body: "Only in my diary")] }
        XCTAssertTrue(owner.commit { $0.insert(book) })
        do {
            try await owner.enableSharing(book, name: "Ren")
            XCTFail("A missing photo must be reported before creating the online diary")
        } catch {}
        owner.reload()
        XCTAssertEqual(owner.archive.books, [book])
        XCTAssertTrue(server.books.isEmpty)

        // A restored archive might still have a local copy of a UUID that already has members.
        book.photos = []
        XCTAssertTrue(owner.update { $0 = book })
        _ = try await service.create(id: book.id, title: book.title, date: Int(book.date.timeIntervalSince1970),
                                     dayZone: "Asia/Tokyo", name: "Ren", place: nil)
        let existing = try server.update(book.id) { $0.members.append(SharedMember(uid: "guest", name: "Jun")) }
        do {
            try await owner.enableSharing(book, name: "Ren")
            XCTFail("A collision must not give existing members access to the local diary")
        } catch is DiaryServiceError {}
        owner.reload()
        XCTAssertEqual(owner.archive.books, [book])
        XCTAssertEqual(server.books[book.id], existing)
        XCTAssertTrue(server.links.isEmpty)
    }

    @MainActor
    func testFirebaseEmulatorExistingDiaryNeedsExplicitInvitationAndAcceptanceEvenForTaggedFriend() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let guestService = FirebaseDiaryService.forTestingEmulator()
        let owner = try client(in: root.appendingPathComponent("owner"), service: FirebaseDiaryService.forTestingEmulator())
        let guest = try client(in: root.appendingPathComponent("guest"), service: guestService)
        let source = try await owner.createShared(title: "Earlier", date: .now, name: "Ren")
        let link = try await owner.inviteShared(id: source)
        _ = try await guest.joinShared(token: link.token, name: "Aoi")
        try await owner.syncOnce(id: source)
        let uid = try XCTUnwrap(guest.avatarOwnerID)
        let friend = try XCTUnwrap(owner.book(source)?.sharing?.people[uid])
        var book = DiaryBook(title: "Weekend", date: .now, people: [0, friend], place: "Ueno")
        book.edit(12) { $0.notes = [DiaryNote(person: 0, body: "Lunch")] }
        XCTAssertTrue(owner.commit { $0.insert(book) })
        try await owner.enableSharing(book, name: "Ren")
        if owner.book(book.id)?.hasPendingEdits == true { try await owner.syncOnce(id: book.id) }
        let before = try await guestService.inbox(uid: uid)
        XCTAssertTrue(before.isEmpty)
        XCTAssertEqual(owner.book(book.id)?.people, [0])
        let pending = try await owner.inviteFriends(id: book.id, people: [friend])
        XCTAssertEqual(pending, [uid])
        let invites = try await guestService.inbox(uid: uid)
        XCTAssertEqual(invites.map(\.id), [book.id])
        do {
            try await guest.openShared(id: book.id)
            XCTFail("A pending friend must not be able to read the diary")
        } catch DiaryServiceError.forbidden {}
        XCTAssertNil(guest.book(book.id))
        try await guest.respond(to: XCTUnwrap(invites.first), uid: uid, acceptingAs: "Aoi")
        try await owner.syncOnce(id: book.id)
        XCTAssertEqual(guest.book(book.id)?.scene(at: 12).notes.map(\.body), ["Lunch"])
        XCTAssertEqual(owner.book(book.id)?.sharing?.people[uid], friend)
        XCTAssertEqual(owner.archive.books.count, 2)
        XCTAssertEqual(guest.archive.books.count, 2)
    }

    @MainActor
    func testFirebaseEmulatorGuestCreatesFromFriendShelfThenInvitesAnotherFriendToThatDiary() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let hostService = FirebaseDiaryService.forTestingEmulator()
        let peerService = FirebaseDiaryService.forTestingEmulator()
        let me = try client(in: root.appendingPathComponent("me"), service: FirebaseDiaryService.forTestingEmulator())
        let host = try client(in: root.appendingPathComponent("host"), service: hostService)
        let peer = try client(in: root.appendingPathComponent("peer"), service: peerService)
        let source = try await host.createShared(title: "Together", date: .now, name: "Jun")
        let link = try await host.inviteShared(id: source)
        _ = try await peer.joinShared(token: link.token, name: "Jun")
        _ = try await me.joinShared(token: link.token, name: "Hana")
        let myUID = try XCTUnwrap(me.avatarOwnerID)
        let hostUID = try XCTUnwrap(host.avatarOwnerID)
        let peerUID = try XCTUnwrap(peer.avatarOwnerID)
        let hostID = try XCTUnwrap(me.book(source)?.sharing?.people[hostUID])
        let peerID = try XCTUnwrap(me.book(source)?.sharing?.people[peerUID])
        let shelf = CompanionGroup([0, hostID])
        let target = try await me.createShared(title: "Walk", date: .now, name: "Hana", people: shelf.people)
        XCTAssertNotEqual(target, source)
        XCTAssertEqual(me.book(target)?.sharing?.pendingInvites?[hostUID]?.person, hostID)
        XCTAssertEqual(me.visibleArchive.invitableFriends(uid: myUID, excluding: [hostUID]), [peerID: "Jun"])
        let initial = try await hostService.inbox(uid: hostUID)
        let otherInbox = try await peerService.inbox(uid: peerUID)
        XCTAssertEqual(initial.map(\.id), [target])
        XCTAssertTrue(otherInbox.isEmpty)

        let all = try await me.inviteFriends(id: target, people: [peerID])
        XCTAssertEqual(Set(all), [hostUID, peerUID])
        let retry = try await me.inviteFriends(id: target, people: [peerID])
        XCTAssertEqual(retry.sorted(), all.sorted())
        me.reload()
        XCTAssertEqual(me.book(target)?.sharing?.pendingInvites?.count, 2)
        XCTAssertEqual(me.book(target)?.sharing?.base.members.map(\.uid), [myUID])
        XCTAssertEqual(me.archive.books.count, 2)
        let received = try await peerService.inbox(uid: peerUID)
        XCTAssertEqual(received.map(\.id), [target])
        do {
            try await peer.openShared(id: target)
            XCTFail("An invitation cannot expose an album before acceptance")
        } catch DiaryServiceError.forbidden {}
        try await peer.respond(to: XCTUnwrap(received.first), uid: peerUID, acceptingAs: "Jun")
        try await me.syncOnce(id: target)
        XCTAssertEqual(me.book(target)?.sharing?.people[peerUID], peerID)
        XCTAssertEqual(me.book(target)?.sharing?.pendingInvites?.count, 1)
        XCTAssertEqual(me.book(target)?.sharing?.pendingInvites?[hostUID]?.person, hostID)
        let hostOnPeer = try XCTUnwrap(peer.book(source)?.sharing?.people[hostUID])
        do {
            _ = try await peer.inviteFriends(id: target, people: [hostOnPeer])
            XCTFail("Only the owner can add friends")
        } catch DiaryServiceError.forbidden {}
        do {
            _ = try await me.inviteFriends(id: target, people: [peerID])
            XCTFail("Accepted members must never receive another invitation")
        } catch DiaryServiceError.forbidden {}
        try await host.respond(to: XCTUnwrap(initial.first), uid: hostUID, acceptingAs: "Jun")
        try await me.syncOnce(id: target)
        XCTAssertTrue(me.book(target)?.sharing?.pendingInvites?.isEmpty ?? true)
        XCTAssertEqual(Set(try XCTUnwrap(me.book(target)?.sharing).base.members.map(\.uid)), [myUID, hostUID, peerUID])
    }

    @MainActor
    func testFirebaseEmulatorReusesOneLinkAndInvitesTheSameFriendsWithoutCopyingContent() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = FirebaseDiaryService.forTestingEmulator()
        let owner = try client(in: root.appendingPathComponent("owner.json"), service: service)
        let source = try await owner.createShared(title: "Day 1", date: .now, name: "Nao")
        let ticket = try await owner.inviteShared(id: source)
        var clients: [(DiaryStore, FirebaseDiaryService)] = []
        for i in 0..<2 {
            let remote = FirebaseDiaryService.forTestingEmulator()
            let member = try client(in: root.appendingPathComponent("member-\(i).json"), service: remote)
            _ = try await member.joinShared(token: ticket.token, name: "Jun")
            clients.append((member, remote))
        }
        try await owner.syncOnce(id: source)
        let ids = owner.visibleArchive.joinedFriends.keys.sorted()
        let uid = try XCTUnwrap(owner.avatarOwnerID)
        XCTAssertEqual(ids.count, 2)
        XCTAssertThrowsError(try owner.visibleArchive.recipients(for: ids, uid: "other"))
        XCTAssertThrowsError(try owner.visibleArchive.recipients(for: ids + [0], uid: uid))
        XCTAssertTrue(owner.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "Old diary")) } })
        let target = try await owner.createShared(title: "Day 2", date: .now, name: "Nao",
                                                  people: ids, place: "  鎌倉  ")
        XCTAssertNotEqual(target, source)
        XCTAssertEqual(owner.book(target)?.place, "鎌倉")
        XCTAssertEqual(owner.book(target)?.sharing?.base.members.count, 1)
        XCTAssertTrue(try XCTUnwrap(owner.book(target)).scenes.isEmpty)
        let pending = try await service.pending(id: target, uid: uid)
        XCTAssertEqual(Set(pending), Set(clients.compactMap { $0.0.avatarOwnerID }))
        for (index, pair) in clients.enumerated() {
            let (member, remote) = pair
            let guest = try XCTUnwrap(member.avatarOwnerID)
            let inbox = try await remote.inbox(uid: guest)
            XCTAssertEqual(inbox.map(\.id), [target])
            let invitation = try XCTUnwrap(inbox.first)
            XCTAssertEqual(invitation.title, "Day 2")
            XCTAssertEqual(invitation.sender, "Nao")
            XCTAssertNil(member.book(target))
            let accept = index == 0
            try await member.respond(to: invitation, uid: guest, acceptingAs: accept ? "Aoi" : nil)
            XCTAssertEqual(member.book(target) != nil, accept)
            XCTAssertEqual(member.book(target)?.place, accept ? "鎌倉" : nil)
            let remaining = try await remote.inbox(uid: guest)
            XCTAssertTrue(remaining.isEmpty)
        }
        try await owner.syncOnce(id: target)
        XCTAssertEqual(owner.book(target)?.sharing?.base.members.map(\.name), ["Nao", "Aoi"])
        let remaining = try await service.pending(id: target, uid: uid)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testFirebaseEmulatorAvatarsAreLimitedToMembersAndUpdateAcrossDiaries() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1",
                          "Start the local Firebase emulators and set AIMASHO_EMULATOR_HOST=127.0.0.1")
        let owner = FirebaseDiaryService.forTestingEmulator()
        let guest = FirebaseDiaryService.forTestingEmulator()
        let ownerUID = try await owner.userID()
        let guestUID = try await guest.userID()
        let artwork = DiaryAvatar(preset: "avatar-3")
        let photo = try Data(contentsOf: XCTUnwrap(Resources.url("beach", "jpg")))
        let thumbnail = DiaryAvatar(jpeg: try PhotoFiles.avatarJPEG(photo))
        XCTAssertTrue(thumbnail.isValid)
        XCTAssertFalse(DiaryAvatar(jpeg: photo).isValid)
        try await owner.setAvatar(thumbnail, uid: ownerUID)
        try await guest.setAvatar(artwork, uid: guestUID)
        let ownIcon = try await owner.avatar(uid: ownerUID)
        XCTAssertEqual(ownIcon, thumbnail)
        let ids = [UUID(), UUID()]
        for id in ids {
            _ = try await owner.create(id: id, title: "Sea", date: 1_790_000_000, dayZone: "Asia/Tokyo", name: "Jun")
            let invite = try await owner.invite(id: id)
            do {
                _ = try await guest.avatars(id: id, uid: guestUID)
                XCTFail("An invitation alone must not expose member icons")
            } catch DiaryServiceError.forbidden {}
            _ = try await guest.join(token: invite.token, name: "Jun")
            let icons = try await guest.avatars(id: id, uid: guestUID)
            XCTAssertEqual(icons, [ownerUID: thumbnail, guestUID: artwork])
        }
        try await owner.setAvatar(nil, uid: ownerUID)
        for id in ids {
            let remaining = try await guest.avatars(id: id, uid: guestUID)
            XCTAssertEqual(remaining, [guestUID: artwork])
        }
    }

    @MainActor
    func testFirebaseEmulatorSharedAlbumChangesReachPeersWithoutChangingEntries() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = try client(in: root.appendingPathComponent("owner.json"), service: FirebaseDiaryService.forTestingEmulator())
        let peer = try client(in: root.appendingPathComponent("peer.json"), service: FirebaseDiaryService.forTestingEmulator())
        defer {
            for book in owner.archive.books + peer.archive.books {
                book.photos.forEach { PhotoFiles.remove($0.source) }
            }
        }
        let id = try await owner.createShared(title: "Walk", date: .now, name: "Ren", place: "Ueno")
        let invite = try await owner.inviteShared(id: id)
        _ = try await peer.joinShared(token: invite.token, name: "Aoi")
        try await capture("soda", minute: 10, in: id, on: peer)
        try await peer.syncOnce(id: id)
        XCTAssertTrue(peer.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "Lunch")) } })
        try await peer.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        let initial = try XCTUnwrap(owner.book(id))
        let mine = try XCTUnwrap(peer.book(id))
        XCTAssertEqual(mine.place, "Ueno")
        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: initial.calendarDate()))
        do {
            try await peer.updateSharedAlbum(mine, title: mine.title, date: mine.calendarDate(), place: "Other")
            XCTFail("A member must not change the owner's album")
        } catch DiaryServiceError.forbidden {}
        try await owner.updateSharedAlbum(initial, title: "Weekend", date: day)
        try await peer.syncOnce(id: id)
        for (store, original) in [(owner, initial), (peer, mine)] {
            store.reload()
            let updated = try XCTUnwrap(store.book(id))
            XCTAssertEqual(updated.title, "Weekend")
            XCTAssertEqual(updated.place, "Ueno")
            XCTAssertTrue(Calendar.current.isDate(updated.calendarDate(), inSameDayAs: day))
            XCTAssertEqual(updated.startMinute, original.startMinute)
            XCTAssertEqual(updated.photos, original.photos)
            XCTAssertEqual(updated.scenes, original.scenes)
            XCTAssertFalse(updated.hasPendingEdits)
        }
        let weekend = try XCTUnwrap(owner.book(id))
        try await owner.updateSharedAlbum(weekend, title: weekend.title, date: day, place: "  上野公園  ")
        try await peer.syncOnce(id: id)
        let moved = try XCTUnwrap(owner.book(id))
        XCTAssertEqual(moved.place, "上野公園")
        XCTAssertEqual(peer.book(id)?.place, moved.place)
        try await owner.updateSharedAlbum(moved, title: moved.title, date: day, place: "")
        try await peer.syncOnce(id: id)
        peer.reload()
        let current = try XCTUnwrap(owner.book(id))
        XCTAssertNil(current.place)
        XCTAssertNil(try XCTUnwrap(peer.book(id)).place)
        do {
            try await peer.deleteSharedAlbum(try XCTUnwrap(peer.book(id)))
            XCTFail("Only the owner can delete a shared album")
        } catch DiaryServiceError.forbidden {}
        do {
            try await owner.deleteSharedAlbum(initial)
            XCTFail("A stale confirmation cannot delete a revised album")
        } catch DiaryServiceError.conflict {}

        XCTAssertTrue(peer.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "Offline")) } })
        try await owner.deleteSharedAlbum(current)
        try await peer.syncOnce(id: id)
        owner.reload()
        peer.reload()
        XCTAssertNil(owner.book(id))
        XCTAssertNil(peer.book(id))
        XCTAssertTrue(owner.archive.books.isEmpty)
        XCTAssertTrue(peer.archive.joinedFriends.isEmpty)
        let draft = try XCTUnwrap(peer.archive.current)
        XCTAssertNotEqual(draft.id, id)
        XCTAssertNil(draft.sharing)
        XCTAssertTrue(draft.photos.isEmpty)
        XCTAssertEqual(draft.scene(at: 12).notes.map(\.body), ["Offline"])
        for photo in mine.photos + initial.photos {
            XCTAssertThrowsError(try PhotoFiles.storedJPEG(photo.source))
        }
    }

    @MainActor
    func testFirebaseEmulatorKeepsTwoMidnightsSeparateAcrossClientsAndRelaunch() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = try client(in: root.appendingPathComponent("owner.json"), service: FirebaseDiaryService.forTestingEmulator())
        let peer = try client(in: root.appendingPathComponent("peer.json"), service: FirebaseDiaryService.forTestingEmulator())
        defer {
            for book in owner.archive.books + peer.archive.books {
                book.photos.forEach { PhotoFiles.remove($0.source) }
            }
        }
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let id = try await owner.createShared(title: "Trip", date: start, name: "Me")
        let invite = try await owner.inviteShared(id: id)
        _ = try await peer.joinShared(token: invite.token, name: "Aoi")
        let photo = try PhotoFiles.prepare(Data(contentsOf: XCTUnwrap(Resources.url("soda", "jpg"))))
        for (day, minute) in [(28, 57), (28, 58), (29, 32)] {
            let time = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                                                         hour: 0, minute: minute)))
            let position = await owner.capture(photo, at: time, lang: .ko, bookID: id)
            XCTAssertEqual(position?.hour, day == 28 ? 0 : 24)
            try await owner.syncOnce(id: id)
        }
        XCTAssertTrue(owner.update { book in
            book.edit(0) { $0.title = "First night" }
            book.edit(24) { $0.title = "Second night" }
        })
        try await owner.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        try await peer.syncOnce(id: id)
        peer.reload()
        let received = try XCTUnwrap(peer.book(id))
        XCTAssertEqual(received.hours, [0, 24])
        XCTAssertEqual(received.pictures(at: 0).map(\.time), ["00:57", "00:58"])
        XCTAssertEqual(received.pictures(at: 24).map(\.time), ["00:32"])
        XCTAssertEqual(received.scene(at: 0).title, "First night")
        XCTAssertEqual(received.scene(at: 24).title, "Second night")
        XCTAssertFalse(received.hasPendingEdits)

        let latest = try XCTUnwrap(received.pictures(at: 24).first)
        XCTAssertTrue(owner.update { $0.retime(latest.id, minute: 32, dayOffset: 0) })
        try await owner.syncOnce(id: id)
        try await peer.syncOnce(id: id)
        XCTAssertEqual(peer.book(id)?.pictures(at: 0).map(\.time), ["00:32", "00:57", "00:58"])
        XCTAssertEqual(peer.book(id)?.scene(at: 24).title, "Second night")
        XCTAssertTrue(peer.book(id)?.pictures(at: 24).isEmpty == true)
    }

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

        let id = try await owner.createShared(title: "카페", date: .now, name: "민", place: "  한남동  ")
        XCTAssertEqual(owner.book(id)?.place, "한남동")
        let invite = try await owner.inviteShared(id: id)
        let link = DiaryLink.url(token: invite.token)
        let token = try XCTUnwrap(DiaryLink.token(from: link.absoluteString))
        let preview = try await guest.previewShared(token: token)
        XCTAssertEqual(preview.id, id)
        XCTAssertEqual(preview.title, "카페")
        XCTAssertEqual(preview.memberCount, 1)
        XCTAssertFalse(preview.joined)
        XCTAssertTrue(guest.archive.books.isEmpty)
        XCTAssertTrue(owner.archive.joinedFriends.isEmpty)
        XCTAssertTrue(guest.archive.joinedFriends.isEmpty)
        let joined = try await guest.joinShared(token: token, name: "민")
        XCTAssertEqual(joined, id)
        XCTAssertEqual(guest.book(id)?.place, "한남동")
        try await owner.syncOnce(id: id)
        let friend = try XCTUnwrap(owner.archive.current?.people.first { $0 != 0 })
        XCTAssertEqual(owner.archive.current?.people.count, 2)
        XCTAssertEqual(guest.archive.current?.people.count, 2)
        XCTAssertEqual(owner.archive.joinedFriends, [friend: "민"])
        XCTAssertEqual(owner.book(id)?.participantName(friend, lang: .ja), "민")

        // Neither a matching nickname nor a different minute changes photo attribution.
        try await capture("soda", minute: 10, in: id, on: owner)
        try await capture("beach", minute: 45, in: id, on: guest)
        let guestPhotoID = try XCTUnwrap(guest.book(id)?.photos.last?.id)
        XCTAssertTrue(guest.update { XCTAssertTrue($0.setPhotoPlace("테라스", for: guestPhotoID)) })
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        let photos = try XCTUnwrap(owner.archive.current?.pictures(at: 12))
        XCTAssertEqual(photos.map(\.time), ["12:10", "12:45"])
        XCTAssertEqual(photos.map(\.person), [0, friend])
        XCTAssertEqual(photos.last?.place, "테라스")
        XCTAssertEqual(guest.archive.current?.pictures(at: 12).map(\.id), photos.map(\.id))
        XCTAssertEqual(guest.archive.current?.photos.last?.person, 0)
        XCTAssertTrue(photos.allSatisfy { PhotoFiles.image($0.source) != nil })

        // Both clients start editing from the same revision. The second writer must rebase.
        let sticker = DiarySticker(kind: "sun", x: 0.3, y: 0.5)
        XCTAssertTrue(owner.update {
            $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "또 오자")) }
            XCTAssertTrue($0.setPagePlace("카페", at: 12, page: 0))
        })
        XCTAssertTrue(guest.update {
            $0.edit(12) { $0.stickers.append(sticker) }
            XCTAssertTrue($0.swapPhotos(photos[0].id, photos[1].id, at: 12, page: 0))
        })
        guest.reload()
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        if guest.archive.current?.hasPendingEdits == true { try await guest.syncOnce(id: id) }
        try await owner.syncOnce(id: id)
        for client in [owner, guest] {
            let book = try XCTUnwrap(client.archive.current)
            XCTAssertFalse(book.hasPendingEdits)
            XCTAssertEqual(book.scene(at: 12).notes.map(\.body), ["또 오자"])
            XCTAssertEqual(book.scene(at: 12).stickers, [sticker])
            XCTAssertEqual(book.pagePlace(at: 12, page: 0), "카페")
            XCTAssertEqual(book.pagePhotos(at: 12, page: 0).map(\.id), [photos[1].id, photos[0].id])
            XCTAssertEqual(book.photos.map(\.time), ["12:10", "12:45"])
            XCTAssertFalse(book.canEditPhoto(try XCTUnwrap(book.photos.first { $0.person != 0 })))
        }

        XCTAssertTrue(owner.update { $0.edit(12) { $0.notes[0].move(x: 0.25, y: 0.8, page: 0) } })
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        XCTAssertEqual(guest.archive.current?.scene(at: 12).notes.first?.x, 0.25)
        XCTAssertEqual(guest.archive.current?.scene(at: 12).notes.first?.y, 0.8)

        let guestPhoto = try XCTUnwrap(photos.last)
        XCTAssertTrue(guest.update { XCTAssertTrue($0.setPhotoPlace("창가", for: guestPhoto.id)) })
        guest.reload()
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.book(id)?.photos.last?.place, "창가")
        XCTAssertEqual(owner.book(id)?.photos.last?.minute, guestPhoto.minute)
        XCTAssertTrue(guest.update { $0.retime(guestPhoto.id, minute: 13 * 60 + 1) })
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.archive.current?.hours, [12, 13])
        XCTAssertEqual(owner.book(id)?.photos.last?.place, "창가")
        XCTAssertTrue(guest.update {
            XCTAssertTrue($0.setPhotoPlace(nil, for: guestPhoto.id))
            XCTAssertTrue($0.setPagePlace(nil, at: 12, page: 0))
        })
        try await guest.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertNil(owner.book(id)?.photos.last?.place)
        XCTAssertNil(owner.book(id)?.scene(at: 12).pagePlaces)
        XCTAssertFalse(try XCTUnwrap(guest.book(id)).hasPendingEdits)
        XCTAssertTrue(guest.update { $0.remove(guestPhoto.id) })
        try await guest.syncOnce(id: id)
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.archive.current?.photos.map(\.time), ["12:10"])
        XCTAssertThrowsError(try PhotoFiles.storedJPEG(guestPhoto.source))

        // The last sheet in this hour has an image, a note and a shared sticker.
        // Relaunch before sending either the photo deletion or the scene change.
        XCTAssertNil(guest.book(id)?.pageRemoval(at: 12, page: 0))
        let target = try XCTUnwrap(owner.book(id)?.pageRemoval(at: 12, page: 0))
        XCTAssertTrue(owner.update { XCTAssertTrue($0.removePage(target)) })
        owner.reload()
        XCTAssertEqual(owner.book(id)?.nextSharedEdit, .remove(photos[0].id))
        try await owner.syncOnce(id: id)
        XCTAssertEqual(owner.book(id)?.nextSharedEdit, .edit(SharedScene(hour: 12, title: "", notes: [], stickers: [])))
        try await owner.syncOnce(id: id)
        try await guest.syncOnce(id: id)
        for client in [owner, guest] {
            let book = try XCTUnwrap(client.book(id))
            XCTAssertTrue(book.photos.isEmpty)
            XCTAssertTrue(book.scenes.isEmpty)
            XCTAssertFalse(book.hasPendingEdits)
        }

        // A new outing with the same Firebase identity belongs on the same friend's shelf.
        let next = try await owner.createShared(title: "산책", date: .now, name: "민")
        let secondInvite = try await owner.inviteShared(id: next)
        _ = try await guest.joinShared(token: secondInvite.token, name: "별명")
        try await owner.syncOnce(id: next)
        let shelf = LibraryIndex(books: owner.archive.books, group: CompanionGroup([friend]))
        XCTAssertEqual(Set(shelf.books.map(\.id)), Set([id, next]))
        XCTAssertEqual(owner.archive.joinedFriends, [friend: "별명"])
        XCTAssertEqual(owner.book(id)?.participantName(friend, lang: .ko), "민")
        XCTAssertEqual(owner.book(next)?.participantName(friend, lang: .ko), "별명")

        // A shot from Home must remain private even when the last open diary was shared.
        try await capture("window", minute: 5, in: nil, on: owner)
        XCTAssertNil(owner.archive.current?.sharing)
        XCTAssertEqual(owner.archive.current?.photos.count, 1)
        try await owner.syncOnce(id: next)
        try await guest.syncOnce(id: next)
        XCTAssertEqual(guest.archive.current?.photos.count, 0)
    }

    @MainActor
    func testTwoFriendsWithTheSameNameHaveSeparateIdentitiesAndNoLocalAlias() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MemoryDiaryServer()
        let me = try client(in: root.appendingPathComponent("me"), service: MemoryClient(uid: "me", server: server))
        let id = try await me.createShared(title: "One", date: .now, name: "Alex")
        for uid in ["friend1", "friend2"] {
            let friend = try client(in: root.appendingPathComponent(uid), service: MemoryClient(uid: uid, server: server))
            let invite = try await me.inviteShared(id: id)
            _ = try await friend.joinShared(token: invite.token, name: "Ren")
            try await me.syncOnce(id: id)
        }
        let book = try XCTUnwrap(me.book(id))
        let a = try XCTUnwrap(book.sharing?.people["friend1"])
        let b = try XCTUnwrap(book.sharing?.people["friend2"])
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(Language.ko.name(a), "Ren")
        XCTAssertEqual(Language.ko.name(b), "Ren")
        let legacyKey = "diary.person.\(a)"
        let saved = UserDefaults.diaryPreferences.string(forKey: legacyKey)
        defer { UserDefaults.diaryPreferences.set(saved, forKey: legacyKey) }
        UserDefaults.diaryPreferences.set("Old override", forKey: legacyKey)
        XCTAssertEqual(book.participantName(a, lang: .ko), "Ren")
        XCTAssertEqual(book.participantName(b, lang: .ja), "Ren")
        XCTAssertEqual(me.archive.joinedFriends, [a: "Ren", b: "Ren"])
        XCTAssertEqual(me.archive.invitableFriends(uid: "me", excluding: ["friend1"]), [b: "Ren"])
        XCTAssertTrue(me.archive.invitableFriends(uid: "another").isEmpty)
        XCTAssertEqual(try me.archive.recipients(for: [b], uid: "me"), [DiaryRecipient(uid: "friend2", sourceID: id)])
        XCTAssertThrowsError(try me.archive.recipients(for: [a, a], uid: "me"))
        var other = book
        other.id = UUID()
        other.sharing?.base.id = other.id
        other.sharing?.people["friend2"] = a
        let conflict = DiaryArchive(books: [book, other])
        XCTAssertNil(conflict.invitableFriends(uid: "me")[a])
        XCTAssertThrowsError(try conflict.recipients(for: [a], uid: "me"))
        me.reload()
        XCTAssertEqual(me.archive.joinedFriends, [a: "Ren", b: "Ren"])
        me.appleAccount = AppleAccount(uid: "me", user: "apple", needsLogin: true)
        XCTAssertTrue(me.visibleArchive.joinedFriends.isEmpty)
        XCTAssertTrue(me.visibleArchive.invitableFriends(uid: "me").isEmpty)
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
        let spread = await store.capture(photo, at: time, lang: .ko, bookID: id)
        XCTAssertEqual(spread?.hour, 12)
    }
}

/// A deterministic shared transport for ordinary tests. Authorization and wire validation
/// are exercised against Firebase by testFirebaseEmulatorRoundTrip and the server suite.
@MainActor private final class MemoryDiaryServer {
    var books: [UUID: SharedSnapshot] = [:]
    var links: [String: UUID] = [:]
    var images: [UUID: Data] = [:]
    var createError: DiaryServiceError?
    var conflicts = 0

    func update(_ id: UUID, _ change: (inout SharedSnapshot) -> Void) throws -> SharedSnapshot {
        guard var state = books[id] else { throw DiaryServiceError.forbidden }
        change(&state)
        // Firebase drops layout references when a photo leaves its hour.
        for i in state.scenes.indices {
            let hour = state.scenes[i].hourKey
            guard let order = state.scenes[i].photoOrder else { continue }
            let ids = Set(state.photos.filter { $0.hourKey == hour }.map(\.id))
            let kept = order.filter(ids.contains)
            state.scenes[i].photoOrder = kept.count >= 2 ? kept : nil
        }
        state.revision += 1
        books[id] = state
        return state
    }
}

@MainActor private struct MemoryClient: DiaryService {
    let uid: String
    let server: MemoryDiaryServer

    func userID(expectedUID: String?) async throws -> String {
        guard expectedUID == nil || expectedUID == uid else { throw DiaryServiceError.authentication }
        return uid
    }

    func create(id: UUID, title: String, date: Int, dayZone: String, name: String,
                place: String?) async throws -> SharedSnapshot {
        if let error = server.createError { throw error }
        if let existing = server.books[id] {
            guard existing.owner == uid else { throw DiaryServiceError.forbidden }
            return existing
        }
        let state = SharedSnapshot(id: id, title: title, date: date, dayZone: dayZone, owner: uid, revision: 1,
                                   members: [SharedMember(uid: uid, name: name)], photos: [], scenes: [], place: place)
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

    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data, place: String?, dayOffset: Int?) async throws -> SharedSnapshot {
        server.images[photoID] = jpeg
        return try server.update(id) {
            $0.photos.append(SharedPhoto(id: photoID, minute: minute, uid: uid, place: place, dayOffset: dayOffset))
        }
    }

    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot {
        server.images[photoID] = nil
        return try server.update(id) { $0.photos.removeAll { $0.id == photoID } }
    }

    func retime(id: UUID, photoID: UUID, minute: Int, place: String?, dayOffset: Int?) async throws -> SharedSnapshot {
        return try server.update(id) { book in
            if let index = book.photos.firstIndex(where: { $0.id == photoID && $0.uid == uid }) {
                book.photos[index].minute = minute
                if let dayOffset { book.photos[index].dayOffset = dayOffset == 0 ? nil : dayOffset }
                if let place { book.photos[index].place = DiaryPlace.normalized(place) }
            }
        }
    }

    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot {
        guard server.books[id]?.revision == revision else {
            server.conflicts += 1
            throw DiaryServiceError.conflict
        }
        return try server.update(id) { book in
            var updated = scene
            if updated.pagePlaces == nil { updated.pagePlaces = book.scenes.first { $0.hourKey == scene.hourKey }?.pagePlaces }
            if updated.pagePlaces?.isEmpty == true { updated.pagePlaces = nil }
            book.scenes.removeAll { $0.hourKey == scene.hourKey }
            book.scenes.append(updated)
        }
    }
}
#endif
