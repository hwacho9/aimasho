import XCTest
@testable import Aimasho

final class DiaryTests: XCTestCase {
    private func emptyBook() throws -> DiaryBook {
        let date = try XCTUnwrap(Calendar.current.date(
            from: DateComponents(year: 2026, month: 8, day: 29, hour: 9, minute: 45)
        ))
        return DiaryBook(title: "Trip", date: date, people: [0, 1, 2])
    }

    private func temporaryDisk() -> DiaryDisk {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return DiaryDisk(url: root.appendingPathComponent("library/books.json"))
    }

    func testIndependentFavoritesSurviveSortingAndRemoval() throws {
        var book = try emptyBook()
        let coffee = DiaryPhoto(source: "soda", minute: 760, person: 0)
        let sea = DiaryPhoto(source: "beach", minute: 1049, person: 0)
        let earlier = DiaryPhoto(source: "window", minute: 622, person: 0)
        book.add([coffee, sea, earlier])
        XCTAssertTrue(book.picks.isEmpty)
        book.pick(sea.id)
        book.pick(earlier.id)
        book.pick(UUID())
        XCTAssertEqual(book.picks.map(\.id), [earlier.id, sea.id])
        book.pick(earlier.id)
        XCTAssertEqual(book.picks.map(\.id), [sea.id])
        XCTAssertEqual(book.remove(sea.id)?.source, "beach")
        XCTAssertNil(book.remove(sea.id))
        XCTAssertTrue(book.picks.isEmpty)
        XCTAssertEqual(book.photos.map(\.id), [earlier.id, coffee.id])
    }

    func testRetimeMovesOnlyPhotoAndFindsItsNewSpread() throws {
        var book = try emptyBook()
        let last = DiaryPhoto(source: "friends", minute: 932, person: 0, isPick: true)
        book.add([last, DiaryPhoto(source: "crossing", minute: 618, person: 0),
                  DiaryPhoto(source: "soda", minute: 619, person: 0)])
        book.edit(15) { $0.title = "At the beach" }
        book.retime(last.id, minute: 620)
        book.retime(last.id, minute: 1440)
        XCTAssertEqual(book.hours, [10, 15])
        XCTAssertEqual(book.spread(for: last.id)?.hour, 10)
        XCTAssertEqual(book.spread(for: last.id)?.pair, 0)
        XCTAssertEqual(book.picks.first?.minute, 620)
        XCTAssertEqual(book.scene(at: 15).title, "At the beach")
    }

