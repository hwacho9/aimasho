import XCTest

final class DiaryModerationUITests: XCTestCase {
    @MainActor
    func testSettingsOffersOtherMembersAndConfirmsBlocking() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-uiTestParticipants", "-diary.language", "en"]
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 10))
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 6))
        let safety = app.buttons["settings.moderation"].firstMatch
        for _ in 0..<2 {
            if safety.exists && safety.isHittable { break }
            app.swipeUp()
            if safety.wait(for: \.isHittable, toEqual: true, timeout: 2) { break }
        }
        XCTAssertTrue(safety.isHittable)
        safety.tap()
        let members = app.buttons.matching(identifier: "moderation.member")
        XCTAssertTrue(members.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(members.count, 2)
        members.firstMatch.tap()
        XCTAssertTrue(app.buttons["moderation.report"].waitForExistence(timeout: 5))
        app.buttons["moderation.block"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Block"].exists)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["moderation.report"].isEnabled)
    }
}
