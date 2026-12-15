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
        XCTAssertTrue(button.waitForExistence(timeout: 6), name)
        if !button.isHittable { app.swipeUp() }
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
    func testPickOneThenPlanANewOutingFromRecap() {
        let app = launch()
        tap("diary.star.10:22", in: app)
        tap("diary.recap", in: app)
        XCTAssertTrue(app.buttons["print.save"].waitForExistence(timeout: 8))
        tap("recap.next", in: app)
        XCTAssertTrue(app.textFields["planner.title"].waitForExistence(timeout: 6))
        tap("planner.next", in: app)
        XCTAssertTrue(app.buttons["planner.invitation"].waitForExistence(timeout: 4))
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
