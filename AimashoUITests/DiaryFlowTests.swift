import XCTest

final class DiaryFlowTests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launch()
        XCTAssertTrue(app.buttons["diary.hour.10"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func tap(_ name: String, in app: XCUIApplication) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), name)
        let usable = NSPredicate(format: "isHittable == true AND isEnabled == true")
        let ready = XCTNSPredicateExpectation(predicate: usable, object: button)
        if XCTWaiter.wait(for: [ready], timeout: 2) != .completed {
            let scroll = app.scrollViews.containing(.button, identifier: name).firstMatch
            if scroll.exists {
                if button.frame.midY > scroll.frame.midY { scroll.swipeUp() }
                else { scroll.swipeDown() }
            }
            let visible = XCTNSPredicateExpectation(predicate: usable, object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed, name)
        }
        button.tap()
    }

    @MainActor
    func testSwitchHourDecorateAndPreviewPage() {
        let app = launch()
        tap("diary.hour.12", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 3))
        tap("diary.stickers", in: app)
        tap("sticker.train", in: app)
        tap("sticker.done", in: app)
        tap("diary.export", in: app)
        XCTAssertTrue(app.buttons["print.save"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testSinglePersonStoryFromSampleImportWithoutCamera() {
        let app = launch()
        tap("diary.add", in: app)
        tap("photo.sample.soda", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["diary.hour.10"].exists)
        tap("diary.star.12:40", in: app)
        tap("diary.recap", in: app)
        XCTAssertTrue(app.buttons["print.save"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["print.share"].exists)
        let title = app.switches["print.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "0")
    }

    @MainActor
    func testChangeStationeryAndBrowseCalendar() {
        let app = launch()
        tap("diary.paper", in: app)
        tap("stationery.blossom", in: app)
        tap("stationery.apply", in: app)
        tap("diary.paper", in: app)
        let blossom = app.buttons["stationery.blossom"]
        XCTAssertTrue(blossom.waitForExistence(timeout: 4))
        XCTAssertTrue(blossom.isSelected)
        tap("stationery.apply", in: app)
        tap("diary.library", in: app)
        tap("library.calendar", in: app)
        tap("library.previousMonth", in: app)
        tap("library.day.1", in: app)
        XCTAssertTrue(app.buttons["library.day.1"].isSelected)
        tap("library.new", in: app)
        XCTAssertTrue(app.textFields["library.title"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testUnavailableCameraHasPhotoPickerFallback() throws {
        #if targetEnvironment(simulator)
        let app = launch()
        tap("diary.capture", in: app)
        tap("camera.fallback.library", in: app)
        XCTAssertTrue(app.buttons["photo.picker"].waitForExistence(timeout: 8))
        tap("photo.sample.pudding", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:42"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["diary.hour.10"].exists)
        #else
        throw XCTSkip("Camera access requires an operator on physical devices.")
        #endif
    }

    @MainActor
    func testThreeMomentRecapCanReplaceFourFavorites() {
        let app = launch()
        tap("diary.star.10:22", in: app)
        tap("diary.recap", in: app)
        let count = app.staticTexts["recap.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 6))
        XCTAssertEqual(count.label, "4 / 4")
        tap("recap.three", in: app)
        XCTAssertEqual(count.label, "3 / 4")
        XCTAssertTrue(app.buttons["print.save"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testCreateDiaryAndUseBundledImageWithoutPhotoPermission() {
        let app = launch()
        tap("diary.library", in: app)
        tap("library.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.tap()
        title.typeText("Day trip")
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["diary.hour.12"].exists)
    }
}
