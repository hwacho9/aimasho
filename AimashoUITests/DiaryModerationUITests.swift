import XCTest

final class DiaryModerationUITests: XCTestCase {
    @MainActor
    private func openModeration(withParticipants: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "en"]
        if withParticipants { app.launchArguments.append("-uiTestParticipants") }
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 10))
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 6))
        let safety = app.buttons["settings.moderation"].firstMatch
        reveal(safety, in: app)
        safety.tap()
        return app
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if element.waitForExistence(timeout: 1) && element.isHittable { return }
        for _ in 0..<3 {
            app.swipeUp()
            if element.wait(for: \.isHittable, toEqual: true, timeout: 2) { return }
        }
        XCTFail("Could not scroll to \(element)")
    }

    @MainActor
    private func snapshot(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "diaryroll-moderation-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testNoSharedDiariesShowsEmptyState() {
        let app = openModeration(withParticipants: false)
        XCTAssertTrue(app.staticTexts["moderation.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["moderation.member"].exists)
        XCTAssertFalse(app.buttons["moderation.unblock"].exists)
        snapshot("empty", in: app)
    }

    @MainActor
    func testSettingsOffersOtherMembersAndConfirmsBlocking() {
        let app = openModeration(withParticipants: true)
        let members = app.buttons.matching(identifier: "moderation.member")
        XCTAssertTrue(members.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(members.count, 2)
        snapshot("members", in: app)
        members.firstMatch.tap()
        XCTAssertTrue(app.buttons["moderation.reason"].waitForExistence(timeout: 5))
        snapshot("report", in: app)
        reveal(app.buttons["moderation.block"], in: app)
        app.buttons["moderation.block"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Block"].exists)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["moderation.report"].isEnabled)
    }

    @MainActor
    func testReportReasonAndDescriptionLimit() {
        let app = openModeration(withParticipants: true)
        let member = app.buttons.matching(identifier: "moderation.member").firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        member.tap()
        let reason = app.buttons["moderation.reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertEqual(reason.value as? String, "Harassment or threats")
        reason.tap()
        let spam = app.buttons["Spam or impersonation"]
        XCTAssertTrue(spam.waitForExistence(timeout: 5))
        spam.tap()
        XCTAssertEqual(reason.value as? String, "Spam or impersonation")

        let details = app.descendants(matching: .any)["moderation.details"].firstMatch
        reveal(details, in: app)
        details.tap()
        details.typeText(String(repeating: "1", count: 501))
        let report = app.buttons["moderation.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertFalse(report.isEnabled)
        details.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(report.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    }
}
