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
}
