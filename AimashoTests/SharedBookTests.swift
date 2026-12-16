import XCTest
@testable import Aimasho

final class SharedBookTests: XCTestCase {
    private let people = ["me": 0, "friend": 7]

    private func snapshot(photos: [SharedPhoto] = [], scenes: [SharedScene] = []) -> SharedSnapshot {
        SharedSnapshot(id: UUID(), title: "Lunch", date: 1_798_000_000, dayZone: "Asia/Tokyo",
                       owner: "friend", revision: 1,
                       members: [SharedMember(uid: "friend", name: "Min"), SharedMember(uid: "me", name: "Min")],
                       photos: photos, scenes: scenes)
    }

    private func sync(_ remote: SharedSnapshot, _ local: DiaryBook? = nil, sources: [UUID: String] = [:],
                      sent: SharedEdit? = nil) throws -> DiaryBook {
        try DiaryBook.reconciled(remote, userID: "me", people: people, sources: sources,
                                 local: local, acknowledging: sent)
    }

    func testDifferentMinutesShareAnHourAndPrivateSelectionsStayLocal() throws {
        let mine = SharedPhoto(id: UUID(), minute: 12 * 60 + 10, uid: "me")
        let theirs = SharedPhoto(id: UUID(), minute: 12 * 60 + 45, uid: "friend")
        var remote = snapshot(photos: [mine, theirs])
        var book = try sync(remote, sources: [mine.id: "a.jpg", theirs.id: "b.jpg"])
        XCTAssertEqual(book.people, [0, 7])
        XCTAssertEqual(book.sharing?.isOwner, false)
        XCTAssertEqual(book.pictures(at: 12).map(\.person), [0, 7])
        XCTAssertEqual(book.spread(for: theirs.id)?.pair, 0)
        book.pick(theirs.id)
        book.paperID = "dusk"
        XCTAssertFalse(book.hasPendingEdits)

        remote.revision += 1
        remote.photos[1].minute = 13 * 60 + 1
        book = try sync(remote, book)
        XCTAssertEqual(book.hours, [12, 13])
        XCTAssertEqual(book.picks.map(\.source), ["b.jpg"])
        XCTAssertEqual(book.paperID, "dusk")
        XCTAssertFalse(book.hasPendingEdits)
        remote.revision += 1
        remote.photos.removeLast()
        book = try sync(remote, book)
        XCTAssertEqual(book.photos.map(\.id), [mine.id])
        XCTAssertFalse(book.hasPendingEdits)
    }

    func testPendingAddSurvivesRelaunchAndDeletionWinsEvenIfTheUploadFinished() throws {
        var remote = snapshot()
        var book = try sync(remote)
        let photo = DiaryPhoto(source: "new.jpg", minute: 100, person: 0)
        book.add([photo])
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        book = try sync(remote, book)
        XCTAssertEqual(book.nextSharedEdit, .add(photo))

        book.remove(photo.id)
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        remote.revision += 1
        remote.photos = [SharedPhoto(id: photo.id, minute: photo.minute, uid: "me")]
        for response in [nil, SharedEdit.add(photo)] {
            let merged = try sync(remote, book, sent: response)
            XCTAssertTrue(merged.photos.isEmpty)
            XCTAssertEqual(merged.nextSharedEdit, .remove(photo.id))
        }
        remote.revision += 1
        remote.photos = []
        let removed = try sync(remote, book, sent: .remove(photo.id))
        XCTAssertFalse(removed.hasPendingEdits)
        XCTAssertNil(removed.pendingPhotoRemovals)
    }

    func testUndoDuringRetimeIsStillPendingAfterAcknowledgement() throws {
        let shot = SharedPhoto(id: UUID(), minute: 10, uid: "me")
        var remote = snapshot(photos: [shot])
        var book = try sync(remote, sources: [shot.id: "a.jpg"])
        book.retime(shot.id, minute: 120)
        let sent = book.nextSharedEdit
        XCTAssertEqual(sent, .retime(shot.id, 120))
        book.retime(shot.id, minute: 10)
        remote.revision += 1
        remote.photos[0].minute = 120
        let merged = try sync(remote, book, sent: sent)
        XCTAssertEqual(merged.photos.first?.minute, 10)
        XCTAssertEqual(merged.nextSharedEdit, .retime(shot.id, 10))
        XCTAssertEqual(try sync(try XCTUnwrap(book.sharing?.base), merged), merged)
    }

    func testEditsMadeAfterAnUploadTimeoutSurviveAnIdempotentRetry() throws {
        var remote = snapshot()
        var book = try sync(remote)
        let shot = DiaryPhoto(source: "a.jpg", minute: 30, person: 0)
        let note = DiaryNote(person: 0, body: "First")
        book.add([shot])
        book.edit(10) { $0.notes.append(note) }
        remote.revision += 2
        remote.photos = [SharedPhoto(id: shot.id, minute: 30, uid: "me")]
        remote.scenes = [SharedScene(hour: 10, title: "", notes: [
            SharedNote(id: note.id, uid: "me", body: "First")
        ], stickers: [])]
        book.retime(shot.id, minute: 90)
        book.edit(10) { $0.notes[0].body = "Revised" }
        let merged = try sync(remote, book, sent: book.nextSharedEdit)
        XCTAssertEqual(merged.nextSharedEdit, .retime(shot.id, 90))
        XCTAssertEqual(merged.scene(at: 10).notes.map(\.body), ["Revised"])
    }

