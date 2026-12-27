import XCTest
@testable import Aimasho

final class LibraryTests: XCTestCase {
    func testPendingAlbumIsVisibleOnlyToOwnerWithoutGrantingMembership() throws {
        var state = SharedSnapshot(id: UUID(), title: "Weekend", date: 0, dayZone: "Asia/Tokyo",
                                   owner: "me", revision: 1, members: [.init(uid: "me", name: "Me")],
                                   photos: [], scenes: [])
        var book = try DiaryBook.reconciled(state, userID: "me", people: ["me": 0], sources: [:], local: nil)
        book.sharing?.pendingInvites = [
            "first": .init(person: 4, expiresAt: .distantFuture),
            "second": .init(person: 5, expiresAt: .distantFuture),
            "expired": .init(person: 6, expiresAt: .distantPast)
        ]
        let saved = try JSONDecoder().decode(DiaryBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(saved.people, [0])
        XCTAssertEqual(saved.sharing?.pendingPeople, [4, 5])
        XCTAssertEqual(DiaryArchive(books: [saved]).joinedFriends, [:])
        XCTAssertNil(saved.nextSharedEdit)
        XCTAssertTrue(CompanionGroup([4, 5]).matches(saved))
        XCTAssertEqual(LibraryIndex(books: [saved], friend: 4).books, [saved])
        XCTAssertFalse(CompanionGroup([6]).matches(saved))
        XCTAssertEqual(Set(CompanionShelf.shelves(books: [saved], pinned: []).map(\.id)), ["4", "5", "4-5"])
        state.members.append(.init(uid: "first", name: "First"))
        state.revision += 1
        let joined = try DiaryBook.reconciled(state, userID: "me", people: ["me": 0, "first": 4],
                                              sources: [:], local: saved)
        XCTAssertEqual(joined.people, [0, 4])
        XCTAssertEqual(joined.sharing?.pendingPeople, [5])
        XCTAssertTrue(CompanionGroup([4, 5]).matches(joined))
        var other = joined
        other.sharing?.userID = "first"
        XCTAssertFalse(CompanionGroup([5]).matches(other))
    }

    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return result
    }

