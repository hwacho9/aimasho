import XCTest
@testable import Aimasho

final class LibraryTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return result
    }

    private func date(_ day: Int, month: Int = 2, hour: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: hour)))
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

    func testCompanionInputRejectsAmbiguousNamesWithoutWriting() {
        XCTAssertNil(CompanionDirectory.add("  ", lang: .ko))
        XCTAssertNil(CompanionDirectory.add("abcdefghijklA", lang: .ja))
        XCTAssertNil(CompanionDirectory.add("나", lang: .ja))
        XCTAssertNil(CompanionDirectory.add("自分", lang: .ko))
        XCTAssertEqual(CompanionDirectory.matching(Language.ja.name(1), lang: .ko), 1)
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
