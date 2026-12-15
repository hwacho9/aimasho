import ImageIO
import XCTest
@testable import Aimasho

final class PrintTests: XCTestCase {
    @MainActor
    func testExportBundledPhotosAsPageAndBothRecapFrames() async throws {
        let book = try XCTUnwrap(DiaryBook.samples.first)
        let page = PrintRecipe.page(lang: .ko, book: book, hour: 10, photos: book.pictures(at: 10))
        let paper = PrintRecipe.recap(book: book, frame: .paper)
        let film = PrintRecipe.recap(book: book, frame: .film)
        for (recipe, height) in [(page, 1350), (paper, 1620), (film, 1620)] {
            let printout = try XCTUnwrap(recipe.render())
            let source = try XCTUnwrap(CGImageSourceCreateWithData(printout.data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
            XCTAssertEqual(image.width, 1080)
            XCTAssertEqual(image.height, height)
        }
    }

    @MainActor
    func testSoloContributorCanPrintAPageButCannotPrintAGroupRecap() async throws {
        var book = DiaryBook(title: "Trip", date: Date(), people: [0, 1])
        book.add([DiaryPhoto(source: "beach", minute: 859, person: 0)])
        XCTAssertNil(PrintRecipe.recap(book: book, frame: .paper).render())
        XCTAssertNotNil(PrintRecipe.page(lang: .ja, book: book, hour: 14, photos: book.photos).render())
        book.add([DiaryPhoto(source: "missing-file", minute: 865, person: 1)])
        XCTAssertNil(PrintRecipe.recap(book: book, frame: .film).render())
    }

    @MainActor
    func testNewPhotosOpenOnCorrectPairAndSurviveReopening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = DiaryDisk(url: folder.appendingPathComponent("books.json"))
        let store = DiaryStore(disk: disk)
        let destination = try XCTUnwrap(store.receive([
            PhotoDraft(source: "beach", minute: 655, person: 0),
            PhotoDraft(source: "pudding", minute: 619, person: 1)
        ]))
        XCTAssertEqual(destination.0, 10)
        XCTAssertEqual(destination.1, 1)
        let reopened = DiaryStore(disk: disk)
        let book = try XCTUnwrap(reopened.archive.current)
        XCTAssertEqual(book.pictures(at: 10).map(\.minute), [618, 619, 622, 655])
        XCTAssertEqual(book.picks.count, 3)
        XCTAssertEqual(reopened.archive, store.archive)
    }
}
