import XCTest

final class DiaryFlowTests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launch()
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.library"].exists)
        return app
    }

    @MainActor
    private func openSample() -> XCUIApplication {
        let app = launch()
        tap("home.sample.0", in: app)
        XCTAssertTrue(app.buttons["diary.hour.10"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func snapshot(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ name: String, in app: XCUIApplication) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), name)
        if button.isHittable && button.isEnabled {
            button.tap()
            return
        }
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
        let app = openSample()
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
        tap("home.import", in: app)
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
        let app = openSample()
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
        tap("home.capture", in: app)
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
        let app = openSample()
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
        XCTAssertFalse(app.buttons["home.recent.0"].exists)
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.tap()
        title.typeText("Day trip")
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["diary.hour.12"].exists)
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.hour.12"].exists)
        tap("diary.home", in: app)
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testEmptyDateOnHomeCalendarCreatesPastMemory() {
        let app = launch()
        snapshot("aimasho-home", in: app)
        let previous = app.buttons["library.previousMonth"].firstMatch
        if !previous.exists || !previous.isHittable { app.swipeUp() }
        tap("library.previousMonth", in: app)
        tap("library.day.1", in: app)
        XCTAssertTrue(app.textFields["library.title"].waitForExistence(timeout: 5))
        let create = app.buttons["library.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 4))
        XCTAssertFalse(create.isEnabled)
        let title = app.textFields["library.title"]
        title.tap()
        title.typeText("Day off")
        tap("library.create", in: app)
        tap("photo.sample.soda", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 6))
        tap("diary.home", in: app)
        XCTAssertTrue(app.buttons["home.memory"].waitForExistence(timeout: 6))
        app.swipeUp()
        snapshot("aimasho-calendar", in: app)
        tap("home.memory", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testSameDayDiariesCanBeDistinguishedByFirstPhotoTime() {
        let app = launch()
        for (sample, time) in [("crossing", "10:18"), ("soda", "12:40")] {
            tap("home.new", in: app)
            let title = app.textFields["library.title"]
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            title.tap()
            title.typeText("Walk")
            tap("library.create", in: app)
            tap("photo.sample." + sample, in: app)
            tap("photo.add", in: app)
            XCTAssertTrue(app.buttons["diary.photo." + time].waitForExistence(timeout: 6))
            tap("diary.home", in: app)
        }
        XCTAssertTrue(app.buttons["home.recent.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["home.today"].exists)
        app.swipeUp()
        let day = Calendar(identifier: .gregorian).component(.day, from: Date())
        tap("library.day.\(day)", in: app)
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Walk' AND label CONTAINS '10:18'")).firstMatch
        let second = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Walk' AND label CONTAINS '12:40'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.exists)
        first.tap()
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.photo.12:40"].exists)
    }
}