    func testFourPerPageAndMovableNotesSurviveArchiveAndShrinkingPages() throws {
        var book = try emptyBook()
        let shots = (0..<5).map { DiaryPhoto(source: "soda", minute: 600 + $0, person: 0) }
        book.add(shots)
        XCTAssertEqual(book.pageCount(at: 10), 2)
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), Array(shots.prefix(4)))
        XCTAssertEqual(book.pagePhotos(at: 10, page: 1), [shots[4]])
        XCTAssertEqual(book.spread(for: shots[3].id)?.pair, 0)
        XCTAssertEqual(book.spread(for: shots[4].id)?.pair, 1)
        var note = DiaryNote(person: 0, body: "Cafe")
        note.move(x: 0.3, y: 0.68, page: 1)
        book.edit(10) { $0.notes = [note] }
        let data = try JSONEncoder().encode(book)
        book = try JSONDecoder().decode(DiaryBook.self, from: data)
        XCTAssertTrue(book.pageNotes(at: 10, page: 0).isEmpty)
        XCTAssertEqual(book.pageNotes(at: 10, page: 1), [note])
        book.remove(shots[4].id)
        XCTAssertEqual(book.pageNotes(at: 10, page: 0), [note])
        XCTAssertTrue(book.pagePhotos(at: 10, page: 1).isEmpty)
    }

    func testClockBoundariesStableOrderAndInvalidOrDuplicatePhotos() throws {
        var book = try emptyBook()
        let first = DiaryPhoto(source: "first", minute: 60, person: 0)
        let second = DiaryPhoto(source: "second", minute: 60, person: 1)
        let third = DiaryPhoto(source: "third", minute: 60, person: 2)
        book.add([first, first, second,
                  DiaryPhoto(source: "late", minute: 1439, person: 2),
                  DiaryPhoto(source: "bad", minute: -1, person: 0)])
        book.add([third, first, DiaryPhoto(source: "early", minute: 0, person: 1),
                  DiaryPhoto(source: "bad", minute: 1440, person: 0),
                  DiaryPhoto(source: "stranger", minute: 130, person: 3)])
        XCTAssertEqual(book.photos.map(\.time), ["00:00", "01:00", "01:00", "01:00", "23:59"])
        XCTAssertEqual(book.pictures(at: 1).map(\.id), [first.id, second.id, third.id])
        XCTAssertEqual(book.hours, [0, 1, 23])
    }

    func testNotesAndStickersHaveTheirOwnHoursWithoutAnyPhoto() throws {
        var book = try emptyBook()
        XCTAssertEqual(book.startMinute, 585)
        XCTAssertEqual(book.hours, [9])

        var sticker = DiarySticker(kind: "sun", x: 0.5, y: 0.5)
        sticker.move(x: 1.5, y: -0.3)
        XCTAssertEqual(sticker.x, 0.91)
        XCTAssertEqual(sticker.y, 0.14)
        book.edit(23) { $0.stickers.append(sticker) }
        book.edit(0) { $0.notes.append(DiaryNote(person: 2, body: "같이 걷자")) }
        book.edit(13) { $0.title = "Lunch" }
        book.edit(24) { $0.title = "Invalid" }
        book.edit(-1) { $0.stickers.append(sticker) }
        XCTAssertEqual(book.hours, [0, 13, 23])
        XCTAssertTrue(book.picks.isEmpty)

        let photo = DiaryPhoto(source: "beach", minute: 30, person: 0)
        book.add([photo])
        book.remove(photo.id)
        XCTAssertEqual(book.scene(at: 0).notes.first?.body, "같이 걷자")
        XCTAssertEqual(book.scene(at: 23).stickers, [sticker])
        for hour in book.hours { book.edit(hour) { $0 = DiaryScene() } }
        XCTAssertTrue(book.scenes.isEmpty)
        XCTAssertEqual(book.hours, [9])
    }

    func testLocalizedSamplesKeepSelectionsAndUserNotes() throws {
        let samples = DiaryBook.samples
        var outing = try XCTUnwrap(samples.first)
        XCTAssertEqual(outing.hours, [10, 12, 15, 17])
        XCTAssertEqual(outing.photos.count, 8)
        XCTAssertEqual(outing.picks.map(\.source), ["crossing", "soda", "friends"])
        outing.edit(10) { $0.notes.append(DiaryNote(person: 2, body: "오늘 좋았어")) }
        let ja = outing.localized(.ja)
        XCTAssertEqual(ja.title, "夏の終わり、鎌倉")
        XCTAssertEqual(ja.scene(at: 10).title, "海が見える席")
        XCTAssertEqual(ja.scene(at: 10).notes.map(\.body), ["3人とも窓側に座りたくて 笑", "오늘 좋았어"])
        XCTAssertEqual(ja.picks, outing.picks)
        XCTAssertEqual(outing.localized(.ko).title, "여름의 끝, 가마쿠라")
        XCTAssertEqual(samples.last?.localized(.ja).title, "お昼休みの小さな旅")
        XCTAssertEqual(samples.last?.hours, [12])
        let custom = try emptyBook()
        XCTAssertEqual(custom.localized(.ja), custom)
    }

    func testArchiveSafelyTransitionsToAndFromEmpty() throws {
        var archive = DiaryArchive(books: [])
        XCTAssertNil(archive.current)
        archive.update { _ in XCTFail("No book should be updated") }
        let first = try emptyBook()
        let second = try emptyBook()
        archive.insert(first)
        archive.insert(second)
        XCTAssertEqual(archive.activeID, second.id)
        archive.update { $0.title = "Edited" }
        XCTAssertEqual(archive.current?.title, "Edited")
        archive.remove(second.id)
        XCTAssertEqual(archive.current, first)
        archive.remove(first.id)
        XCTAssertNil(archive.current)
        XCTAssertNil(archive.activeID)
    }

    func testDiskRoundTripRetainsSelectionAndFailedSaveKeepsExistingArchive() throws {
        let disk = temporaryDisk()
        XCTAssertNil(try disk.load())
        var archive = DiaryArchive(books: DiaryBook.samples)
        try disk.save(archive)
        archive.activeID = archive.books.last?.id
        archive.update { $0.edit(12) { $0.notes.append(DiaryNote(person: 0, body: "저장")) } }
        try disk.save(archive)
        XCTAssertEqual(try DiaryDisk(url: disk.url).load(), archive)

        var invalid = archive
        invalid.update { $0.edit(12) { $0.stickers.append(DiarySticker(kind: "sun", x: .nan, y: 0.4)) } }
        XCTAssertThrowsError(try disk.save(invalid))
        XCTAssertEqual(try disk.load(), archive)

        let empty = DiaryArchive(books: [])
        try disk.save(empty)
        XCTAssertEqual(try disk.load(), empty)
    }

    func testCorruptArchiveIsNotTreatedAsAnAbsentFileOrOverwritten() throws {
        let disk = temporaryDisk()
        try disk.save(DiaryArchive(books: []))
        let corrupt = Data("{\"books\":[".utf8)
        try corrupt.write(to: disk.url)
        XCTAssertThrowsError(try disk.load()) { XCTAssertTrue($0 is DecodingError) }
        XCTAssertEqual(try Data(contentsOf: disk.url), corrupt)
    }

    func testOldArchiveRoundTripsWithoutLosingAttachedFields() throws {
        let disk = temporaryDisk()
        let book = try emptyBook()
        let data = try JSONEncoder().encode(book)
        var original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let payload: [String: Any] = [
            "id": UUID().uuidString, "step": 3, "title": "Trip", "people": [0, 2],
            "options": [["day": 200.6, "answers": ["0": 1, "2": 2]]], "time": 250.6,
            "pickedDay": 200.6, "guestName": "Friend", "station": 2, "early": 3,
            "tasks": [["id": UUID().uuidString, "title": "Camera", "done": true]], "yen": 7285
        ]
        original["plan"] = payload
        let legacy = try JSONDecoder().decode(DiaryBook.self, from: JSONSerialization.data(withJSONObject: original))
        XCTAssertEqual(legacy.paperStyle, .classic)
        var archive = DiaryArchive(books: [legacy])
        archive.update { $0.paperID = "dusk" }
        try disk.save(archive)
        let edited = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(edited.paperStyle, .dusk)
        let restored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited.plan))
        XCTAssertEqual(restored as? NSDictionary, payload as NSDictionary)
    }

    @MainActor
    func testAutoCaptureCreatesOnlyOneBookAndSkipsSameDaySample() async throws {
        let disk = temporaryDisk()
        let sample = try XCTUnwrap(DiaryBook.samples.first)
        try disk.save(DiaryArchive(books: [sample]))
        let store = DiaryStore(disk: disk)
        let file = try XCTUnwrap(Resources.url("soda", "jpg"))
        let photo = try PhotoFiles.prepare(Data(contentsOf: file))
        let shutter = sample.date.addingTimeInterval(7 * 60)
        defer { store.archive.current?.photos.forEach { PhotoFiles.remove($0.source) } }
        for index in 0..<3 {
            let spread = await store.capture(photo, at: shutter, lang: .ko)
            XCTAssertEqual(spread?.hour, 10)
            XCTAssertEqual(spread?.pair, index / DiaryBook.photosPerPage)
        }
        let restored = try XCTUnwrap(disk.load())
        let personal = try XCTUnwrap(restored.current)
        XCTAssertEqual(restored.books.count, 2)
        XCTAssertEqual(restored.books.last, sample)
        XCTAssertFalse(personal.isSample)
        XCTAssertEqual(personal.people, [0])
        XCTAssertEqual(personal.photos.map(\.time), ["10:07", "10:07", "10:07"])
        XCTAssertTrue(personal.photos.allSatisfy { PhotoFiles.image($0.source) != nil })
        XCTAssertEqual(try PhotoFiles.storedJPEG(personal.photos[0].source), photo.jpeg)
        XCTAssertThrowsError(try PhotoFiles.storedJPEG("../diaries.json"))
    }

    func testCalendarPreservesTheLocalDayOfAnOutingAfterTravel() throws {
        var japan = Calendar(identifier: .gregorian)
        japan.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var california = japan
        california.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let capture = try XCTUnwrap(japan.date(from: DateComponents(year: 2026, month: 8, day: 1, hour: 1)))
        var library = DiaryArchive(books: [])
        library.ensureDay(at: capture, lang: .ja, calendar: japan)
        let book = try XCTUnwrap(library.current)
        XCTAssertEqual(book.startMinute, 60)
        XCTAssertEqual(california.component(.month, from: capture), 7)
        let local = book.calendarDate(in: california)
        XCTAssertEqual(california.component(.month, from: local), 8)
        XCTAssertNil(library.bookForCapture(at: capture, calendar: california))
        XCTAssertEqual(library.bookForCapture(at: local, calendar: california), book)
        XCTAssertEqual(LibraryIndex(books: [book], month: local, day: local, calendar: california).books, [book])
    }

    func testMidnightAndMultipleOutingsChooseIntendedDiary() throws {
        let start = Calendar.current.startOfDay(for: try emptyBook().date)
        let before = start.addingTimeInterval(-1)
        var library = DiaryArchive(books: [])
        library.ensureDay(at: before, lang: .ja)
        let yesterday = try XCTUnwrap(library.current)
        library.ensureDay(at: start, lang: .ja)
        let first = try XCTUnwrap(library.current)
        XCTAssertNotEqual(yesterday.id, first.id)
        let second = DiaryBook(title: "Night", date: start, people: [0])
        library.insert(second)
        library.activeID = first.id
        library.ensureDay(at: start, lang: .ja)
        XCTAssertEqual(library.activeID, first.id)
        library.activeID = yesterday.id
        library.ensureDay(at: start, lang: .ja)
        XCTAssertEqual(library.activeID, second.id)
        XCTAssertEqual(library.books.count, 3)
    }

    @MainActor
    func testFailureRollsBackNewDayAndRemovesUncommittedFiles() async throws {
        let disk = temporaryDisk()
        let store = DiaryStore(disk: disk)
        let old = store.archive
        let file = try XCTUnwrap(Resources.url("soda", "jpg"))
        let source = try PhotoFiles.write(PhotoFiles.prepare(Data(contentsOf: file)))
        defer { PhotoFiles.remove(source) }
        XCTAssertNotNil(PhotoFiles.image(source))
        try FileManager.default.createDirectory(at: disk.url, withIntermediateDirectories: true)
        let result = store.receive([PhotoDraft(source: source, minute: 0, person: 0)], on: .now)
        XCTAssertNil(result)
        XCTAssertTrue(store.savingFailed)
        XCTAssertEqual(store.archive, old)
        XCTAssertNil(PhotoFiles.image(source))
    }
}
