import XCTest

final class DiaryConsentUITests: DiaryScreenTestCase {
    @MainActor
    func testAppleRequiresBothAgreementsAndOffersOfflineDocuments() {
        let app = welcomeApp(language: "ko")
        app.launchArguments.append("-uiTestAnalytics")
        app.launch()
        XCTAssertTrue(app.buttons["account.start"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["welcome.guest"].isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        snapshot("consent-welcome", in: app)
        tap("welcome.privacy", in: app)
        XCTAssertTrue(app.staticTexts["DiaryRoll 테스트 버전 개인정보 처리방침"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["닫기"].tap()
        tap("account.start", in: app)
        let next = app.buttons["consent.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        for choice in ["all", "terms", "collection", "analytics"] {
            XCTAssertFalse(app.buttons["consent." + choice].isSelected)
        }
        snapshot("consent-apple", in: app)

        for (link, heading) in [("readTerms", "DiaryRoll 테스트 버전 이용약관"),
                                ("readCollection", "개인정보 수집·이용 동의"),
                                ("privacy", "DiaryRoll 테스트 버전 개인정보 처리방침")] {
            tap("consent." + link, in: app)
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["legal.contents"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            if link == "readCollection" { snapshot("consent-collection", in: app) }
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        tap("consent.terms", in: app)
        XCTAssertFalse(next.isEnabled)
        tap("consent.collection", in: app)
        XCTAssertTrue(next.isEnabled)
        XCTAssertFalse(app.buttons["consent.analytics"].isSelected)
        XCTAssertFalse(app.buttons["consent.all"].isSelected)
        snapshot("consent-required", in: app)
        tap("consent.continue", in: app)
        // Stop at the native button. These tests never authorize an Apple Account.
        XCTAssertTrue(appleButton(in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["account.start"].exists)
        snapshot("consent-apple-ready", in: app)
    }

    @MainActor
    func testGuestCanCancelAnInvitationAndReviewConsentAfterRelaunch() throws {
        let app = welcomeApp(language: "ko")
        app.launchArguments.append("-uiTestAnalytics")
        let link = try XCTUnwrap(URL(string: "aimasho://join?token=" + String(repeating: "a", count: 43)))
        app.open(link)
        tap("welcome.guest", in: app)
        XCTAssertTrue(app.buttons["consent.all"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["sharing.replaceLink"].exists)
        XCTAssertFalse(app.staticTexts["sharing.previewTitle"].exists)
        snapshot("consent-guest", in: app)
        tap("consent.all", in: app)
        XCTAssertTrue(app.buttons["consent.analytics"].isSelected)
        XCTAssertTrue(app.buttons["consent.continue"].isEnabled)
        tap("consent.terms", in: app)
        XCTAssertFalse(app.buttons["consent.all"].isSelected)
        XCTAssertFalse(app.buttons["consent.continue"].isEnabled)
        tap("consent.cancel", in: app)

        tap("home.sharing", in: app)
        XCTAssertTrue(app.buttons["consent.all"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["consent.analytics"].isSelected)
        XCTAssertFalse(app.buttons["consent.continue"].isEnabled)
        acceptRequiredConsent(in: app)
        tap("sharing.close", in: app)
        app.terminate()
        app.launch()
        tap("home.sharing", in: app)
        tap("sharing.close", in: app)
        tap("home.settings", in: app)
        let history = app.buttons["settings.consent"].firstMatch
        revealSetting(history, in: app)
        snapshot("consent-settings", in: app)
        history.tap()
        let receipt = app.descendants(matching: .any)
        XCTAssertTrue(receipt["consent.acceptedAt"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(receipt["consent.version"].firstMatch.exists)
        snapshot("consent-history", in: app)
    }

    @MainActor
    func testAnalyticsSelectedWithAllCanBeWithdrawnInSettings() {
        let app = welcomeApp(language: "en")
        app.launchArguments.append("-uiTestAnalytics")
        app.launch()
        tap("welcome.guest", in: app)
        tap("home.sharing", in: app)
        tap("consent.all", in: app)
        XCTAssertTrue(app.buttons["consent.analytics"].isSelected)
        tap("consent.continue", in: app)
        tap("sharing.close", in: app)
        tap("home.settings", in: app)
        openPrivacy(in: app)
        let enabled = app.alerts["App analytics is on"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        enabled.buttons["Stop analytics"].tap()
        openPrivacy(in: app)
        XCTAssertTrue(app.alerts["App analytics is off"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testExpiredAgreementsPrecedeTheProfile() {
        let app = welcomeApp(language: "ko")
        app.launchArguments += ["-uiTestProfile", "-uiTestExpiredConsent"]
        app.launch()
        let next = app.buttons["consent.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertFalse(next.isEnabled)
        XCTAssertFalse(app.textFields["profile.name"].exists)
        snapshot("consent-renewal", in: app)
        acceptRequiredConsent(in: app)
        XCTAssertTrue(app.textFields["profile.name"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testDecliningRenewalKeepsPrivateDiariesAvailable() {
        let app = welcomeApp(language: "ja")
        app.launchArguments += ["-uiTestProfile", "-uiTestExpiredConsent"]
        app.launch()
        tap("consent.cancel", in: app)
        XCTAssertTrue(app.buttons["home.new"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["profile.name"].exists)
        tap("home.new", in: app)
        XCTAssertTrue(app.textFields["library.title"].waitForExistence(timeout: 5))
    }
}
