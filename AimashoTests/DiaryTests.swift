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

    func testLanguageUsesFirstSupportedDevicePreferenceAndPreservesExistingCodes() {
        XCTAssertEqual(Language.preferred(in: ["en-GB", "ja-JP"]), .en)
        XCTAssertEqual(Language.preferred(in: ["fr-CA", "en-US"]), .en)
        XCTAssertEqual(Language.preferred(in: ["ja", "en"]), .ja)
        XCTAssertEqual(Language.preferred(in: ["ko-KR", "en"]), .ko)
        XCTAssertEqual(Language.preferred(in: []), .ko)
        XCTAssertEqual(Language(rawValue: "ja"), .ja)
        XCTAssertEqual(Language(rawValue: "ko"), .ko)
        XCTAssertEqual(Language.en.count(1, "photo"), "1 photo")
        XCTAssertEqual(Language.en.count(0, "friend"), "0 friends")
        XCTAssertEqual(Language.en.count(2, "diary", "diaries"), "2 diaries")
        XCTAssertEqual(DiarySticker.label(for: "cherry", lang: .en), "Cherries")
    }

    @MainActor
    func testFirstLaunchDoesNotSeedDiariesOrFictionalAuthors() {
        let store = DiaryStore(disk: temporaryDisk(), service: nil)
        XCTAssertTrue(store.archive.books.isEmpty)
        XCTAssertNil(store.visibleArchive.current)
        XCTAssertTrue(store.visibleArchive.joinedFriends.isEmpty)
        XCTAssertEqual(Language.ko.name(0), "나")
        XCTAssertEqual(Language.ja.name(0), "自分")
        XCTAssertEqual(Language.en.name(0), "Me")
        for person in [1, 2, 3, 9001] {
            let key = "diary.person.\(person)"
            let saved = UserDefaults.diaryPreferences.string(forKey: key)
            defer { UserDefaults.diaryPreferences.set(saved, forKey: key) }
            UserDefaults.diaryPreferences.set("legacy alias", forKey: key)
            XCTAssertEqual(Language.ko.name(person), "작성자")
            XCTAssertEqual(Language.ja.name(person), "投稿者")
        }
    }

    @MainActor
    func testSameDiaryCaptureAt0032AfterYesterday0057And0058OpensANewDay() async throws {
        let calendar = Calendar(identifier: .gregorian)
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0, minute: 57)))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 0, minute: 32)))
        var book = DiaryBook(title: "Night", date: yesterday, people: [0], dayZone: calendar.timeZone.identifier)
        let base = try book.sharingBaseline(userID: "me", name: "Me")
        book.sharing = SharedBinding(base: base, userID: "me", people: ["me": 0])
        book.add([DiaryPhoto(source: "beach", minute: 57, person: 0),
                  DiaryPhoto(source: "window", minute: 58, person: 0)])
        book.edit(0) { $0.title = "Yesterday" }
        let disk = temporaryDisk()
        try disk.save(DiaryArchive(books: [book]))
        let store = DiaryStore(disk: disk, service: nil)
        let file = try XCTUnwrap(Resources.url("soda", "jpg"))
        let photo = try PhotoFiles.prepare(Data(contentsOf: file))
        defer { store.archive.current?.photos.filter { !["beach", "window"].contains($0.source) }.forEach { PhotoFiles.remove($0.source) } }
        let position = await store.capture(photo, at: today, lang: .ko, bookID: book.id)
        let saved = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(saved.id, book.id)
        XCTAssertEqual(saved.hours, [0, 24])
        XCTAssertEqual(saved.pagePhotos(at: 0, page: 0).map(\.time), ["00:57", "00:58"])
        XCTAssertEqual(saved.pagePhotos(at: 24, page: 0).map(\.time), ["00:32"])
        XCTAssertEqual(saved.photos.map(\.time), ["00:57", "00:58", "00:32"])
        XCTAssertEqual(saved.scene(at: 24).title, "")
        XCTAssertEqual(position?.hour, 24)
        XCTAssertEqual(position?.pair, 0)
    }

    @MainActor
    func testImportAndCorrectionKeepSameClockOnDifferentDatesSeparate() throws {
        let disk = temporaryDisk()
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T15:50:00Z"))
        var book = DiaryBook(title: "Tokyo", date: date, people: [0], dayZone: "Asia/Tokyo")
        book.add([DiaryPhoto(source: "beach", minute: 32, person: 0)])
        book.edit(0) { $0.title = "Jan 1" }
        try disk.save(DiaryArchive(books: [book]))
        let store = DiaryStore(disk: disk, service: nil)
        let earlier = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z"))
        let later = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-02T00:00:00Z"))
        let page = store.receive([PhotoDraft(source: "soda", minute: 32, person: 0, day: later),
                                  PhotoDraft(source: "shell", minute: 1439, person: 0, day: earlier)])
        XCTAssertEqual(page?.hour, 24)
        var saved = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(saved.hours, [-1, 0, 24])
        XCTAssertEqual(saved.photos.map(\.source), ["shell", "beach", "soda"])
        XCTAssertEqual(saved.day(for: -1), earlier)
        XCTAssertEqual(saved.day(for: 24), later)
        XCTAssertEqual(DiaryPagePosition(hour: -1, pair: 0).neighbor(1, in: saved)?.hour, 0)
        XCTAssertEqual(DiaryPagePosition(hour: 0, pair: 0).neighbor(1, in: saved)?.hour, 24)
        let legacy = try XCTUnwrap(saved.photos.first { $0.source == "beach" })
        saved.retime(legacy.id, minute: 32, dayOffset: 1)
        XCTAssertEqual(saved.spread(for: legacy.id)?.hour, 24)
        XCTAssertEqual(saved.scene(at: 0).title, "Jan 1")
        XCTAssertTrue(saved.pictures(at: 0).isEmpty)
        XCTAssertEqual(saved.pictures(at: 24).count, 2)
        XCTAssertTrue(saved.setPagePlace("Cafe", at: 24, page: 0))
        let laterPhoto = try XCTUnwrap(saved.photos.first { $0.source == "soda" })
        XCTAssertTrue(saved.swapPhotos(legacy.id, laterPhoto.id, at: 24, page: 0))
        saved.retime(legacy.id, minute: 33)
        XCTAssertEqual(saved.spread(for: legacy.id)?.hour, 24)
        saved.retime(legacy.id, minute: 32, dayOffset: 0)
        XCTAssertEqual(saved.spread(for: legacy.id)?.hour, 0)
        XCTAssertNil(saved.scene(at: 24).photoOrder)
        XCTAssertTrue(saved.removePage(try XCTUnwrap(saved.pageRemoval(at: 24, page: 0))))
        XCTAssertEqual(saved.hours, [-1, 0])
        XCTAssertEqual(saved.scene(at: 0).title, "Jan 1")
    }

    @MainActor
    func testOpenDiaryCameraStaysInThatDiaryButHomeUsesToday() async throws {
        let disk = temporaryDisk()
        let calendar = Calendar(identifier: .gregorian)
        let initial = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59)))
        let shutter = try XCTUnwrap(calendar.date(byAdding: .minute, value: 1, to: initial))
        let book = DiaryBook(title: "New Year", date: initial, people: [0])
        try disk.save(DiaryArchive(books: [book]))
        let store = DiaryStore(disk: disk, service: nil)
        let file = try XCTUnwrap(Resources.url("soda", "jpg"))
        let photo = try PhotoFiles.prepare(Data(contentsOf: file))
        defer { store.archive.books.flatMap(\.photos).forEach { PhotoFiles.remove($0.source) } }
        let inside = await store.capture(photo, at: shutter, lang: .ko, bookID: book.id)
        XCTAssertEqual(inside?.hour, 24)
        XCTAssertEqual(store.archive.books.count, 1)
        XCTAssertEqual(store.archive.current?.id, book.id)
        let home = await store.capture(photo, at: shutter, lang: .ko)
        XCTAssertEqual(home?.hour, 0)
        XCTAssertEqual(store.archive.books.count, 2)
        XCTAssertNotEqual(store.archive.current?.id, book.id)
    }

    func testCalendarDayDifferenceIgnoresDSTAndRejectsInvalidDates() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let before = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T08:58:00Z"))
        let after = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-09T07:32:00Z"))
        let start = DiaryTimeline.day(of: before, in: zone)
        XCTAssertEqual(DiaryTimeline.days(from: start, to: DiaryTimeline.day(of: after, in: zone)), 1)
        XCTAssertEqual(DiaryTimeline.clockHour(-1), 23)
        XCTAssertEqual(DiaryTimeline.dayOffset(for: -24), -1)
        XCTAssertEqual(DiaryTimeline.dayOffset(for: -25), -2)
        XCTAssertNil(DiaryTimeline.day(year: 2026, month: 2, day: 29))
        XCTAssertNotNil(DiaryTimeline.day(year: 2028, month: 2, day: 29))
    }

    func testPagingTraversesAllSheetsBeforeTheNextHourAndBack() throws {
        var book = try emptyBook()
        book.add((0..<5).map { DiaryPhoto(source: "shot\($0)", minute: 600 + $0, person: 0) })
        book.edit(16) { $0.title = "Dinner" }
        let first = DiaryPagePosition(hour: 10, pair: 0)
        let second = DiaryPagePosition(hour: 10, pair: 1)
        let last = DiaryPagePosition(hour: 16, pair: 0)
        XCTAssertNil(first.neighbor(-1, in: book))
        XCTAssertEqual(first.neighbor(1, in: book), second)
        XCTAssertEqual(second.neighbor(1, in: book), last)
        XCTAssertEqual(last.neighbor(-1, in: book), second)
        XCTAssertEqual(second.neighbor(-1, in: book), first)
        XCTAssertNil(last.neighbor(1, in: book))
    }

    func testPageDragRejectsVerticalMovementAndShortDragsButHonorsFlicks() {
        func turn(_ x: CGFloat, _ y: CGFloat, _ projectedX: CGFloat) -> Int? {
            DiaryPageSwipe.turn(CGSize(width: x, height: y), predictedX: projectedX, width: 360)
        }
        XCTAssertNil(turn(-70, 100, -300))
        XCTAssertNil(turn(40, 0, 55))
        XCTAssertNil(turn(45, 0, -200))
        XCTAssertNil(turn(4, 0, 300))
        XCTAssertEqual(turn(-130, 30, -130), 1)
        XCTAssertEqual(turn(110, -10, 115), -1)
        XCTAssertEqual(turn(-36, -8, -220), 1)
        XCTAssertEqual(turn(30, 5, 210), -1)
        XCTAssertEqual(DiaryPageSwipe.offset(-110, width: 360, atEdge: false), -110)
        XCTAssertEqual(DiaryPageSwipe.offset(400, width: 360, atEdge: false), 360)
        XCTAssertGreaterThan(DiaryPageSwipe.offset(-110, width: 360, atEdge: true), -40)
    }

    func testSwappingPhotosOnlyChangesVisibleSlotsAndPagePrint() throws {
        var book = try emptyBook()
        let photos = (0..<6).map { DiaryPhoto(source: "shot\($0)", minute: 600 + $0, person: $0 % 2, isPick: $0 == 2) }
        book.add(photos)
        book.edit(10) {
            $0.notes = [DiaryNote(person: 1, body: "Coffee", x: 0.3, y: 0.5, page: 1)]
            $0.stickers = [DiarySticker(kind: "sun", x: 0.4, y: 0.2)]
        }
        let scene = book.scene(at: 10)
        let before = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        XCTAssertFalse(book.swapPhotos(photos[0].id, photos[0].id, at: 10, page: 0))
        XCTAssertFalse(book.swapPhotos(photos[0].id, photos[4].id, at: 10, page: 0))
        XCTAssertFalse(book.swapPhotos(photos[0].id, UUID(), at: 10, page: 0))
        XCTAssertFalse(book.swapPhotos(photos[0].id, photos[1].id, at: 11, page: 0))
        XCTAssertEqual(book.scene(at: 10), scene)
        XCTAssertTrue(book.swapPhotos(photos[0].id, photos[2].id, at: 10, page: 0))
        XCTAssertTrue(book.swapPhotos(photos[4].id, photos[5].id, at: 10, page: 1))
        XCTAssertFalse(book.removePage(before))
        let disk = temporaryDisk()
        try disk.save(DiaryArchive(books: [book]))
        book = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(book.photos, photos)
        XCTAssertEqual(book.pictures(at: 10), photos)
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), [photos[2], photos[1], photos[0], photos[3]])
        XCTAssertEqual(book.pagePhotos(at: 10, page: 1), [photos[5], photos[4]])
        XCTAssertEqual(book.pageNotes(at: 10, page: 1), scene.notes)
        XCTAssertEqual(book.scene(at: 10).stickers, scene.stickers)
        XCTAssertEqual(PrintRecipe.page(lang: .ko, book: book, hour: 10).times, ["10:02", "10:01", "10:00", "10:03"])
        XCTAssertEqual(PrintRecipe.recap(book: book, frame: .paper).times, ["10:02"])
        XCTAssertTrue(book.removePage(try XCTUnwrap(book.pageRemoval(at: 10, page: 0))))
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), [photos[5], photos[4]])
        XCTAssertEqual(book.pageNotes(at: 10, page: 0).first?.body, "Coffee")
    }

    func testSwappedPhotosKeepTheirSlotsAsPhotosArriveLeaveOrChangeHour() throws {
        var book = try emptyBook()
        let a = DiaryPhoto(source: "a", minute: 620, person: 0)
        let b = DiaryPhoto(source: "b", minute: 620, person: 0)
        let c = DiaryPhoto(source: "c", minute: 610, person: 0)
        book.add([a, b])
        XCTAssertTrue(book.swapPhotos(a.id, b.id, at: 10, page: 0))
        book.add([c])
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), [b, a, c])
        book.retime(a.id, minute: 611)
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0).map(\.id), [b.id, a.id, c.id])
        book.retime(a.id, minute: 660)
        XCTAssertNil(book.scenes[10])
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), [c, b])
        XCTAssertEqual(book.spread(for: a.id)?.hour, 11)
        XCTAssertTrue(book.swapPhotos(c.id, b.id, at: 10, page: 0))
        book.remove(b.id)
        XCTAssertNil(book.scenes[10])
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), [c])
        book.remove(c.id)
        XCTAssertEqual(book.hours, [11])
    }

    @MainActor
    func testSavedExamplesStayOffShelfAfterRestoringAnOlderArchive() throws {
        let disk = temporaryDisk()
        var examples = DiaryBook.samples
        examples[0].edit(15) {
            $0.notes[0].body = "파도 피하다 유이만 다 젖음…"
            $0.notes[0].japanese = "波から逃げたのに、ゆいだけびしょぬれ…"
        }
        let personal = try emptyBook()
        try disk.save(DiaryArchive(books: examples + [personal]))
        let store = DiaryStore(disk: disk, service: nil)
        XCTAssertEqual(store.visibleArchive.books.map(\.id), [personal.id])
        XCTAssertEqual(store.visibleArchive.activeID, personal.id)
        XCTAssertTrue(store.visibleArchive.joinedFriends.isEmpty)
        let next = DiaryBook(title: "Our trip", date: .now, people: [0])
        XCTAssertTrue(store.commit { $0.insert(next) })
        store.reload()
        XCTAssertEqual(store.visibleArchive.books.map(\.id), [next.id, personal.id])
        XCTAssertEqual(store.visibleArchive.activeID, next.id)
        XCTAssertEqual(try disk.load()?.books.filter(\.isSample), examples)
    }

    @MainActor
    func testEditedExamplesAreKeptAsPrivateDiariesWithoutInventingFriends() throws {
        let disk = temporaryDisk()
        var edited = DiaryBook.samples
        let note = DiaryNote(person: 0, body: "내가 작성한 한마디")
        edited[0].edit(12) { $0.notes.append(note) }
        edited[1].edit(12) { $0.stickers[0].move(x: 0.1, y: 0.2) }
        try disk.save(DiaryArchive(books: edited))
        let store = DiaryStore(disk: disk, service: nil)
        XCTAssertEqual(store.visibleArchive.books.map(\.id), edited.map(\.id))
        XCTAssertTrue(store.visibleArchive.books.allSatisfy { !$0.isSample && $0.sharing == nil })
        XCTAssertTrue(store.visibleArchive.joinedFriends.isEmpty)
        XCTAssertEqual(store.visibleArchive.current?.scene(at: 12).notes.last, note)
        XCTAssertEqual(store.visibleArchive.books.last?.scene(at: 12).stickers, edited[1].scene(at: 12).stickers)
        XCTAssertEqual(store.visibleArchive.current?.photos, edited[0].photos)
        XCTAssertTrue(store.commit { _ in })
        let restored = DiaryStore(disk: disk, service: nil)
        XCTAssertEqual(restored.visibleArchive, store.visibleArchive)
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

    @MainActor
    func testPhotoDeletionPersistsAndKeepsTheFileUntilItsLastUse() throws {
        let disk = temporaryDisk()
        let original = try XCTUnwrap(Resources.url("soda", "jpg"))
        let data = try Data(contentsOf: original)
        let source = try PhotoFiles.write(PhotoFiles.prepare(data))
        defer { PhotoFiles.remove(source) }
        var book = try emptyBook()
        let first = DiaryPhoto(source: source, minute: 600, person: 1, isPick: true)
        let second = DiaryPhoto(source: source, minute: 600, person: 0)
        book.add([first, second])
        try disk.save(DiaryArchive(books: [book]))
        let store = DiaryStore(disk: disk, service: nil)

        XCTAssertTrue(book.canEditPhoto(first))
        XCTAssertTrue(store.update { $0.remove(first.id) })
        XCTAssertEqual(try disk.load()?.current?.photos, [second])
        XCTAssertNoThrow(try PhotoFiles.storedJPEG(source))
        XCTAssertTrue(store.update { $0.remove(second.id) })
        XCTAssertEqual(try disk.load()?.current?.photos, [])
        XCTAssertThrowsError(try PhotoFiles.storedJPEG(source))
        XCTAssertEqual(try Data(contentsOf: original), data)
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

    func testPagePlacesAndPhotoPlacesStaySeparateAcrossSaveReorderAndPageRemoval() throws {
        var book = try emptyBook()
        book.place = "Tokyo"
        let shots = (0..<9).map { DiaryPhoto(source: "soda", minute: 600 + $0, person: 0) }
        book.add(shots)
        XCTAssertTrue(book.setPagePlace("  Tokyo Station  ", at: 10, page: 0))
        XCTAssertTrue(book.setPagePlace("Cafe", at: 10, page: 1))
        XCTAssertTrue(book.setPagePlace("Park", at: 10, page: 2))
        XCTAssertFalse(book.setPagePlace("River", at: 10, page: 3))
        XCTAssertFalse(book.setPagePlace("A\nB", at: 10, page: 0))
        XCTAssertTrue(book.setPhotoPlace("  Ginza ", for: shots[0].id))
        XCTAssertFalse(book.setPhotoPlace(String(repeating: "a", count: 81), for: shots[0].id))
        XCTAssertTrue(book.swapPhotos(shots[0].id, shots[1].id, at: 10, page: 0))
        let disk = temporaryDisk()
        try disk.save(DiaryArchive(books: [book]))
        book = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0)[1].place, "Ginza")
        XCTAssertEqual(book.pagePlace(at: 10, page: 0), "Tokyo Station")
        XCTAssertEqual(book.pagePlace(at: 10, page: 1), "Cafe")
        XCTAssertEqual(LibraryIndex(books: [book], query: "ginza").books.count, 1)
        XCTAssertEqual(LibraryIndex(books: [book], query: "Park").books.count, 1)
        let removal = try XCTUnwrap(book.pageRemoval(at: 10, page: 1))
        XCTAssertTrue(book.removePage(removal))
        XCTAssertEqual(book.scene(at: 10).pagePlaces, [0: "Tokyo Station", 1: "Park"])
        book.retime(shots[0].id, minute: 740)
        XCTAssertEqual(book.pictures(at: 12).first?.place, "Ginza")
        XCTAssertEqual(book.scene(at: 10).pagePlaces, [0: "Tokyo Station"])
        book.add([DiaryPhoto(source: "soda", minute: 620, person: 0)])
        XCTAssertNil(book.pagePlace(at: 10, page: 1))
        XCTAssertTrue(book.setPhotoPlace("", for: shots[0].id))
        XCTAssertNil(book.pictures(at: 12).first?.place)
        XCTAssertEqual(book.place, "Tokyo")
    }

    func testBlankPageCanRememberAPlaceAndReturnToBlank() throws {
        var book = try emptyBook()
        let hour = book.hours[0]
        XCTAssertFalse(book.setPagePlace("Ghost", at: 24, page: 0))
        XCTAssertFalse(book.setPagePlace("Ghost", at: hour, page: -1))
        XCTAssertTrue(book.setPagePlace("Museum", at: hour, page: 0))
        XCTAssertNotNil(book.pageRemoval(at: hour, page: 0))
        XCTAssertTrue(book.setPagePlace(" ", at: hour, page: 0))
        XCTAssertTrue(book.scenes.isEmpty)
        XCTAssertNil(book.pageRemoval(at: hour, page: 0))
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

    func testDeletingMiddlePageKeepsOtherPagesAndTheirNotesTogether() throws {
        var book = try emptyBook()
        let photos = (0..<9).map { DiaryPhoto(source: "soda", minute: 600 + $0, person: $0 % 3) }
        let later = DiaryPhoto(source: "beach", minute: 720, person: 1)
        book.add(photos + [later])
        let first = DiaryNote(person: 0, body: "Start")
        let middle = DiaryNote(person: 1, body: "Middle", page: 1)
        // A note clamped onto the last sheet after a previous photo deletion.
        var last = DiaryNote(person: 2, body: "End", x: 0.2, y: 0.7, page: 8)
        let sticker = DiarySticker(kind: "heart", x: 0.5, y: 0.5)
        book.edit(10) { $0 = DiaryScene(title: "Cafe", notes: [first, middle, last], stickers: [sticker]) }
        book.edit(12) { $0.title = "Walk" }

        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 1))
        XCTAssertEqual(target.photoCount, 4)
        XCTAssertEqual(target.noteCount, 1)
        XCTAssertFalse(target.clearsScene)
        XCTAssertTrue(book.removePage(target))
        XCTAssertEqual(book.pageCount(at: 10), 2)
        XCTAssertEqual(book.pagePhotos(at: 10, page: 0), Array(photos.prefix(4)))
        XCTAssertEqual(book.pagePhotos(at: 10, page: 1), [photos[8]])
        last.page = 1
        XCTAssertEqual(book.scene(at: 10), DiaryScene(title: "Cafe", notes: [first, last], stickers: [sticker]))
        XCTAssertEqual(book.pictures(at: 12), [later])
        XCTAssertEqual(book.scene(at: 12).title, "Walk")
        XCTAssertNil(book.pendingPhotoRemovals)
        XCTAssertFalse(book.removePage(target), "A second tap must not delete the page that slid into place")
    }

    func testDeletingLastPageClearsTheHourButKeepsTheDiaryAndItsBlankPlaceholder() throws {
        var book = try emptyBook()
        let original = book
        XCTAssertNil(book.pageRemoval(at: 9, page: 0))
        book.edit(10) {
            $0.title = "Cafe"
            $0.notes = [DiaryNote(person: 1, body: "Still here", page: 4)]
            $0.stickers = [DiarySticker(kind: "sun", x: 0.4, y: 0.5)]
        }
        XCTAssertNil(book.pageRemoval(at: 10, page: -1))
        XCTAssertNil(book.pageRemoval(at: 10, page: 1))
        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        XCTAssertEqual(target.photoCount, 0)
        XCTAssertEqual(target.noteCount, 1)
        XCTAssertTrue(target.clearsScene)
        XCTAssertTrue(book.removePage(target))
        XCTAssertEqual(book, original)
        XCTAssertNil(book.pageRemoval(at: 9, page: 0))
    }

    func testChangedPageCannotBeDeletedUsingAnEarlierConfirmation() throws {
        var book = try emptyBook()
        book.add([DiaryPhoto(source: "soda", minute: 605, person: 0)])
        let target = try XCTUnwrap(book.pageRemoval(at: 10, page: 0))
        book.add([DiaryPhoto(source: "beach", minute: 601, person: 0)])
        let updated = book
        XCTAssertFalse(book.removePage(target))
        XCTAssertEqual(book, updated)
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
        let en = outing.localized(.en)
        XCTAssertEqual(en.title, "Late summer in Kamakura")
        XCTAssertEqual(en.scene(at: 10).title, "A seat by the sea")
        XCTAssertEqual(en.scene(at: 10).notes.map(\.body), ["We all wanted the window seat lol", "오늘 좋았어"])
        XCTAssertEqual(en.picks, outing.picks)
        for book in samples.map({ $0.localized(.en) }) {
            let captions = [book.title] + book.scenes.values.flatMap { [$0.title] + $0.notes.map(\.body) }
            XCTAssertTrue(captions.allSatisfy { $0.range(of: "[a-zA-Z]", options: .regularExpression) != nil })
        }
        XCTAssertEqual(outing.localized(.ko).title, "여름의 끝, 가마쿠라")
        XCTAssertEqual(samples.last?.localized(.ja).title, "お昼休みの小さな旅")
        XCTAssertEqual(samples.last?.hours, [12])
        let custom = try emptyBook()
        XCTAssertEqual(custom.localized(.ja), custom)
        XCTAssertEqual(custom.localized(.en), custom)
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
