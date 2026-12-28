import ImageIO
import XCTest
@testable import Aimasho

final class PrintTests: XCTestCase {
    @MainActor
    private func assertPNG(_ recipe: PrintRecipe, height: Int) async throws {
        let rendered = await recipe.render()
        let printout = try XCTUnwrap(rendered)
        XCTAssertTrue(printout.filename.hasPrefix("DiaryRoll-"))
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
            let page = PrintRecipe.page(lang: .ko, book: book, hour: 10, includeTitle: true, includeNote: true)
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
        let page = PrintRecipe.page(lang: .ja, book: book, hour: 14)
        try await assertPNG(page, height: 1350)
    }

    @MainActor
    func testMidnightPhotosKeepTheirDaysAndUseOnlyTheLastDaysCaption() async throws {
        let stamp = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-27T15:57:00Z"))
        var book = DiaryBook(title: "Night", date: stamp, people: [0], dayZone: "Asia/Tokyo")
        let first = DiaryPhoto(source: "beach", minute: 57, person: 0)
        let second = DiaryPhoto(source: "window", minute: 58, person: 0)
        let next = DiaryPhoto(source: "soda", minute: 32, person: 0, dayOffset: 1)
        book.add([next, first, second])
        book.edit(first.hourKey) { $0.notes = [DiaryNote(person: 0, body: "Yesterday")] }
        book.edit(next.hourKey) { $0.notes = [DiaryNote(person: 0, body: "Today")] }

        let page = PrintRecipe.page(lang: .ko, book: book, hour: next.hourKey)
        XCTAssertEqual(page.times, ["00:32"])
        let output = await page.render()
        XCTAssertEqual(output?.filename, "DiaryRoll-2026-12-29-0032")

        var selection = StorySelection(book: book)
        XCTAssertEqual(selection.pictures(in: book).map(\.id), [first.id, second.id, next.id])
        let recap = PrintRecipe.recap(book: book, frame: .paper, includeNote: true)
        XCTAssertEqual(recap.times, ["12.28 00:57", "12.28 00:58", "12.29 00:32"])
        let mixedOutput = await recap.render()
        XCTAssertEqual(mixedOutput?.filename, "DiaryRoll-2026-12-28_2026-12-29-recap")
        book.edit(first.hourKey) { $0.notes[0].body = "Old note" }
        XCTAssertEqual(recap, PrintRecipe.recap(book: book, frame: .paper, includeNote: true))
        book.edit(next.hourKey) { $0.notes[0].body = "New note" }
        XCTAssertNotEqual(recap, PrintRecipe.recap(book: book, frame: .paper, includeNote: true))

        selection.toggle(first.id)
        selection.toggle(second.id)
        let single = PrintRecipe.recap(book: book, frame: .paper, selection: selection)
        XCTAssertEqual(single.times, ["00:32"])
        let singleOutput = await single.render()
        XCTAssertEqual(singleOutput?.filename, "DiaryRoll-2026-12-29-recap")
    }

    func testYearBoundaryLabelsUseTheCameraDayOnTheStripAndInTheRecap() throws {
        let stamp = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T07:59:00Z"))
        var book = DiaryBook(title: "LA", date: stamp, people: [0], dayZone: "America/Los_Angeles")
        book.add([DiaryPhoto(source: "soda", minute: 1439, person: 0),
                  DiaryPhoto(source: "beach", minute: 0, person: 0, dayOffset: 1)])
        XCTAssertEqual(book.pageDayStamp(at: 23, lang: .ko), "2026.12.31")
        XCTAssertEqual(book.pageDayStamp(at: 24, lang: .ja, compact: true), "01.01")
        XCTAssertEqual(PrintRecipe.recap(book: book, frame: .film).times, ["2026.12.31 23:59", "2027.01.01 00:00"])
    }

    func testChooseThreeMomentsSpansMidnightAndIncludesTheClosestMiddlePhoto() {
        var book = DiaryBook(title: "Walk", date: Date(), people: [0])
        let shots = [
            DiaryPhoto(source: "beach", minute: 1430, person: 0, dayOffset: -1),
            DiaryPhoto(source: "window", minute: 1431, person: 0, dayOffset: -1),
            DiaryPhoto(source: "soda", minute: 0, person: 0),
            DiaryPhoto(source: "pudding", minute: 10, person: 0)
        ]
        book.add(shots)
        var selection = StorySelection(book: book)
        selection.chooseThreeMoments(in: book)
        XCTAssertEqual(selection.pictures(in: book).map(\.id), [shots[0].id, shots[2].id, shots[3].id])
    }

