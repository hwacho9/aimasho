import ImageIO
import XCTest
@testable import Aimasho

final class PrintTests: XCTestCase {
    @MainActor
    private func assertPNG(_ recipe: PrintRecipe, height: Int) async throws {
        let rendered = await recipe.render()
        let printout = try XCTUnwrap(rendered)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(printout.data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        XCTAssertEqual(image.width, 1080)
        XCTAssertEqual(image.height, height)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil(properties[kCGImagePropertyIPTCDictionary])
        // ImageIO can report raster dimensions and color space under EXIF for a new PNG.
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertNil(exif?[kCGImagePropertyExifMakerNote])
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
    }

    @MainActor
    func testExportBundledPhotosAsPageAndAllStoryFrames() async throws {
        var book = try XCTUnwrap(DiaryBook.samples.first)
        for style in PaperStyle.allCases {
            book.paperID = style.rawValue
            let page = PrintRecipe.page(lang: .ko, book: book, hour: 10, photos: book.pictures(at: 10),
                                        includeTitle: true, includeNote: true)
            try await assertPNG(page, height: 1350)
        }
        for frame in PrintRecipe.Frame.allCases {
            let story = PrintRecipe.recap(book: book, frame: frame, includeTitle: true, includeNote: true)
            try await assertPNG(story, height: 1920)
        }
    }

    @MainActor
    func testSoloDayWithOneToFourPhotos() async throws {
        var book = DiaryBook(title: "Trip", date: Date(), people: [0])
        let empty = await PrintRecipe.recap(book: book, frame: .paper).render()
        XCTAssertNil(empty)
        for (minute, source) in [(859, "beach"), (1142, "pudding"), (45, "soda"), (810, "window")] {
            book.photos.append(DiaryPhoto(source: source, minute: minute, person: 0, isPick: true))
            let story = PrintRecipe.recap(book: book, frame: .paper)
            XCTAssertEqual(story.times, book.photos.map(\.time).sorted())
            try await assertPNG(story, height: 1920)
        }
        let page = PrintRecipe.page(lang: .ja, book: book, hour: 14, photos: book.pictures(at: 14))
        try await assertPNG(page, height: 1350)
    }

    @MainActor
    func testMissingImageNeverSilentlyExportsPartialDay() async throws {
        let book = DiaryBook(title: "Trip", date: Date(), people: [0, 1], photos: [
            DiaryPhoto(source: "beach", minute: 859, person: 0),
            DiaryPhoto(source: "missing-file", minute: 865, person: 1)
        ])
        let missing = await PrintRecipe.recap(book: book, frame: .film).render()
        XCTAssertNil(missing)
        var selection = StorySelection(book: book)
        selection.toggle(book.photos[1].id)
        try await assertPNG(.recap(book: book, frame: .film, selection: selection), height: 1920)
    }

    func testThreeMomentsAvoidsMorningBurstWithoutChangingStars() throws {
        var book = DiaryBook(title: "Walk", date: Date(), people: [0])
        book.add([540, 541, 542, 543, 785, 1020].map {
            DiaryPhoto(source: "soda", minute: $0, person: 0, isPick: $0 == 541)
        })
        var selection = StorySelection(book: book)
        selection.chooseThreeMoments(in: book)
        XCTAssertEqual(selection.pictures(in: book).map(\.minute), [540, 785, 1020])
        XCTAssertEqual(book.picks.map(\.minute), [541])
        let small = try XCTUnwrap(DiaryBook.samples.last)
        var two = StorySelection(book: small)
        let before = two
        two.chooseThreeMoments(in: small)
        XCTAssertEqual(two, before)
    }

    func testTemporarySelectionIncludesRepeatedPeopleAndPreservesTiedTimes() {
        let book = DiaryBook(title: "Day", date: Date(), people: [0, 1], photos: [
            DiaryPhoto(source: "beach", minute: 859, person: 0, isPick: true),
            DiaryPhoto(source: "soda", minute: 120, person: 1, isPick: true),
            DiaryPhoto(source: "window", minute: 859, person: 0, isPick: true),
            DiaryPhoto(source: "shell", minute: 762, person: 0),
            DiaryPhoto(source: "crossing", minute: 900, person: 1)
        ])
        var selection = StorySelection(book: book)
        XCTAssertEqual(selection.pictures(in: book).map(\.source), ["soda", "beach", "window"])
        selection.toggle(book.photos[3].id)
        selection.toggle(book.photos[4].id)
        XCTAssertEqual(selection.ids.count, 4)
        XCTAssertFalse(selection.ids.contains(book.photos[4].id))
        selection.toggle(book.photos[1].id)
        selection.toggle(book.photos[4].id)
        let story = PrintRecipe.recap(book: book, frame: .grid, selection: selection)
        XCTAssertEqual(story.times, ["12:42", "14:19", "14:19", "15:00"])
        XCTAssertEqual(StorySelection(book: book).ids.count, 3)
        for photo in book.photos where selection.ids.contains(photo.id) {
            selection.toggle(photo.id)
        }
        XCTAssertTrue(selection.pictures(in: book).isEmpty)
    }

    func testLongDaySamplesFourIncludingFirstAndLastWithOrWithoutStars() {
        var book = DiaryBook.samples[0]
        for starred in [true, false] {
            for i in book.photos.indices { book.photos[i].isPick = starred }
            let chosen = StorySelection(book: book).pictures(in: book)
            XCTAssertEqual(chosen.count, 4)
            XCTAssertEqual(chosen.first, book.photos.first)
            XCTAssertEqual(chosen.last, book.photos.last)
        }
    }

    func testBothPrintsOmitPeopleAndRequireOptInForPersonalText() {
        var book = DiaryBook(title: "Private Day", date: Date(), people: [0], photos: [
            DiaryPhoto(source: "soda", minute: 120, person: 0)
        ])
        book.scenes[2] = DiaryScene(title: "Private Scene", notes: [DiaryNote(person: 0, body: "My note")])
        var other = DiaryBook(title: "Different Day", date: book.date, people: [1], photos: [
            DiaryPhoto(source: "soda", minute: 120, person: 1)
        ])
        other.scenes[2] = DiaryScene(title: "Different Scene", notes: [DiaryNote(person: 1, body: "A note")])
        func recipes(_ diary: DiaryBook, title: Bool = false, note: Bool = false) -> [PrintRecipe] {
            [.recap(book: diary, frame: .film, includeTitle: title, includeNote: note),
             .page(lang: .ko, book: diary, hour: 2, photos: diary.photos, includeTitle: title, includeNote: note)]
        }
        XCTAssertEqual(recipes(book), recipes(other))
        for i in 0..<2 {
            XCTAssertNotEqual(recipes(book, title: true)[i], recipes(other, title: true)[i])
            XCTAssertNotEqual(recipes(book, note: true)[i], recipes(other, note: true)[i])
        }
        other.title = book.title
        other.scenes[2]?.title = book.scenes[2]?.title ?? ""
        other.scenes[2]?.notes[0].body = "My note"
        XCTAssertEqual(recipes(book, title: true, note: true), recipes(other, title: true, note: true))
    }

    @MainActor
    func testNewPhotosOpenOnCorrectPairAndSurviveReopening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = DiaryDisk(url: folder.appendingPathComponent("books.json"))
        let store = DiaryStore(disk: disk)
        XCTAssertTrue(store.commit { $0.insert(DiaryBook.samples[0]) })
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
        XCTAssertEqual(book.picks, store.archive.current?.picks)
        XCTAssertEqual(reopened.archive, store.archive)
    }
}