    func testPageConflictPreservesBothAdditionsAndNeverRestoresADeletedSticker() throws {
        let old = DiarySticker(kind: "sun", x: 0.2, y: 0.6)
        let own = DiarySticker(kind: "heart", x: 0.4, y: 0.5)
        let other = DiarySticker(kind: "shell", x: 0.7, y: 0.2)
        let note = SharedNote(id: UUID(), uid: "friend", body: "Hello")
        var remote = snapshot(scenes: [SharedScene(hour: 14, title: "", notes: [note], stickers: [old])])
        var book = try sync(remote)
        let localNote = DiaryNote(person: 0, body: "Hi")
        book.edit(14) {
            $0.stickers[0].move(x: 0.5, y: 0.1)
            $0.stickers.append(own)
            $0.notes.append(localNote)
        }
        remote.revision += 1
        remote.scenes[0].title = "Lunch"
        remote.scenes[0].notes[0].body = "Updated"
        remote.scenes[0].stickers = [other]
        book = try sync(remote, book)
        XCTAssertEqual(book.scene(at: 14).title, "Lunch")
        XCTAssertEqual(book.scene(at: 14).stickers, [other, own])
        XCTAssertEqual(book.scene(at: 14).notes.map(\.body), ["Updated", "Hi"])
        guard case .edit(let scene) = book.nextSharedEdit else { return XCTFail("Missing local edit") }
        XCTAssertEqual(scene.notes.map(\.uid), ["friend", "me"])
        XCTAssertEqual(scene.notes.last?.id, localNote.id)
        remote.revision += 1
        remote.scenes = [scene]
        book = try sync(remote, book, sent: .edit(scene))
        XCTAssertFalse(book.hasPendingEdits)
        book.edit(14) { $0.notes.removeFirst() }
        XCTAssertNil(book.nextSharedEdit, "A local change cannot erase a friend's note on the server")
    }

    func testUndoAfterInterruptedWriteIsKeptAcrossRelaunch() throws {
        let shot = SharedPhoto(id: UUID(), minute: 719, uid: "me")
        var remote = snapshot(photos: [shot])
        var book = try sync(remote, sources: [shot.id: "shot.jpg"])
        let note = SharedNote(id: UUID(), uid: "me", body: "Oops")
        let sent = SharedScene(hour: 11, title: "Lunch", notes: [note], stickers: [])
        book.sharing?.submittedScene = sent
        XCTAssertTrue(book.hasPendingEdits)
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        remote.revision += 1
        remote.scenes = [sent]
        let peer = SharedNote(id: UUID(), uid: "friend", body: "Hello")
        remote.scenes[0].notes.append(peer)
        book = try sync(remote, book)
        XCTAssertEqual(book.scene(at: 11).notes.map(\.body), ["Hello"])
        XCTAssertEqual(book.nextSharedEdit, .edit(SharedScene(hour: 11, title: "", notes: [peer], stickers: [])))
        remote.revision += 1
        remote.photos[0].minute = 722
        book.sharing?.submittedRetime = remote.photos[0]
        book = try sync(remote, book)
        XCTAssertEqual(book.nextSharedEdit, .retime(shot.id, 719))
    }

    func testOnlyTheExpectedOneUseLinkOrRawTokenIsAccepted() {
        let token = String(repeating: "A_", count: 21) + "-"
        let url = DiaryLink.url(token: token).absoluteString
        XCTAssertEqual(DiaryLink.token(from: url), token)
        XCTAssertEqual(DiaryLink.token(from: "  " + token), token)
        for invalid in [url + "&token=" + token, url + "#extra", token + "A", String(token.dropLast()),
                        "https://join?token=" + token, "aimasho://other?token=" + token,
                        "aimasho://someone@join?token=" + token, "aimasho://join/path?token=" + token] {
            XCTAssertNil(DiaryLink.token(from: invalid))
        }
    }

    func testErasingPageWhileItsCreationIsInFlightSendsAnEmptyPage() throws {
        var remote = snapshot()
        var book = try sync(remote)
        book.edit(10) {
            $0.title = "Cafe"
            $0.notes = [DiaryNote(person: 0, body: "Tea")]
            $0.stickers = [DiarySticker(kind: "soda", x: 0.5, y: 0.5)]
        }
        guard case .edit(let sent) = book.nextSharedEdit else { return XCTFail("Missing edit") }
        book.edit(10) { $0 = DiaryScene() }
        remote.revision += 1
        remote.scenes = [sent]
        let result = try sync(remote, book, sent: .edit(sent))
        XCTAssertTrue(result.scenes.isEmpty)
        XCTAssertEqual(result.nextSharedEdit, .edit(SharedScene(hour: 10, title: "", notes: [], stickers: [])))
    }

    func testPrivateDiariesIdentityCollisionsAndIncompleteDownloadsFailClosed() throws {
        var remote = snapshot()
        let personal = DiaryBook(id: remote.id, title: "Private", date: .now, people: [0])
        XCTAssertThrowsError(try sync(remote, personal))
        XCTAssertThrowsError(try DiaryBook.reconciled(remote, userID: "me", people: ["friend": 0, "me": 0],
                                                     sources: [:], local: nil))
        let shot = SharedPhoto(id: UUID(), minute: 600, uid: "friend")
        remote.photos = [shot]
        XCTAssertThrowsError(try sync(remote))
        remote.photos.append(shot)
        XCTAssertThrowsError(try sync(remote, sources: [shot.id: "a.jpg"]))
    }
}