    @MainActor
    func testEachPageExportsUpToFourPhotosAndOnlyItsOwnOptedInNotes() async throws {
        var book = DiaryBook(title: "Day", date: Date(), people: [0, 1])
        for (i, source) in ["beach", "pudding", "soda", "window", "train"].enumerated() {
            book.add([DiaryPhoto(source: source, minute: 600 + i, person: i % 2)])
            if i == 2 {
                try await assertPNG(.page(lang: .ko, book: book, hour: 10), height: 1350)
            }
        }
        book.edit(10) { scene in
            scene.notes = [
                DiaryNote(person: 0, body: "바다", x: 0.2, y: 0.3, page: 0),
                DiaryNote(person: 1, body: "산책", x: 0.7, y: 0.8, page: 0),
                DiaryNote(person: 1, body: "電車", x: 0.3, y: 0.6, page: 1)
            ]
        }
        func page(_ index: Int, notes: Bool = false) -> PrintRecipe {
            PrintRecipe.page(lang: .ko, book: book, hour: 10, page: index, includeNote: notes)
        }
        let hidden = page(0)
        let first = page(0, notes: true)
        let second = page(1, notes: true)
        XCTAssertEqual(first.times, ["10:00", "10:01", "10:02", "10:03"])
        XCTAssertEqual(second.times, ["10:04"])
        XCTAssertNotEqual(first, hidden)
        try await assertPNG(first, height: 1350)
        try await assertPNG(second, height: 1350)

        book.edit(10) { $0.notes[0].move(x: 0.8, y: 0.3, page: 0) }
        let moved = page(0, notes: true)
        XCTAssertNotEqual(moved, first)
        XCTAssertEqual(hidden, page(0))
        XCTAssertEqual(second, page(1, notes: true))
        let originalPNG = await first.render()
        let movedPNG = await moved.render()
        XCTAssertNotEqual(try XCTUnwrap(originalPNG).data, try XCTUnwrap(movedPNG).data)
        book.edit(10) { $0.notes[1].body = "새로운 한마디" }
        XCTAssertNotEqual(moved, page(0, notes: true))
        XCTAssertEqual(second, page(1, notes: true))
    }

    @MainActor
    func testMissingImageNeverSilentlyExportsPartialDay() async throws {
        let book = DiaryBook(title: "Trip", date: Date(), people: [0, 1], photos: [
            DiaryPhoto(source: "beach", minute: 859, person: 0),
            DiaryPhoto(source: "missing-file", minute: 865, person: 1)
        ])
        let missing = await PrintRecipe.recap(book: book, frame: .film).render()
        XCTAssertNil(missing)
        var page = book
        page.photos[0].minute = 860
        page.photos[1].minute = 875
        page.add([DiaryPhoto(source: "soda", minute: 861, person: 0),
                  DiaryPhoto(source: "window", minute: 862, person: 1)])
        let partial = await PrintRecipe.page(lang: .ko, book: page, hour: 14).render()
        XCTAssertNil(partial)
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
             .page(lang: .ko, book: diary, hour: 2, includeTitle: title, includeNote: note)]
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
    func testNewPhotosOpenOnCorrectPageAndSurviveReopening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = DiaryDisk(url: folder.appendingPathComponent("books.json"))
        let store = DiaryStore(disk: disk)
        var personal = DiaryBook.samples[0]
        personal.isSample = false
        XCTAssertTrue(store.commit { $0.insert(personal) })
        let destination = try XCTUnwrap(store.receive([
            PhotoDraft(source: "beach", minute: 655, person: 0),
            PhotoDraft(source: "pudding", minute: 619, person: 1)
        ]))
        XCTAssertEqual(destination.0, 10)
        XCTAssertEqual(destination.1, 0)
        let next = try XCTUnwrap(store.receive([PhotoDraft(source: "train", minute: 656, person: 0)]))
        XCTAssertEqual(next.1, 1)
        let reopened = DiaryStore(disk: disk)
        let book = try XCTUnwrap(reopened.archive.current)
        XCTAssertEqual(book.pictures(at: 10).map(\.minute), [618, 619, 622, 655, 656])
        XCTAssertEqual(book.picks.count, 3)
        XCTAssertEqual(book.picks, store.archive.current?.picks)
        XCTAssertEqual(reopened.archive, store.archive)
    }
}
