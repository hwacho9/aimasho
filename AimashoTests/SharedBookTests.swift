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

    func testSharedMidnightOnTwoDaysKeepsPhotosAndPagePlacesSeparate() throws {
        let a = SharedPhoto(id: UUID(), minute: 57, uid: "me")
        let b = SharedPhoto(id: UUID(), minute: 58, uid: "friend")
        let c = SharedPhoto(id: UUID(), minute: 32, uid: "me", dayOffset: 1)
        let remote = snapshot(photos: [a, b, c], scenes: [
            SharedScene(hour: 0, title: "Yesterday", notes: [], stickers: [], pagePlaces: [0: "Tokyo"]),
            SharedScene(hour: 0, title: "Today", notes: [], stickers: [], pagePlaces: [0: "Osaka"], dayOffset: 1)
        ])
        var book = try sync(remote, sources: [a.id: "a", b.id: "b", c.id: "c"])
        XCTAssertEqual(book.hours, [0, 24])
        XCTAssertEqual(book.photos.map(\.time), ["00:57", "00:58", "00:32"])
        XCTAssertEqual(book.pagePhotos(at: 0, page: 0).map(\.id), [a.id, b.id])
        XCTAssertEqual(book.pagePhotos(at: 24, page: 0).map(\.id), [c.id])
        XCTAssertEqual(book.pagePlace(at: 0, page: 0), "Tokyo")
        XCTAssertEqual(book.pagePlace(at: 24, page: 0), "Osaka")
        XCTAssertNil(book.nextSharedEdit)
        book.edit(24) { $0.title = "Day two" }
        guard case .edit(let sent) = book.nextSharedEdit else { return XCTFail("Missing day two edit") }
        XCTAssertEqual(sent.hour, 0)
        XCTAssertEqual(sent.dayOffset, 1)
        XCTAssertEqual(sent.pagePlaces, [0: "Osaka"])
    }

    func testSharingAndRecoveringThePreviousEveningKeepsItsOwnScene() throws {
        let shot = DiaryPhoto(source: "beach", minute: 1439, person: 0, dayOffset: -1)
        var book = DiaryBook(title: "Night", date: Date(), people: [0], photos: [shot])
        book.edit(-1) { $0.title = "Eve" }
        let base = try book.sharingBaseline(userID: "me", name: "Me")
        book.sharing = SharedBinding(base: base, userID: "me", people: ["me": 0])
        XCTAssertEqual(book.nextSharedEdit, .add(shot))
        var remote = base
        remote.revision += 1
        remote.photos = [SharedPhoto(id: shot.id, minute: 1439, uid: "me", dayOffset: -1)]
        let updated = try sync(remote, book, sent: .add(shot))
        XCTAssertEqual(updated.nextSharedEdit, .edit(SharedScene(hour: 23, title: "Eve", notes: [],
                                                               stickers: [], dayOffset: -1)))
        let draft = try XCTUnwrap(updated.unsentAlbumDraft())
        XCTAssertTrue(draft.photos.isEmpty)
        XCTAssertEqual(draft.scene(at: -1).title, "Eve")
    }

    func testUndoDateCorrectionAfterLostRetimeResponseExplicitlyResetsTheDay() throws {
        let shot = SharedPhoto(id: UUID(), minute: 32, uid: "me")
        var remote = snapshot(photos: [shot])
        var book = try sync(remote, sources: [shot.id: "a"])
        book.retime(shot.id, minute: 32, dayOffset: 1)
        let sent = book.nextSharedEdit
        XCTAssertEqual(sent, .retime(shot.id, 32, dayOffset: 1))
        remote.revision += 1
        remote.photos[0].dayOffset = 1
        book.sharing?.submittedRetime = remote.photos[0]
        book.retime(shot.id, minute: 32, dayOffset: 0)
        for edit in [nil, sent] {
            let merged = try sync(remote, book, sent: edit)
            XCTAssertEqual(merged.hours, [0])
            XCTAssertEqual(merged.nextSharedEdit, .retime(shot.id, 32, dayOffset: 0))
        }
    }

    func testRejectMalformedRemoteDayBeforeBuildingHourKeys() throws {
        let shot = SharedPhoto(id: UUID(), minute: 32, uid: "me", dayOffset: Int.max)
        XCTAssertThrowsError(try sync(snapshot(photos: [shot]), sources: [shot.id: "a"]))
        for scene in [
            SharedScene(hour: 0, title: "Invalid", notes: [], stickers: [], dayOffset: Int.min),
            SharedScene(hour: 24, title: "Invalid", notes: [], stickers: []),
            SharedScene(hour: Int.max, title: "Invalid", notes: [], stickers: [], dayOffset: -1)
        ] {
            XCTAssertThrowsError(try sync(snapshot(scenes: [scene])))
        }
    }

    func testSharedPlaceFollowsServerRevisionAndRejectsMalformedSnapshots() throws {
        let old = snapshot()
        let data = try JSONEncoder().encode(sync(old))
        let legacy = try JSONDecoder().decode(DiaryBook.self, from: data)
        XCTAssertNil(legacy.place)
        var next = old
        next.revision += 1
        next.place = "서촌"
        let current = try sync(next, legacy)
        XCTAssertEqual(current.place, "서촌")
        XCTAssertEqual(try sync(old, current), current)
        next.revision += 1
        for invalid in ["", " Not trimmed ", "First\nSecond", String(repeating: "A", count: 81)] {
            next.place = invalid
            XCTAssertThrowsError(try sync(next, current)) { error in
                XCTAssertEqual(error as? DiaryServiceError, .invalidResponse)
            }
        }
        next.place = nil
        XCTAssertNil(try sync(next, current).place)
    }

    func testChangingAlbumDayWhenTravelingKeepsOriginalClockAndTimeZone() throws {
        var origin = Calendar(identifier: .gregorian)
        origin.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(origin.date(from: DateComponents(year: 2026, month: 1, day: 3,
                                                                    hour: 23, minute: 57, second: 58)))
        let book = DiaryBook(title: "Trip", date: start, people: [0], dayZone: origin.timeZone.identifier)
        let device = Calendar(identifier: .gregorian)
        let originalDay = try XCTUnwrap(device.date(from: DateComponents(year: 2026, month: 1, day: 3)))
        XCTAssertEqual(try book.albumDate(on: originalDay), start)

        let summer = try XCTUnwrap(device.date(from: DateComponents(year: 2026, month: 7, day: 12)))
        let expected = try XCTUnwrap(origin.date(from: DateComponents(year: 2026, month: 7, day: 12,
                                                                      hour: 23, minute: 57, second: 58)))
        XCTAssertEqual(try book.albumDate(on: summer), expected)
    }

    func testLegacyPhotosAndScenesAcceptRemotePlacesAndOnlyUploaderCanChangePhotoPlace() throws {
        let mine = SharedPhoto(id: UUID(), minute: 601, uid: "me")
        let other = SharedPhoto(id: UUID(), minute: 602, uid: "friend")
        let scene = SharedScene(hour: 10, title: "Morning", notes: [], stickers: [])
        var remote = snapshot(photos: [mine, other], scenes: [scene])
        let legacy = try JSONEncoder().encode(sync(remote, sources: [mine.id: "a", other.id: "b"]))
        var book = try JSONDecoder().decode(DiaryBook.self, from: legacy)
        XCTAssertNil(book.photos.first?.place)
        XCTAssertNil(book.scene(at: 10).pagePlaces)
        remote.revision += 1
        remote.photos[1].place = "Pier"
        remote.scenes[0].pagePlaces = [0: "Beach"]
        book = try sync(remote, book)
        XCTAssertEqual(book.photos.last?.place, "Pier")
        XCTAssertEqual(book.pagePlace(at: 10, page: 0), "Beach")
        XCTAssertFalse(book.setPhotoPlace("Mine", for: other.id))
        book.photos[1].place = "Tampered"
        XCTAssertFalse(book.hasPendingEdits)
        XCTAssertTrue(book.setPhotoPlace("Shop", for: mine.id))
        remote.revision += 1
        remote.photos[0].minute = 600
        book = try sync(remote, book)
        XCTAssertEqual(book.photos.last?.place, "Pier")
        XCTAssertEqual(book.nextSharedEdit, .retime(mine.id, 600, place: "Shop"))
        let draft = try XCTUnwrap(book.unsentAlbumDraft())
        XCTAssertEqual(draft.photos.map(\.id), [mine.id])
        XCTAssertEqual(draft.photos.first?.place, "Shop")
        XCTAssertNil(draft.scene(at: 10).pagePlaces)
    }

    func testClearingPhotoPlaceDuringUploadAndUndoAfterInterruptedRetime() throws {
        var remote = snapshot()
        var book = try sync(remote)
        let shot = DiaryPhoto(source: "a", minute: 630, person: 0, place: "Cafe")
        book.add([shot])
        XCTAssertEqual(book.nextSharedEdit, .add(shot))
        XCTAssertTrue(book.setPhotoPlace(nil, for: shot.id))
        remote.revision += 1
        remote.photos = [SharedPhoto(id: shot.id, minute: shot.minute, uid: "me", place: "Cafe")]
        for response in [nil, SharedEdit.add(shot), book.nextSharedEdit] {
            let updated = try sync(remote, book, sent: response)
            XCTAssertNil(updated.photos.first?.place)
            XCTAssertEqual(updated.nextSharedEdit, .retime(shot.id, shot.minute, place: ""))
        }
        book = try sync(remote, book)
        let sent = book.nextSharedEdit
        book.sharing?.submittedRetime = SharedPhoto(id: shot.id, minute: shot.minute, uid: "me", place: "")
        XCTAssertTrue(book.setPhotoPlace("Cafe", for: shot.id))
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        remote.revision += 1
        remote.photos[0].place = nil
        for response in [nil, sent] {
            let updated = try sync(remote, book, sent: response)
            XCTAssertEqual(updated.nextSharedEdit, .retime(shot.id, shot.minute, place: "Cafe"))
        }
    }

    func testPagePlacesMergeBySheetAndUndoSurvivesAnotherPeersEdit() throws {
        let photos = (0..<5).map { SharedPhoto(id: UUID(), minute: 600 + $0, uid: "me") }
        let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, "sample") })
        let scene = SharedScene(hour: 10, title: "", notes: [], stickers: [], pagePlaces: [0: "Pier", 1: "Cafe"])
        var remote = snapshot(photos: photos, scenes: [scene])
        var book = try sync(remote, sources: sources)
        XCTAssertTrue(book.setPagePlace(nil, at: 10, page: 1))
        remote.revision += 1
        remote.scenes[0].pagePlaces?[0] = "Harbor"
        book = try sync(remote, book)
        guard case .edit(let sent) = book.nextSharedEdit else { return XCTFail("Missing place removal") }
        XCTAssertEqual(sent.pagePlaces, [0: "Harbor"])
        book.sharing?.submittedScene = sent
        XCTAssertTrue(book.setPagePlace("Cafe", at: 10, page: 1))
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        remote.revision += 2
        remote.scenes[0].pagePlaces = [0: "Dock"]
        let merged = try sync(remote, book)
        XCTAssertEqual(merged.scene(at: 10).pagePlaces, [0: "Dock", 1: "Cafe"])
        guard case .edit(let retry) = merged.nextSharedEdit else { return XCTFail("Lost undo") }
        XCTAssertEqual(retry.pagePlaces, [0: "Dock", 1: "Cafe"])
        remote.revision += 1
        remote.scenes = [retry]
        XCTAssertFalse(try sync(remote, merged, sent: .edit(retry)).hasPendingEdits)
    }

    func testPageDeletionKeepsShiftedPlaceUntilAllPhotoRemovalsAreAcknowledged() throws {
        let photos = (0..<5).map { SharedPhoto(id: UUID(), minute: 600 + $0, uid: "me") }
        let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, "sample") })
        let scene = SharedScene(hour: 10, title: "", notes: [], stickers: [], pagePlaces: [0: "Pier", 1: "Cafe"])
        var remote = snapshot(photos: photos, scenes: [scene])
        var book = try sync(remote, sources: sources)
        let removal = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        XCTAssertTrue(book.removePage(removal))
        XCTAssertNil(book.unsentAlbumDraft(), "A shifted shared place is not a new local contribution")
        for _ in 0..<4 {
            guard case .remove(let id) = book.nextSharedEdit else { return XCTFail("Missing photo removal") }
            remote.revision += 1
            remote.photos.removeAll { $0.id == id }
            book = try sync(remote, book, sent: .remove(id))
            XCTAssertEqual(book.scene(at: 10).pagePlaces, [0: "Cafe"])
        }
        guard case .edit(let shifted) = book.nextSharedEdit else { return XCTFail("Missing shifted place") }
        XCTAssertEqual(shifted.pagePlaces, [0: "Cafe"])
        // A second client reading between the image and scene writes cannot show the vanished sheet.
        let peer = try sync(remote, sources: sources)
        XCTAssertEqual(peer.scene(at: 10).pagePlaces, [0: "Pier"])
        remote.revision += 1
        remote.scenes = [shifted]
        book = try sync(remote, book, sent: .edit(shifted))
        XCTAssertFalse(book.hasPendingEdits)
        XCTAssertTrue(book.setPagePlace(nil, at: 10, page: 0))
        guard case .edit(let cleared) = book.nextSharedEdit else { return XCTFail("Missing explicit clear") }
        XCTAssertEqual(cleared.pagePlaces, [:])
        remote.revision += 1
        remote.scenes = []
        XCTAssertFalse(try sync(remote, book, sent: .edit(cleared)).hasPendingEdits)
    }

    func testDeletedDiaryRecoversOnlyNewPlacesWhenTheOriginalPageNoLongerExists() throws {
        let photos = (0..<5).map { SharedPhoto(id: UUID(), minute: 600 + $0, uid: "friend", place: "Pier") }
        let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, "sample") })
        let scene = SharedScene(hour: 10, title: "", notes: [], stickers: [], pagePlaces: [0: "Pier", 1: "Cafe"])
        var book = try sync(snapshot(photos: photos, scenes: [scene]), sources: sources)
        XCTAssertTrue(book.setPagePlace("Harbor", at: 10, page: 1))
        let draft = try XCTUnwrap(book.unsentAlbumDraft())
        XCTAssertTrue(draft.photos.isEmpty)
        XCTAssertEqual(draft.scene(at: 10).pagePlaces, [0: "Harbor"])
    }

    func testInvalidLocationsAreRejectedBeforePromotionAndDuringSync() throws {
        let shot = SharedPhoto(id: UUID(), minute: 610, uid: "me")
        let scene = SharedScene(hour: 10, title: "", notes: [], stickers: [])
        var remote = snapshot(photos: [shot], scenes: [scene])
        var original = DiaryBook(title: "Trip", date: .now, people: [0],
                                 photos: [DiaryPhoto(source: "mock", minute: 610, person: 0)], dayZone: "Asia/Tokyo")
        for invalid in ["", " Long ", "a\nb", String(repeating: "a", count: 81)] {
            remote.photos[0].place = invalid
            original.photos[0].place = invalid
            XCTAssertThrowsError(try sync(remote, sources: [shot.id: "a"]))
            XCTAssertThrowsError(try original.sharingBaseline(userID: "me", name: "Me"))
        }
        remote.photos[0].place = nil
        original.photos[0].place = nil
        for invalid in [[-1: "A"], [50: "B"], [0: "  "], [0: "a\nb"]] {
            remote.scenes[0].pagePlaces = invalid
            original.edit(10) { $0.pagePlaces = invalid }
            XCTAssertThrowsError(try sync(remote, sources: [shot.id: "a"]))
            XCTAssertThrowsError(try original.sharingBaseline(userID: "me", name: "Me"))
        }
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

    func testSharedLayoutSurvivesOfflineUploadAndPrunesDepartingPhotos() throws {
        let mine = SharedPhoto(id: UUID(), minute: 600, uid: "me")
        let friend = SharedPhoto(id: UUID(), minute: 615, uid: "friend")
        let departing = SharedPhoto(id: UUID(), minute: 630, uid: "friend")
        var remote = snapshot(photos: [mine, friend, departing])
        var book = try sync(remote, sources: [mine.id: "a", friend.id: "b", departing.id: "c"])
        let pending = DiaryPhoto(source: "d", minute: 640, person: 0)
        book.add([pending])
        XCTAssertTrue(book.swapPhotos(mine.id, pending.id, at: 10, page: 0))
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(book.nextSharedEdit, .add(pending))
        remote.revision += 2
        remote.photos.removeLast()
        remote.photos.append(SharedPhoto(id: pending.id, minute: pending.minute, uid: "me"))
        book = try sync(remote, book, sent: .add(pending))
        let order = [pending.id, friend.id, mine.id]
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0).map(\.id), order)
        guard case .edit(let scene) = book.nextSharedEdit else { return XCTFail("Missing layout") }
        remote.revision += 1
        remote.scenes = [scene]
        book = try sync(remote, book, sent: .edit(scene))
        XCTAssertFalse(book.hasPendingEdits)
        let reopened = try sync(remote, sources: [mine.id: "a", friend.id: "b", pending.id: "d"])
        XCTAssertEqual(reopened.pagePhotos(at: 10, page: 0).map(\.id), order)

        // Removing a local photo and a friend changing hours can leave no layout.
        book.remove(mine.id)
        remote.revision += 2
        remote.photos.removeFirst()
        remote.photos[0].minute = 670
        remote.scenes = []
        book = try sync(remote, book, sent: .remove(mine.id))
        XCTAssertTrue(book.scenes.isEmpty)
        XCTAssertFalse(book.hasPendingEdits)
    }

    func testRemovingOnePhotoDoesNotOverwriteThePeersNewLayout() throws {
        let mine = SharedPhoto(id: UUID(), minute: 610, uid: "me")
        let a = SharedPhoto(id: UUID(), minute: 615, uid: "friend")
        let b = SharedPhoto(id: UUID(), minute: 620, uid: "friend")
        let prior = SharedScene(hour: 10, title: "", notes: [], stickers: [], photoOrder: [a.id, mine.id, b.id])
        var remote = snapshot(photos: [mine, a, b], scenes: [prior])
        var book = try sync(remote, sources: [mine.id: "mine", a.id: "a", b.id: "b"])
        book.remove(mine.id)
        remote.revision += 2
        remote.photos.removeFirst()
        remote.scenes[0].photoOrder = [b.id, a.id]
        book = try sync(remote, book, sent: .remove(mine.id))
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0).map(\.id), [b.id, a.id])
        XCTAssertFalse(book.hasPendingEdits)
    }

    func testSharedLayoutUndoWhileSendingSurvivesTimeoutAndRelaunch() throws {
        let a = SharedPhoto(id: UUID(), minute: 610, uid: "friend")
        let b = SharedPhoto(id: UUID(), minute: 615, uid: "me")
        let prior = SharedScene(hour: 10, title: "", notes: [], stickers: [], photoOrder: [b.id, a.id])
        var remote = snapshot(photos: [a, b], scenes: [prior])
        var book = try sync(remote, sources: [a.id: "a", b.id: "b"])
        XCTAssertTrue(book.swapPhotos(a.id, b.id, at: 10, page: 0))
        guard case .edit(let sent) = book.nextSharedEdit else { return XCTFail("Missing layout") }
        XCTAssertEqual(sent.photoOrder, [a.id, b.id])
        book.sharing?.submittedScene = sent
        XCTAssertTrue(book.swapPhotos(a.id, b.id, at: 10, page: 0))
        book = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        remote.revision += 1
        remote.scenes = [sent]
        for response in [nil, SharedEdit.edit(sent)] {
            let merged = try sync(remote, book, sent: response)
            XCTAssertEqual(merged.nextSharedEdit, .edit(prior))
        }
    }

    func testInvalidRemoteLayoutCannotIntroduceDuplicatedOrUnrelatedPhotos() throws {
        let a = SharedPhoto(id: UUID(), minute: 610, uid: "friend")
        let b = SharedPhoto(id: UUID(), minute: 715, uid: "me")
        for order in [[a.id], [a.id, b.id], [a.id, UUID()], [a.id, a.id]] {
            let scene = SharedScene(hour: 10, title: "", notes: [], stickers: [], photoOrder: order)
            let remote = snapshot(photos: [a, b], scenes: [scene])
            XCTAssertThrowsError(try sync(remote, sources: [a.id: "a", b.id: "b"])) {
                XCTAssertEqual($0 as? DiaryServiceError, .invalidResponse)
            }
        }
    }

    func testDeletingSharedAlbumRecoversOnlyLocalUnsentWork() throws {
        let mine = SharedPhoto(id: UUID(), minute: 710, uid: "me")
        let theirs = SharedPhoto(id: UUID(), minute: 712, uid: "friend")
        let note = SharedNote(id: UUID(), uid: "friend", body: "See you")
        let scene = SharedScene(hour: 11, title: "Their title", notes: [note], stickers: [])
        var remote = snapshot(photos: [mine, theirs], scenes: [scene])
        remote.place = "Their place"
        var book = try sync(remote, sources: [mine.id: "mine", theirs.id: "theirs"])
        XCTAssertNil(book.unsentAlbumDraft())
        let first = DiaryPhoto(source: "new", minute: 715, person: 0)
        let second = DiaryPhoto(source: "newer", minute: 718, person: 0)
        book.add([first, second])
        XCTAssertTrue(book.swapPhotos(first.id, second.id, at: 11, page: 0))
        book.edit(11) { $0.notes.append(DiaryNote(person: 0, body: "Local")) }
        let draft = try XCTUnwrap(book.unsentAlbumDraft())
        XCTAssertNotEqual(draft.id, book.id)
        XCTAssertEqual(draft.people, [0])
        XCTAssertNil(draft.sharing)
        XCTAssertNil(draft.place)
        XCTAssertEqual(draft.photos.map(\.source), ["new", "newer"])
        XCTAssertEqual(draft.scene(at: 11).photoOrder, [second.id, first.id])
        XCTAssertEqual(draft.scene(at: 11).notes.map(\.body), ["Local"])
        XCTAssertEqual(draft.scene(at: 11).title, "")
        XCTAssertFalse(draft.hasPendingEdits)
    }

    func testOnlyTheUploaderCanDeleteASharedPhotoEvenWhenIAmTheDiaryOwner() throws {
        let mine = SharedPhoto(id: UUID(), minute: 600, uid: "me")
        let theirs = SharedPhoto(id: UUID(), minute: 600, uid: "friend")
        var remote = snapshot(photos: [mine, theirs])
        remote.owner = "me"
        var book = try sync(remote, sources: [mine.id: "a.jpg", theirs.id: "b.jpg"])
        let friendPhoto = try XCTUnwrap(book.photos.first { $0.id == theirs.id })
        let myPhoto = try XCTUnwrap(book.photos.first { $0.id == mine.id })
        XCTAssertFalse(book.canEditPhoto(friendPhoto))
        XCTAssertNil(book.pageRemoval(at: 10, page: 0))
        XCTAssertNil(book.remove(theirs.id))
        XCTAssertNil(book.nextSharedEdit)
        XCTAssertTrue(book.canEditPhoto(myPhoto))
        XCTAssertEqual(book.remove(mine.id), myPhoto)
        XCTAssertEqual(book.nextSharedEdit, .remove(mine.id))
        XCTAssertEqual(book.photos, [friendPhoto])
    }

    func testPageRemovalCannotEraseOrRenumberAFriendsNoteAfterSync() throws {
        let photos = (0..<5).map { SharedPhoto(id: UUID(), minute: 600 + $0, uid: "me") }
        let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, "\($0.id).jpg") })
        var remote = snapshot(photos: photos)
        remote.owner = "me"
        var book = try sync(remote, sources: sources)
        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        let note = SharedNote(id: UUID(), uid: "friend", body: "Hello", x: 0.2, y: 0.5, page: 1)
        remote.revision += 1
        remote.scenes = [SharedScene(hour: 10, title: "", notes: [note], stickers: [])]
        book = try sync(remote, book)
        let updated = book
        XCTAssertNil(book.pageRemoval(at: 10, page: 1))
        XCTAssertNil(book.pageRemoval(at: 10, page: 0))
        XCTAssertFalse(book.removePage(target))
        XCTAssertEqual(book, updated)
        XCTAssertFalse(book.hasPendingEdits)
    }

    func testDeletingOwnSharedPageQueuesOnlyItsPhotosAndPreservesEarlierContributions() throws {
        let friend = SharedPhoto(id: UUID(), minute: 600, uid: "friend")
        let mine = (1...6).map { SharedPhoto(id: UUID(), minute: 600 + $0, uid: "me") }
        let photos = [friend] + mine
        let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, "\($0.id).jpg") })
        let note = SharedNote(id: UUID(), uid: "friend", body: "Hello")
        let scene = SharedScene(hour: 10, title: "Cafe", notes: [note], stickers: [])
        var book = try sync(snapshot(photos: photos, scenes: [scene]), sources: sources)
        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 1))
        XCTAssertTrue(book.removePage(target))
        XCTAssertEqual(book.pendingPhotoRemovals, Set(photos.suffix(3).map(\.id)))
        XCTAssertEqual(book.photos.map(\.id), photos.prefix(4).map(\.id))
        XCTAssertEqual(book.scene(at: 10).notes.map(\.id), [note.id])
        XCTAssertEqual(book.scene(at: 10).title, "Cafe")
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
        XCTAssertEqual(url, "https://aimasho-invite.web.app/join#" + token)
        XCTAssertNil(URL(string: url)?.query)
        XCTAssertEqual(DiaryLink.token(from: url), token)
        let betaURL = DiaryLink.url(token: token, testFlightCode: "aBcd1234")
        XCTAssertEqual(betaURL.absoluteString, url + ".aBcd1234")
        XCTAssertEqual(DiaryLink.token(from: betaURL.absoluteString), token)
        XCTAssertEqual(DiaryLink.url(token: token, testFlightCode: "invalid!").absoluteString, url)
        XCTAssertEqual(DiaryLink.token(from: "aimasho://join?token=" + token), token)
        XCTAssertEqual(DiaryLink.token(from: "  " + token), token)
        for invalid in [url + "&token=" + token, url + "#extra", token + "A", String(token.dropLast()),
                        url + ".", url + ".bad", url + ".badcode!", url + ".abc12345.extra",
                        "http://aimasho-invite.web.app/join#" + token,
                        "https://aimasho-invite.web.app.example.org/join#" + token,
                        "https://aimasho-invite.web.app/join?token=" + token,
                        "https://aimasho-invite.web.app/join?utm=1#" + token,
                        "https://aimasho-invite.web.app:123/join#" + token,
                        "https://user@aimasho-invite.web.app/join#" + token,
                        "https://aimasho-invite.web.app/other#" + token,
                        "https://aimasho-invite.web.app/join#%41" + token.dropFirst(),
                        "aimasho://join?token=" + token + "&token=" + token,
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
        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        XCTAssertTrue(book.removePage(target))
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