    private func date(_ day: Int, month: Int = 2, hour: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: hour)))
    }

    func testPlaceAllowsOptionalSingleLineNames() {
        XCTAssertNil(DiaryPlace.normalized(nil))
        XCTAssertNil(DiaryPlace.normalized(" \n  "))
        XCTAssertEqual(DiaryPlace.normalized("　海辺の公園 \n"), "海辺の公園")
        XCTAssertTrue(DiaryPlace.isValid(String(repeating: "서울", count: 40)))
        XCTAssertFalse(DiaryPlace.isValid(String(repeating: "a", count: 81)))
        XCTAssertFalse(DiaryPlace.isValid("Busan\nSeoul"))
        XCTAssertFalse(DiaryPlace.isValid("a" + String(repeating: "\u{301}", count: 256)))
    }

    @MainActor
    func testPrivatePlaceRoundTripAndRemovalKeepDiaryContents() throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let book = DiaryBook(title: "Walk", date: try date(4, hour: 12), people: [0],
                             photos: [DiaryPhoto(source: "window", minute: 618, person: 0)],
                             scenes: [10: DiaryScene(title: "Morning")], dayZone: "Asia/Tokyo")
        let legacy = try JSONEncoder().encode(book)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"place\""))
        XCTAssertNil(try JSONDecoder().decode(DiaryBook.self, from: legacy).place)
        try disk.save(DiaryArchive(books: [book]))
        let store = DiaryStore(disk: disk, service: nil)
        let day = book.calendarDate()
        XCTAssertTrue(store.editPrivateAlbum(book.id, title: book.title, date: day, people: [0], place: "  Kamakura  "))
        XCTAssertTrue(store.editPrivateAlbum(book.id, title: book.title, date: day, people: [0]))
        XCTAssertFalse(store.editPrivateAlbum(book.id, title: "Wrong", date: day, people: [0], place: "A\nB"))
        var expected = book
        expected.place = "Kamakura"
        XCTAssertEqual(try disk.load()?.current, expected)
        XCTAssertTrue(store.editPrivateAlbum(book.id, title: book.title, date: day, people: [0], place: ""))
        XCTAssertEqual(try disk.load()?.current, book)
    }

    @MainActor
    func testAlbumSettingsMoveTheSelectedDayAndKeepTheOtherAlbumAndPhotoTimes() throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let shot = DiaryPhoto(source: "crossing", minute: 618, person: 0)
        let book = DiaryBook(title: "Trip", date: try date(12, hour: 23), people: [0, 7], photos: [shot],
                             scenes: [10: DiaryScene(title: "Lunch")], dayZone: "Asia/Tokyo")
        let other = DiaryBook(title: "Trip", date: book.date, people: [0])
        try disk.save(DiaryArchive(books: [other, book]))
        let store = DiaryStore(disk: disk, service: nil)
        let selected = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2024, month: 2, day: 29)))
        XCTAssertFalse(store.editPrivateAlbum(book.id, title: "   ", date: selected, people: book.people))
        XCTAssertTrue(store.editPrivateAlbum(book.id, title: "  Seaside  ", date: selected, people: book.people))
        let saved = try XCTUnwrap(try disk.load())
        var expected = book
        expected.title = "Seaside"
        expected.date = try date(29, hour: 23)
        XCTAssertEqual(saved.current, other)
        XCTAssertEqual(saved.books, [other, expected])
        let index = LibraryIndex(books: saved.books, month: selected, day: selected)
        XCTAssertEqual(index.books, [expected])
        XCTAssertTrue(store.deletePrivateAlbum(book.id))
        XCTAssertFalse(store.deletePrivateAlbum(book.id))
        XCTAssertEqual(try disk.load()?.books, [other])
    }

    func testLeapMonthAndSelectedDayKeepOtherDatesVisible() throws {
        let morning = DiaryBook(title: "Coffee", date: try date(29, hour: 1), people: [0])
        let evening = DiaryBook(title: "Cinema", date: try date(29, hour: 23), people: [0, 2])
        let first = DiaryBook(title: "Park", date: try date(1), people: [0])
        let next = DiaryBook(title: "March", date: try date(1, month: 3), people: [0])
        let sample = DiaryBook(title: "Example", date: try date(29), people: [0], isSample: true)
        let index = LibraryIndex(books: [first, next, morning, sample, evening], month: try date(21),
                                 day: try date(29, hour: 12), calendar: calendar)
        XCTAssertEqual(index.leadingBlanks, 4)
        XCTAssertEqual(index.dates.first, try date(1))
        XCTAssertEqual(index.dates.last, try date(29))
        XCTAssertEqual(index.dates.count, 29)
        XCTAssertEqual(index.books, [evening, morning])
        XCTAssertTrue(index.samples.isEmpty)
        XCTAssertEqual(index.byDay, [try date(1): [first], try date(29): [evening, morning]])
    }

    func testShelfSeparatesExamplesAndSearchesTitleSceneNoteAndCompanions() throws {
        let sample = DiaryBook(title: "예시", date: try date(5), people: [0, 2], isSample: true)
        let solo = DiaryBook(title: "카페", date: try date(6), people: [0])
        let day = DiaryBook(title: "Brunch", date: try date(18), people: [0, 1],
                            scenes: [11: DiaryScene(title: "카페에서", notes: [DiaryNote(person: 1, body: "春の香り")])])
        let books = [sample, solo, day]
        let all = LibraryIndex(books: books)
        XCTAssertEqual(all.books, [day, solo])
        XCTAssertEqual(all.samples, [sample])
        XCTAssertEqual(LibraryIndex(books: books, query: "  bRuNch\n").books, [day])
        XCTAssertEqual(LibraryIndex(books: books, query: "카페").books, [day, solo])
        XCTAssertEqual(LibraryIndex(books: books, query: "春の").books, [day])
        XCTAssertEqual(LibraryIndex(books: books, query: "카페", friend: 1).books, [day])
        XCTAssertEqual(LibraryIndex(books: books, query: "春の", friend: 2).books, [])
    }

    func testPlaceSearchCombinesWithPeopleAndCalendarFilters() throws {
        let coast = DiaryBook(title: "Day off", date: try date(7), people: [0, 1], place: "鎌倉 Kamakura Café")
        let rail = DiaryBook(title: "Day off", date: try date(12), people: [0, 2], place: "Kamakura Station")
        let park = DiaryBook(title: "Day off", date: try date(3, month: 3), people: [0, 1], place: "한강공원")
        let legacy = DiaryBook(title: "Day off", date: try date(5), people: [0])
        let books = [legacy, coast, rail, park]
        XCTAssertEqual(LibraryIndex(books: books, query: "  kamaKURA\n").books, [rail, coast])
        XCTAssertEqual(LibraryIndex(books: books, query: "한강").books, [park])
        XCTAssertEqual(LibraryIndex(books: books, query: "鎌倉").books, [coast])
        XCTAssertEqual(LibraryIndex(books: books, query: "cafe").books, [coast])
        XCTAssertEqual(LibraryIndex(books: books, query: "Kama", group: CompanionGroup([2])).books, [rail])
        let index = LibraryIndex(books: books, month: try date(1), day: try date(7),
                                 query: "Kama", calendar: calendar)
        XCTAssertEqual(index.books, [coast])
        XCTAssertEqual(index.byDay, [try date(7): [coast], try date(12): [rail]])
        XCTAssertNil(legacy.displayPlace)
    }

    func testCoverPrefersAPickAndHandlesBlankPages() throws {
        var book = DiaryBook(title: "Trip", date: try date(3), people: [0])
        XCTAssertNil(book.libraryCover)
        book.photos = [DiaryPhoto(source: "beach", minute: 600, person: 0),
                       DiaryPhoto(source: "crossing", minute: 720, person: 0)]
        XCTAssertEqual(book.libraryCover, "beach")
        book.photos[1].isPick = true
        XCTAssertEqual(book.libraryCover, "crossing")
        XCTAssertNotNil(PhotoFiles.preview("crossing"))
        XCTAssertNil(PhotoFiles.preview("nonexistent-file"))
    }

    func testHomeShowsTheCaptureDestinationAndKeepsExamplesOutOfPersonalSections() throws {
        let now = try date(12, hour: 18)
        let shot = DiaryPhoto(source: "beach", minute: 600, person: 0)
        let early = DiaryBook(title: "Walk", date: try date(12, hour: 10), people: [0], photos: [shot])
        let late = DiaryBook(title: "Lunch", date: try date(12, hour: 13), people: [0])
        let future = DiaryBook(title: "Trip", date: try date(13), people: [0], photos: [shot])
        let blank = DiaryBook(title: "Notes", date: try date(10), people: [0])
        let sample = DiaryBook(title: "Sample", date: try date(11), people: [0], photos: [shot], isSample: true)
        var archive = DiaryArchive(books: [sample, late, future, blank, early])
        archive.activeID = early.id
        let home = DiaryHomeIndex(archive: archive, now: now, calendar: calendar)
        XCTAssertEqual(home.today, early)
        XCTAssertEqual(home.recent, [future, late, early, blank])
        XCTAssertEqual(home.examples, [sample])
        XCTAssertNil(home.memory)

        let empty = DiaryHomeIndex(archive: DiaryArchive(books: []), now: now, calendar: calendar)
        XCTAssertNil(empty.today)
        XCTAssertNil(empty.memory)
        XCTAssertTrue(empty.recent.isEmpty)
        XCTAssertTrue(empty.examples.isEmpty)
    }

    func testHomePrioritizesALeapDayAnniversaryInTheOriginalTimeZone() throws {
        let now = try date(29, hour: 12)
        var origin = calendar
        origin.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let local = try XCTUnwrap(origin.date(from: DateComponents(year: 2020, month: 2, day: 29, hour: 23)))
        let photo = DiaryPhoto(source: "beach", minute: 1380, person: 0)
        let trip = DiaryBook(title: "Trip", date: local, people: [0], photos: [photo], dayZone: origin.timeZone.identifier)
        let older = DiaryBook(title: "Park", date: local.addingTimeInterval(-86400 * 3), people: [0], photos: [photo])
        let blanks = try (1...5).map { DiaryBook(title: "Note", date: try date($0), people: [0]) }
        let archive = DiaryArchive(books: [older, trip] + blanks)
        let home = DiaryHomeIndex(archive: archive, now: now, calendar: calendar)
        XCTAssertEqual(home.recent.last, trip)
        XCTAssertEqual(home.memory, trip)
    }

    func testHomeRotatesOlderPhotosOnlyAtLocalMidnight() throws {
        let books = try (1...8).map { day in
            DiaryBook(title: "Walk \(day)", date: try date(day), people: [0],
                      photos: [DiaryPhoto(source: "beach", minute: 640, person: 0)])
        }
        let archive = DiaryArchive(books: books)
        let morning = DiaryHomeIndex(archive: archive, now: try date(28), calendar: calendar)
        let night = DiaryHomeIndex(archive: archive, now: try date(28, hour: 23), calendar: calendar)
        let tomorrow = DiaryHomeIndex(archive: archive, now: try date(29), calendar: calendar)
        XCTAssertEqual(morning.recent, Array(books.reversed().prefix(6)))
        XCTAssertEqual(morning.memory, night.memory)
        XCTAssertEqual(Set([morning.memory?.id, tomorrow.memory?.id].compactMap { $0 }), Set(books.prefix(2).map(\.id)))
    }

    func testCompanionsMatchIndividualFriendsAndOnlyExactGroups() throws {
        let pair = CompanionGroup([2, 0, 1, 2, -1])
        let outing = DiaryBook(title: "Park", date: try date(10), people: [0, 2, 1])
        let larger = DiaryBook(title: "Beach", date: try date(11), people: [0, 1, 2, 4])
        let example = DiaryBook(title: "Cafe", date: try date(12), people: [0, 1, 2], isSample: true)
        XCTAssertEqual(pair.people, [1, 2])
        XCTAssertEqual(pair.id, "1-2")
        XCTAssertEqual(pair, CompanionGroup([1, 2]))
        XCTAssertTrue(pair.matches(outing))
        XCTAssertFalse(pair.matches(larger))
        XCTAssertFalse(pair.matches(example))
        XCTAssertTrue(CompanionGroup([1]).matches(larger))
        XCTAssertFalse(CompanionGroup([1]).matches(example))
        XCTAssertFalse(CompanionGroup([0]).matches(outing))
    }

    func testCompanionShelvesSortByPinCountDateAndIDWithoutDuplicateRoles() throws {
        let pair = DiaryBook(title: "Tea", date: try date(4), people: [0, 1, 1, 2])
        let again = DiaryBook(title: "Coffee", date: try date(6), people: [2, 1, 0])
        let solo = DiaryBook(title: "Walk", date: try date(2), people: [0, 1])
        let other = DiaryBook(title: "Evening", date: try date(8), people: [0, 3])
        let unused = DiaryBook(title: "Alone", date: try date(13), people: [0])
        let example = DiaryBook(title: "Sample", date: try date(15), people: [0, 5], isSample: true)
        let books = [unused, example, solo, pair, again, other]
        let shelves = CompanionShelf.shelves(books: books, pinned: ["3", "5"])
        XCTAssertEqual(shelves.map(\.id), ["3", "1", "1-2", "2"])
        XCTAssertEqual(shelves.first { $0.id == "1" }?.books, [again, pair, solo])
        XCTAssertEqual(shelves.first { $0.id == "1-2" }?.books, [again, pair])
        XCTAssertEqual(CompanionShelf.shelves(books: [solo, other], pinned: []).map(\.id), ["3", "1"])
        XCTAssertTrue(CompanionShelf.shelves(books: [unused, example], pinned: ["5"]).isEmpty)
    }

    func testCompanionFilterAlsoScopesSearchAndCalendar() throws {
        let walk = DiaryBook(title: "Walk", date: try date(2), people: [0, 1, 2])
        let sunset = DiaryBook(title: "Sunset", date: try date(5), people: [0, 2, 1])
        let other = DiaryBook(title: "Walk", date: try date(7), people: [0, 1, 2, 3])
        let example = DiaryBook(title: "Walk", date: try date(8), people: [0, 1, 2], isSample: true)
        let books = [example, other, sunset, walk]
        let pair = CompanionGroup([2, 1])
        let index = LibraryIndex(books: books, month: try date(1), day: try date(2), group: pair, calendar: calendar)
        XCTAssertEqual(index.books, [walk])
        XCTAssertEqual(index.byDay, [try date(2): [walk], try date(5): [sunset]])
        let search = LibraryIndex(books: books, query: "walk", group: pair)
        XCTAssertEqual(search.books, [walk])
        XCTAssertTrue(search.samples.isEmpty)
    }

    func testPinnedFriendsRemainAvailableBeforeTheNextOuting() {
        let pins: Set<String> = ["3", "2-3", "4", "2-bad"]
        let shelves = CompanionShelf.shelves(books: [], pinned: pins, knownPeople: [1, 2, 3])
        XCTAssertEqual(shelves.map(\.id), ["2-3", "3"])
        XCTAssertTrue(shelves.allSatisfy { $0.books.isEmpty })
    }

    func testSamplesAndOldLocalTagsDoNotGrantFriendship() {
        let old = DiaryBook(title: "Legacy", date: .now, people: [0, 1, 4])
        let archive = DiaryArchive(books: DiaryBook.samples + [old])
        XCTAssertTrue(archive.joinedFriends.isEmpty)
        XCTAssertEqual(old.participantName(1, lang: .ja), Language.ja.name(1))
    }

    func testChangingCompanionsProtectsPhotoAndNoteCredits() throws {
        let shot = DiaryPhoto(source: "train", minute: 655, person: 1)
        let note = DiaryNote(person: 2, body: "Walk")
        var book = DiaryBook(title: "Picnic", date: try date(9), people: [0, 1, 2, 3],
                             photos: [shot], scenes: [11: DiaryScene(notes: [note])])
        XCTAssertEqual(book.creditedPeople, [1, 2])
        XCTAssertFalse(book.changeCompanions([1, 3]))
        XCTAssertFalse(book.changeCompanions([2, 3]))
        XCTAssertEqual(book.people, [0, 1, 2, 3])
        XCTAssertTrue(book.changeCompanions([2, 4, 1, 1, -1]))
        XCTAssertEqual(book.people, [0, 1, 2, 4])
        XCTAssertEqual(book.photos, [shot])
        XCTAssertEqual(book.scene(at: 11).notes, [note])
        book.isSample = true
        XCTAssertFalse(book.changeCompanions([1, 2]))
        XCTAssertEqual(book.people, [0, 1, 2, 4])
    }
}
