import XCTest
import UIKit

class DiaryScreenTestCase: XCTestCase {
    @MainActor
    func snapshot(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func tap(_ name: String, in app: XCUIApplication) {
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
    func revealSetting(_ row: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 6))
        // Form loads rows lazily. The privacy row may appear just below the
        // visible area after the first swipe, especially with Japanese text.
        for _ in 0..<2 {
            if row.exists && row.isHittable && row.frame.maxY <= app.frame.maxY - 50 { return }
            app.swipeUp()
            if row.wait(for: \.isHittable, toEqual: true, timeout: 2) { return }
        }
        XCTFail("Setting did not scroll into view: \(row)")
    }

    @MainActor
    func openPrivacy(in app: XCUIApplication) {
        let row = app.buttons["settings.privacy"].firstMatch
        revealSetting(row, in: app)
        row.tap()
    }

    @MainActor
    func appleButton(in app: XCUIApplication) -> XCUIElement {
        // Some iOS versions expose the native button's label instead of SwiftUI's identifier.
        let predicate = NSPredicate(format: "identifier == 'account.apple' OR label IN %@",
                                    ["Apple로 계속하기", "Appleで続ける", "Continue with Apple"])
        return app.buttons.matching(predicate).firstMatch
    }

    @MainActor
    func welcomeApp(language: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let locales = ["ja": "ja_JP", "ko": "ko_KR", "en": "en_US"]
        app.launchArguments = ["-uiTestDiary", "-uiTestWelcome", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", locales[language]!]
        app.launchEnvironment["AIMASHO_WELCOME_TEST_ID"] = UUID().uuidString
        return app
    }

    @MainActor
    func acceptRequiredConsent(in app: XCUIApplication) {
        tap("consent.terms", in: app)
        tap("consent.collection", in: app)
        tap("consent.continue", in: app)
    }
}

final class DiaryFlowTests: DiaryScreenTestCase {
    @MainActor
    private func launch(withParticipants: Bool = false, withSamples: Bool = false, language: String = "ko") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", language]
        if withParticipants { app.launchArguments.append("-uiTestParticipants") }
        if withSamples { app.launchArguments.append("-uiTestSamples") }
        app.launch()
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.library"].exists)
        return app
    }

    @MainActor
    private func openSample() -> XCUIApplication {
        let app = launch(withSamples: true)
        tap("home.sample.0", in: app)
        XCTAssertTrue(app.buttons["diary.hour.10"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func launchWelcome(language: String) -> XCUIApplication {
        let app = welcomeApp(language: language)
        app.launch()
        let guest = app.buttons["welcome.guest"]
        XCTAssertTrue(guest.waitForExistence(timeout: 10))
        XCTAssertTrue(guest.isEnabled)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "DiaryRoll")).firstMatch.exists)
        let apple = app.buttons["account.start"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        XCTAssertTrue(apple.isEnabled)
        XCTAssertFalse(app.buttons["home.capture"].exists)
        snapshot("aimasho-welcome-\(language)", in: app)
        return app
    }

    @MainActor
    func testProfileBeforeHomeThenReuseAndEditName() {
        let app = welcomeApp(language: "ja")
        app.launchArguments.append("-uiTestProfile")
        app.launch()
        let name = app.textFields["profile.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["home.capture"].exists)
        XCTAssertFalse(app.buttons["profile.save"].isEnabled)
        XCTAssertTrue(app.buttons["avatar.photo"].waitForExistence(timeout: 5))
        tap("avatar.preset.sticker-sun", in: app)
        XCTAssertTrue(app.buttons["avatar.preset.sticker-sun"].isSelected)
        snapshot("aimasho-profile-ja", in: app)
        name.tap()
        name.typeText("Nao")
        tap("profile.save", in: app)
        tap("home.sharing", in: app)
        let selected = app.staticTexts["sharing.profileName"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.label, "Nao")
        XCTAssertFalse(app.textFields["sharing.name"].exists)
        tap("sharing.close", in: app)
        tap("home.settings", in: app)
        tap("settings.editName", in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Nao")
        XCTAssertTrue(app.buttons["avatar.preset.sticker-sun"].isSelected)
        tap("avatar.preset.avatar-2", in: app)
        name.tap()
        name.typeText("mi")
        tap("profile.save", in: app)
        tap("settings.done", in: app)
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        tap("home.sharing", in: app)
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.label, "Naomi")
        XCTAssertFalse(name.exists)
        tap("sharing.close", in: app)
        tap("home.settings", in: app)
        tap("settings.editName", in: app)
        let avatar = app.buttons["avatar.preset.avatar-2"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertTrue(avatar.isSelected)
        tap("avatar.reset", in: app)
        XCTAssertFalse(avatar.isSelected)
        tap("profile.cancel", in: app)
        tap("settings.editName", in: app)
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertTrue(avatar.isSelected)
    }

    @MainActor
    func testPhotoLibraryAvatarOnFixtureSimulator() throws {
        #if targetEnvironment(simulator)
        // Only run on a dedicated simulator seeded with a sample image via simctl addmedia.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_AVATAR_FIXTURE"] == "1")
        let app = launchWelcome(language: "ko")
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        tap("settings.editAvatar", in: app)
        tap("avatar.photo", in: app)
        let image = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 12))
        // PhotosUI runs in a separate process and can expose a visible thumbnail as non-hittable.
        let frame = image.frame
        XCTAssertTrue(app.frame.contains(frame))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        let zoom = app.sliders["crop.zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["crop.portrait"].exists)
        zoom.adjust(toNormalizedSliderPosition: 0.15)
        let canvas = app.otherElements["crop.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvas.swipeRight()
        snapshot("aimasho-crop-avatar-ko", in: app)
        tap("crop.apply", in: app)
        let preview = app.descendants(matching: .any).matching(identifier: "avatar.preview").firstMatch
        let photo = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "내 사진"), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [photo], timeout: 10), .completed)
        tap("avatar.save", in: app)
        tap("settings.done", in: app)
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        tap("home.settings", in: app)
        tap("settings.editAvatar", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertEqual(preview.value as? String, "내 사진")
        snapshot("aimasho-avatar-photo-ko", in: app)
        #endif
    }

    @MainActor
    func testGuestCanPickAndResetPersonalIconWithoutSigningIn() {
        let app = launchWelcome(language: "ko")
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        tap("settings.editAvatar", in: app)
        tap("avatar.preset.sticker-heart", in: app)
        snapshot("aimasho-avatar-guest-ko", in: app)
        tap("avatar.save", in: app)
        tap("settings.done", in: app)
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        tap("home.settings", in: app)
        tap("settings.editAvatar", in: app)
        let icon = app.buttons["avatar.preset.sticker-heart"]
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        XCTAssertTrue(icon.isSelected)
        tap("avatar.reset", in: app)
        tap("avatar.save", in: app)
        tap("settings.editAvatar", in: app)
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        XCTAssertFalse(icon.isSelected)
        XCTAssertFalse(app.buttons["avatar.reset"].isEnabled)
    }

    @MainActor
    func testInvitationWaitsForAccountName() throws {
        let app = welcomeApp(language: "ko")
        app.launchArguments.append("-uiTestProfile")
        let link = try XCTUnwrap(URL(string: "aimasho://join?token=" + String(repeating: "a", count: 43)))
        app.open(link)
        let name = app.textFields["profile.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["sharing.close"].exists)
        name.tap()
        name.typeText("Sung")
        tap("profile.save", in: app)
        XCTAssertTrue(app.buttons["sharing.replaceLink"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["sharing.joinTab"].isSelected)
    }

    @MainActor
    func testWelcomeGuestChoicePersistsAndAppleRemainsInSettings() {
        let app = launchWelcome(language: "ko")
        XCTAssertTrue(app.buttons["welcome.guest"].label.contains("로그인"))
        tap("welcome.guest", in: app)
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["home.capture"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["welcome.guest"].exists)
        tap("home.settings", in: app)
        tap("account.start", in: app)
        XCTAssertTrue(app.buttons["consent.terms"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["consent.continue"].isEnabled)
        tap("consent.cancel", in: app)
        XCTAssertTrue(app.buttons["account.start"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func selectLanguage(_ code: String, from menu: String, in app: XCUIApplication) {
        tap(menu, in: app)
        let name = ["ja": "日本語", "ko": "한국어", "en": "English"][code]!
        let match = NSPredicate(format: "identifier == %@ OR label == %@", "language." + code, name)
        let option = app.buttons.matching(match).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 4), name)
        option.tap()
    }

    @MainActor
    private func optInFromSettings() -> XCUIApplication {
        let app = welcomeApp(language: "en")
        app.launchArguments.append("-uiTestAnalytics")
        app.launch()
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        XCTAssertFalse(app.switches["settings.analytics"].exists)
        openPrivacy(in: app)
        let disabled = app.alerts["App analytics is off"]
        XCTAssertTrue(disabled.waitForExistence(timeout: 4))
        disabled.buttons["Allow analytics"].tap()
        return app
    }

    @MainActor
    func testAnalyticsOptInAndWithdrawalWithoutSwitch() {
        let app = optInFromSettings()
        openPrivacy(in: app)
        let enabled = app.alerts["App analytics is on"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 4))
        enabled.buttons["Stop analytics"].tap()
        tap("settings.done", in: app)
        app.terminate()
        app.launch()
        tap("home.settings", in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        openPrivacy(in: app)
        let disabled = app.alerts["App analytics is off"]
        XCTAssertTrue(disabled.waitForExistence(timeout: 4))
        disabled.buttons["Allow analytics"].tap()
        openPrivacy(in: app)
        XCTAssertTrue(enabled.waitForExistence(timeout: 4))
    }

    @MainActor
    func testAnalyticsDiaryFlowWithNestedCropAndReturn() {
        let app = optInFromSettings()
        tap("settings.done", in: app)
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Private test title\n")
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.crop", in: app)
        tap("crop.cancel", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        tap("diary.home", in: app)
        tap("home.settings", in: app)
        tap("settings.done", in: app)
        XCTAssertTrue(app.buttons["home.recent.0"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAnalyticsDeclineDoesNotBlockGuestAndIsRemembered() {
        let app = welcomeApp(language: "ja")
        app.launchArguments.append("-uiTestAnalytics")
        app.launch()
        tap("welcome.guest", in: app)
        tap("home.sharing", in: app)
        XCTAssertTrue(app.buttons["consent.analytics"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["consent.analytics"].isSelected)
        snapshot("analytics-consent-ja", in: app)
        acceptRequiredConsent(in: app)
        tap("sharing.close", in: app)
        app.terminate()
        app.launch()
        tap("home.settings", in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.switches["settings.analytics"].exists)
        snapshot("analytics-settings-ja", in: app)
        openPrivacy(in: app)
        XCTAssertTrue(app.alerts["利用状況の分析はオフです"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testPrivateGuestCanChangeNotificationsAndKeepChoiceAcrossLaunches() {
        let app = launchWelcome(language: "en")
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        let toggle = app.switches["settings.diaryNotifications"].firstMatch
        revealSetting(toggle, in: app)
        for category in ["Photos", "notes", "stickers"] {
            XCTAssertTrue(toggle.label.localizedCaseInsensitiveContains(category), toggle.label)
        }
        XCTAssertEqual(toggle.value as? String, "1")
        snapshot("diaryroll-notification-settings-en", in: app)
        // SwiftUI exposes the entire row as a switch. Tap the control at its trailing edge.
        let control = CGVector(dx: 0.9, dy: 0.5)
        toggle.coordinate(withNormalizedOffset: control).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        tap("settings.done", in: app)
        app.terminate()
        app.launch()
        tap("home.settings", in: app)
        revealSetting(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: control).tap()
        XCTAssertEqual(toggle.value as? String, "1")
    }

    @MainActor
    func testNotificationsDeniedOffersDeviceSettingsWithoutAnalytics() {
        let app = welcomeApp(language: "en")
        app.launchArguments += ["-uiTestAnalytics", "-uiTestNotificationsDenied"]
        app.launch()
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        let link = app.buttons["settings.notificationPermission"]
        revealSetting(link, in: app)
        XCTAssertEqual(link.label, "Allow notifications in Settings")
        XCTAssertFalse(app.switches["settings.diaryNotifications"].exists)
        snapshot("diaryroll-notification-denied-en", in: app)
    }

    @MainActor
    func testSettingsKeepsControlsWithoutGuideSectionsInAllLanguages() {
        let app = launchWelcome(language: "ja")
        tap("welcome.guest", in: app)
        tap("home.settings", in: app)
        for (language, invite, guide, storage, analytics) in [
            ("ja", "友だちを招待", "日記の使い方", "この端末に保存", "利用状況を共有"),
            ("ko", "친구 초대", "일기 쓰는 방법", "기기 내 저장", "사용 데이터 공유"),
            ("en", "Invite friends", "How to use the diary", "On this device", "Share usage data")
        ] {
            if language != "ja" { selectLanguage(language, from: "settings.language", in: app) }
            XCTAssertTrue(app.buttons["settings.inviteFriend"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["settings.inviteFriend"].label, invite)
            XCTAssertEqual(app.buttons["settings.language"].value as? String,
                           ["ja": "日本語", "ko": "한국어", "en": "English"][language])
            XCTAssertFalse(app.staticTexts[guide].exists)
            XCTAssertFalse(app.staticTexts[storage].exists)
            if !app.buttons["settings.inviteFriend"].isHittable { app.swipeUp() }
            XCTAssertFalse(app.switches["settings.analytics"].exists)
            XCTAssertFalse(app.switches[analytics].exists)
            XCTAssertFalse(app.staticTexts[analytics].exists)
            snapshot("diaryroll-settings-\(language)", in: app)
            let toggle = app.switches["settings.diaryNotifications"].firstMatch
            revealSetting(toggle, in: app)
            let words = ["ja": ["写真", "ひと言", "シール"], "ko": ["사진", "한마디", "스티커"],
                         "en": ["photo", "note", "sticker"]][language]!
            for word in words {
                XCTAssertTrue(toggle.label.localizedCaseInsensitiveContains(word), toggle.label)
            }
            let explanation = app.staticTexts.matching(NSPredicate(format:
                "label CONTAINS[c] %@ AND label CONTAINS[c] %@ AND label CONTAINS[c] %@ AND label CONTAINS[c] %@",
                words[0], words[1], words[2], ["ja": "通知", "ko": "알려", "en": "notified"][language]!)).firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 3))
            snapshot("diaryroll-push-\(language)", in: app)
            if language != "en" { app.swipeDown() }
        }
        tap("settings.done", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["home.settings"].label, "Settings")
    }

    @MainActor
    func testWelcomeStartsInJapanese() {
        let app = launchWelcome(language: "ja")
        XCTAssertTrue(app.buttons["welcome.guest"].label.contains("ログイン"))
        selectLanguage("ko", from: "welcome.language", in: app)
        XCTAssertTrue(app.buttons["welcome.guest"].label.contains("로그인"))
    }

    @MainActor
    func testEnglishWelcomeAndNewDiary() {
        let app = launchWelcome(language: "en")
        XCTAssertEqual(app.buttons["welcome.guest"].label, "Continue as a guest")
        selectLanguage("ja", from: "welcome.language", in: app)
        XCTAssertTrue(app.buttons["welcome.guest"].label.contains("ログイン"))
        selectLanguage("en", from: "welcome.language", in: app)
        tap("welcome.guest", in: app)
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["home.settings"].label, "Settings")
        snapshot("diaryroll-home-en", in: app)
        tap("home.settings", in: app)
        XCTAssertTrue(app.buttons["account.start"].waitForExistence(timeout: 5))
        snapshot("diaryroll-account-en", in: app)
        tap("settings.done", in: app)
        tap("home.new", in: app)
        XCTAssertTrue(app.buttons["editor.inviteFriend"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["editor.inviteFriend"].label.contains("Invite friends by link"))
        XCTAssertEqual(app.buttons["library.create"].label, "Create diary")
        snapshot("diaryroll-new-en", in: app)
        tap("editor.inviteFriend", in: app)
        acceptRequiredConsent(in: app)
        XCTAssertTrue(app.textFields["sharing.name"].waitForExistence(timeout: 5))
        snapshot("diaryroll-invite-en", in: app)
    }

    @MainActor
    func testEnglishDiaryAndRecap() {
        let app = launch(withSamples: true, language: "en")
        XCTAssertTrue(app.buttons["home.sample.0"].label.contains("Late summer in Kamakura"))
        tap("home.sample.0", in: app)
        XCTAssertTrue(app.buttons["A seat by the sea"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.menu"].exists)
        XCTAssertFalse(app.buttons["diary.albumSettings"].exists)
        XCTAssertEqual(app.buttons["diary.page.delete"].label, "Delete page")
        XCTAssertTrue(app.buttons["diary.page.delete"].isHittable)
        XCTAssertEqual(app.buttons["diary.stickers"].label, "Sticker")
        snapshot("diaryroll-page-en", in: app)
        tap("diary.recap", in: app)
        XCTAssertTrue(app.buttons["print.save"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["print.save"].label, "Save PNG")
        snapshot("diaryroll-recap-en", in: app)
    }

    @MainActor
    func testJapaneseNewDiaryStartsWithInvitationAndNoInventedPeople() {
        let app = launchWelcome(language: "ja")
        tap("welcome.guest", in: app)
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["home.sample.0"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "home.sharing").count, 1)
        tap("home.new", in: app)
        let invite = app.buttons["editor.inviteFriend"]
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        XCTAssertTrue(invite.label.contains("リンク"))
        XCTAssertEqual(app.textFields.count, 1)
        XCTAssertFalse(app.buttons["editor.addFriend"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.person.'")).count, 0)
        for name in ["ゆい", "りん", "はな", "Rinn", "Han"] {
            XCTAssertFalse(app.staticTexts[name].exists)
        }
        snapshot("aimasho-new-ja", in: app)
        tap("editor.inviteFriend", in: app)
        acceptRequiredConsent(in: app)
        XCTAssertTrue(app.textFields["sharing.name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sharing.create"].label.contains("リンク"))
    }

    @MainActor
    func testWelcomeDefersInvitationUntilGuestContinues() throws {
        let app = welcomeApp(language: "ko")
        let link = try XCTUnwrap(URL(string: "aimasho://join?token=" + String(repeating: "a", count: 43)))
        app.open(link)
        XCTAssertTrue(app.buttons["welcome.guest"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["sharing.close"].exists)
        tap("welcome.guest", in: app)
        acceptRequiredConsent(in: app)
        XCTAssertTrue(app.buttons["sharing.replaceLink"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["sharing.joinTab"].isSelected)
    }

    @MainActor
    func testPersonalDiaryDoesNotRequireAppleSignIn() {
        let app = launch()
        tap("home.settings", in: app)
        XCTAssertTrue(app.buttons["settings.language"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["account.apple"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["account.unconfigured"].firstMatch.exists)
    }

    @MainActor
    func testInvitationNeedsExplicitJoinAndKeepsPersonalDiaryAvailable() {
        let app = launch()
        tap("home.sharing", in: app)
        XCTAssertTrue(app.textFields["sharing.title"].waitForExistence(timeout: 5))
        tap("sharing.joinTab", in: app)
        let link = app.textFields["sharing.link"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        link.typeText("invalid")
        XCTAssertFalse(app.buttons["sharing.join"].isEnabled)
        tap("sharing.close", in: app)
        tap("home.new", in: app)
        XCTAssertTrue(app.textFields["library.title"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSharedAlbumOpensMemberSafetyInJapanese() {
        let app = launch(withParticipants: true, language: "ja")
        tap("home.albumSettings.0", in: app)
        let link = app.buttons["album.moderation"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        if !link.isHittable { app.swipeUp() }
        snapshot("diaryroll-safety-album-ja", in: app)
        tap("album.moderation", in: app)
        let members = app.buttons.matching(identifier: "moderation.member")
        XCTAssertTrue(members.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(members.count, 2)
        members.firstMatch.tap()
        let reason = app.buttons["moderation.reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertEqual(reason.label, "通報理由")
        snapshot("diaryroll-safety-member-ja", in: app)
    }

    @MainActor
    func testLegalDocumentsOpenOfflineFromSettings() {
        let app = launch(language: "ko")
        tap("home.settings", in: app)
        for (row, heading, last) in [("settings.terms", "DiaryRoll 테스트 버전 이용약관", "변경과 문의"),
                                     ("settings.privacyPolicy", "DiaryRoll 테스트 버전 개인정보 처리방침", "문의와 권리 행사")] {
            let link = app.buttons[row].firstMatch
            revealSetting(link, in: app)
            if row == "settings.terms" { snapshot("diaryroll-safety-settings", in: app) }
            link.tap()
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 5))
            snapshot(row == "settings.terms" ? "diaryroll-terms" : "diaryroll-privacy-policy", in: app)
            tap("legal.contents", in: app)
            tap(last, in: app)
            XCTAssertTrue(app.staticTexts[last].wait(for: \.isHittable, toEqual: true, timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertFalse(app.buttons["settings.deleteAccount"].exists)
    }

    @MainActor
    func testGuestDeletionCanBeCancelledAndCompletedWithEmulator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "en"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        tap("home.sharing", in: app)
        acceptRequiredConsent(in: app)
        let title = app.textFields["sharing.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Deletion test")
        let name = app.textFields["sharing.name"]
        name.tap()
        name.typeText("Test")
        tap("sharing.create", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 20))
        tap("sharing.close", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 8))
        tap("diary.home", in: app)
        tap("home.settings", in: app)
        let link = app.buttons["settings.deleteAccount"].firstMatch
        revealSetting(link, in: app)
        link.tap()
        XCTAssertTrue(app.navigationBars["Delete account"].waitForExistence(timeout: 5))
        snapshot("diaryroll-deletion", in: app)
        let request = app.buttons["deletion.request"]
        for _ in 0..<3 {
            if request.waitForExistence(timeout: 1) && request.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["Private diaries stay on this device."].exists)
        tap("deletion.request", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        tap("deletion.request", in: app)
        XCTAssertTrue(alert.buttons["deletion.confirm"].waitForExistence(timeout: 5))
        alert.buttons["deletion.confirm"].firstMatch.tap()
        XCTAssertTrue(app.alerts.staticTexts["Account deleted"].waitForExistence(timeout: 25))
        app.alerts.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 8))
        tap("home.settings", in: app)
        revealSetting(app.buttons["settings.privacyPolicy"].firstMatch, in: app)
        XCTAssertFalse(app.buttons["settings.deleteAccount"].exists)
        tap("settings.done", in: app)
        tap("home.sharing", in: app)
        XCTAssertTrue(app.buttons["consent.terms"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["consent.continue"].isEnabled)
    }

    @MainActor
    func testCreateSharedDiaryAndIssueQRWithEmulator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        tap("home.sharing", in: app)
        acceptRequiredConsent(in: app)
        let title = app.textFields["sharing.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Sunday picnic")
        let name = app.textFields["sharing.name"]
        name.tap()
        name.typeText("Sung")
        tap("sharing.create", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 10))
        snapshot("aimasho-invite", in: app)
        tap("sharing.open", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 8))
        snapshot("aimasho-shared", in: app)
        tap("diary.shared", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 10))
        tap("sharing.close", in: app)
        tap("diary.home", in: app)
        tap("home.albumSettings.0", in: app)
        let albumName = app.textFields["library.title"]
        XCTAssertTrue(albumName.waitForExistence(timeout: 5))
        XCTAssertEqual(albumName.value as? String, "Sunday picnic")
        albumName.tap()
        albumName.typeText(" II\n")
        tap("library.save", in: app)
        let cover = app.buttons["home.recent.0"]
        XCTAssertTrue(cover.waitForExistence(timeout: 10))
        XCTAssertTrue(cover.label.contains("Sunday picnic II"))
        tap("home.albumSettings.0", in: app)
        XCTAssertTrue(albumName.waitForExistence(timeout: 5))
        XCTAssertEqual(albumName.value as? String, "Sunday picnic II")
        snapshot("aimasho-shared-settings-ko", in: app)
        tap("album.delete", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["모두의 앨범을 삭제할까요?"].exists)
        snapshot("aimasho-shared-delete-ko", in: app)
        alert.buttons["diary.delete.confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testInviteFromDraftCreatesARealSharedBook() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Friends\n")
        tap("editor.inviteFriend", in: app)
        acceptRequiredConsent(in: app)
        let name = app.textFields["sharing.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Sung")
        tap("sharing.create", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 12))
        let member = app.descendants(matching: .any)["sharing.member.me"].firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 4))
        XCTAssertTrue(member.label.contains("Sung"))
        XCTAssertTrue(app.staticTexts["sharing.linkHost"].label.contains("aimasho-invite.web.app"))
        tap("sharing.copy", in: app)
        XCTAssertEqual(app.buttons["sharing.copy"].label, "복사했어요")
        tap("sharing.open", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func post(_ endpoint: String, _ body: [String: Any], bearer: String? = nil) async throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:" + endpoint))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static let friendDiaryAPI = "5001/demo-aimasho-e2e/asia-northeast1/sharedDiary"

    @MainActor
    private func enterFriendTestName(_ name: String, in field: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        field.tap()
        // A sheet can still be settling when its text field first appears.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText(name)
    }

    @MainActor
    private func joinAlbumWithTwoFriends(pushDiary: UUID? = nil) async throws -> (XCUIApplication, String, String, String) {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let auth = "9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key"
        let api = Self.friendDiaryAPI
        let first = try await post(auth, ["returnSecureToken": true])
        let second = try await post(auth, ["returnSecureToken": true])
        let owner = try XCTUnwrap(first["idToken"] as? String)
        let peer = try XCTUnwrap(second["idToken"] as? String)
        let id = (pushDiary ?? UUID()).uuidString
        let create: [String: Any] = ["action": "create", "id": id, "title": "Weekend", "name": "Kai",
                                    "date": Int(Date.now.timeIntervalSince1970), "dayZone": "Asia/Tokyo"]
        _ = try await post(api, create, bearer: owner)
        let ticket = try await post(api, ["action": "invite", "id": id, "reusable": true], bearer: owner)
        let token = try XCTUnwrap(ticket["token"] as? String)
        _ = try await post(api, ["action": "join", "token": token, "name": "Sora"], bearer: peer)
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        if let pushDiary { app.launchEnvironment["AIMASHO_UI_PUSH_DIARY"] = pushDiary.uuidString }
        app.open(try XCTUnwrap(URL(string: "https://aimasho-invite.web.app/join#" + token)))
        acceptRequiredConsent(in: app)
        let name = app.textFields["sharing.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        enterFriendTestName("Nao\n", in: name, app: app)
        tap("sharing.join", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 10))
        return (app, owner, peer, id)
    }

    @MainActor
    private func friendInbox(_ bearer: String) async throws -> [[String: Any]] {
        let result = try await post(Self.friendDiaryAPI, ["action": "inbox"], bearer: bearer)
        return try XCTUnwrap(result["invitations"] as? [[String: Any]])
    }

    @MainActor
    func testActivityIsAvailableWithoutSigningInOrEnablingPush() {
        let app = launch(language: "ko")
        tap("home.activity", in: app)
        XCTAssertTrue(app.staticTexts["activity.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["activity.markAllRead"].exists)
        tap("activity.invites", in: app)
        XCTAssertTrue(app.buttons["activity.invites"].isSelected)
        tap("activity.reactions", in: app)
        XCTAssertTrue(app.buttons["activity.reactions"].isSelected)
        tap("activity.all", in: app)
        snapshot("diaryroll-activity-empty-ko", in: app)
        tap("activity.close", in: app)
        XCTAssertTrue(app.buttons["home.activity"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testActivityOpensCommentPageAndHandlesInvitation() async throws {
        let (app, owner, _, id) = try await joinAlbumWithTwoFriends()
        let api = Self.friendDiaryAPI
        let source = try await post(api, ["action": "read", "id": id], bearer: owner)
        let members = try XCTUnwrap(source["members"] as? [[String: String]])
        let me = try XCTUnwrap(members.first { $0["name"] == "Nao" }?["uid"])
        let author = try XCTUnwrap(members.first { $0["name"] == "Kai" }?["uid"])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        var book = source
        for minute in [480, 780, 781, 782, 783, 784] {
            book = try await post(api, ["action": "add", "id": id, "photoID": UUID().uuidString,
                                       "minute": minute, "jpeg": image.base64EncodedString()], bearer: owner)
        }
        let noteID = UUID().uuidString
        let note: [String: Any] = ["id": noteID, "uid": author, "body": "Hello", "page": 1]
        let scene: [String: Any] = ["hour": 13, "title": "Afternoon", "notes": [note], "stickers": []]
        _ = try await post(api, ["action": "edit", "id": id, "revision": try XCTUnwrap(book["revision"] as? Int),
                                 "scene": scene], bearer: owner)
        let newID = UUID().uuidString
        _ = try await post(api, ["action": "create", "id": newID, "title": "Coffee", "name": "Kai",
                                 "date": Int(Date.now.timeIntervalSince1970), "dayZone": "Asia/Tokyo",
                                 "friends": [["uid": me, "sourceID": id]]], bearer: owner)
        func waitForBadge(_ count: Int) -> Bool {
            let predicate = NSPredicate(format: "identifier == 'home.activity' AND value == %@", "未読\(count)件")
            return app.buttons.matching(predicate).firstMatch.waitForExistence(timeout: 10)
        }
        tap("diary.home", in: app)
        guard waitForBadge(3) else { return XCTFail("Expected one photo batch, a comment and an invitation") }
        snapshot("diaryroll-activity-home-ja", in: app)
        tap("home.activity", in: app)
        let accept = "activity.inbox.accept." + newID
        XCTAssertTrue(app.buttons[accept].waitForExistence(timeout: 8))
        let row = app.buttons["activity.row.note"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Kai"))
        XCTAssertFalse(row.label.contains("Hello"))
        snapshot("diaryroll-activity-ja", in: app)
        tap("activity.photos", in: app)
        let photos = app.buttons["activity.row.photo"]
        guard photos.waitForExistence(timeout: 5) else { return XCTFail("Missing new photo batch") }
        XCTAssertTrue(photos.label.contains("Kai"))
        XCTAssertTrue(photos.label.contains("Weekend"))
        XCTAssertTrue(photos.label.contains("6枚"))
        XCTAssertTrue(row.wait(for: \.exists, toEqual: false, timeout: 3))
        tap("activity.row.photo", in: app)
        guard app.buttons["diary.note." + noteID].waitForExistence(timeout: 12) else {
            return XCTFail("Expected the last uploaded photo on the second page")
        }
        tap("diary.home", in: app)
        guard waitForBadge(2) else { return XCTFail("Reading the photo batch should leave the comment unread") }
        tap("home.activity", in: app)
        tap("activity.reactions", in: app)
        guard app.buttons[accept].wait(for: \.exists, toEqual: false, timeout: 3) else {
            return XCTFail("Invitation still shown under reactions")
        }
        tap("activity.row.note", in: app)
        guard app.buttons["diary.note." + noteID].waitForExistence(timeout: 12) else {
            snapshot("diaryroll-activity-routing-error", in: app)
            return XCTFail("Comment notification did not open the second page")
        }
        XCTAssertTrue(app.buttons["diary.hour.13"].isSelected)
        tap("diary.home", in: app)
        guard waitForBadge(1) else { return XCTFail("Reading the comment should leave only the invitation unread") }
        tap("home.activity", in: app)
        tap("activity.markAllRead", in: app)
        XCTAssertTrue(app.buttons["activity.markAllRead"].wait(for: \.exists, toEqual: false, timeout: 3))
        tap("activity.invites", in: app)
        XCTAssertTrue(row.wait(for: \.exists, toEqual: false, timeout: 3))
        tap(accept, in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 10))
        tap("diary.home", in: app)
        XCTAssertTrue(waitForBadge(0))
        XCTAssertFalse(app.buttons["inbox.accept." + newID].exists)
    }

    @MainActor
    private func enableSimulatorNotifications(in app: XCUIApplication) {
        tap("home.settings", in: app)
        let toggle = app.switches["settings.diaryNotifications"].firstMatch
        revealSetting(toggle, in: app)
        XCTAssertTrue(toggle.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        // The OS remembers authorization between tests on the same simulator.
        if toggle.value as? String != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = NSPredicate(format: "label IN %@", ["Allow", "許可", "허용"])
            let permission = springboard.alerts.buttons.matching(allow).firstMatch
            if permission.waitForExistence(timeout: 5) { permission.tap() }
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        }
        tap("settings.done", in: app)
        XCTAssertTrue(app.buttons["home.activity"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testSystemPhotoNotificationOpensMovedPhoto() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let diary = env["AIMASHO_UI_PUSH_DIARY"].flatMap(UUID.init(uuidString:)),
              let photo = env["AIMASHO_UI_PUSH_PHOTO"].flatMap(UUID.init(uuidString:)) else {
            throw XCTSkip("Requires an emulator and a simulator photo push from the test host")
        }
        let (app, owner, _, id) = try await joinAlbumWithTwoFriends(pushDiary: diary)
        tap("diary.home", in: app)
        enableSimulatorNotifications(in: app)
        XCUIDevice.shared.press(.home)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        // The banner points to 10:00. By the time the recipient opens it the photo is on page 2 at 17:04.
        for minute in [600, 1020, 1021, 1022, 1023] {
            _ = try await post(Self.friendDiaryAPI, ["action": "add", "id": id, "minute": minute,
                "photoID": minute == 600 ? photo.uuidString : UUID().uuidString,
                "jpeg": image.base64EncodedString()], bearer: owner)
        }
        _ = try await post(Self.friendDiaryAPI, ["action": "retime", "id": id, "photoID": photo.uuidString,
                                                 "minute": 1024], bearer: owner)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "友だちが写真を追加しました")).firstMatch
        guard banner.waitForExistence(timeout: 25) else { return XCTFail("Missing photo notification") }
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        guard app.buttons["diary.photo.17:04"].waitForExistence(timeout: 15) else {
            snapshot("photo-notification-target-missing", in: app)
            return XCTFail("The photo notification did not open the moved photo's page")
        }
        XCTAssertTrue(app.buttons["diary.hour.17"].isSelected)
        snapshot("photo-notification-page-ja", in: app)
    }

    @MainActor
    func testSystemNotificationTapOpensTheCorrectHour() throws {
        let key = "AIMASHO_UI_PUSH_DIARY"
        let id = ProcessInfo.processInfo.environment[key] ?? ""
        try XCTSkipUnless(UUID(uuidString: id) != nil, "Requires a simulator push from the test host")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-uiTestParticipants", "-diary.language", "en"]
        app.launchEnvironment[key] = id
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        enableSimulatorNotifications(in: app)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "DiaryRoll simulator notification")).firstMatch
        guard banner.waitForExistence(timeout: 25) else {
            snapshot("notification-banner-missing", in: springboard)
            return XCTFail("The simulator did not show the test banner")
        }
        banner.tap()
        guard app.wait(for: .runningForeground, timeout: 8) else { return XCTFail("Notification did not resume app") }
        let hour = app.buttons["diary.hour.17"]
        guard hour.waitForExistence(timeout: 10) else {
            snapshot("notification-target-missing", in: app)
            return XCTFail("The diary was not opened")
        }
        XCTAssertTrue(hour.isSelected)
        tap("diary.home", in: app)
        XCTAssertTrue(app.buttons["home.activity"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSingleFriendAlbumInvitesImmediatelyAndAddsAnotherFriendFromList() async throws {
        let (app, kai, sora, sourceID) = try await joinAlbumWithTwoFriends()
        tap("diary.home", in: app)
        let album = app.buttons["home.group.4"]
        XCTAssertTrue(album.waitForExistence(timeout: 6))
        XCTAssertEqual(album.label, "Kai")
        tap("home.group.4", in: app)
        tap("library.sharing", in: app)
        let invited = app.buttons.matching(NSPredicate(format: "identifier == 'diary.shared' AND label CONTAINS '招待中'"))
        XCTAssertTrue(invited.firstMatch.waitForExistence(timeout: 12))

        // The single-friend shelf includes a group outing. Only Kai should be invited.
        let initial = try await friendInbox(kai)
        XCTAssertEqual(initial.count, 1)
        let target = try XCTUnwrap(initial.first?["id"] as? String)
        XCTAssertNotEqual(target, sourceID)
        let unselected = try await friendInbox(sora)
        XCTAssertTrue(unselected.isEmpty)

        tap("diary.shared", in: app)
        let pending = app.staticTexts["sharing.pending"]
        let names = app.staticTexts["sharing.pendingNames"]
        XCTAssertTrue(names.waitForExistence(timeout: 8))
        XCTAssertTrue(pending.label.contains("1人"))
        XCTAssertTrue(names.label.contains("Kai"))
        XCTAssertFalse(names.label.contains("Sora"))
        tap("sharing.chooseFriends", in: app)
        let other = app.buttons["sharing.friend.5"]
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertTrue(other.label.contains("Sora"))
        XCTAssertFalse(app.buttons["sharing.friend.4"].exists)
        tap("sharing.friend.5", in: app)
        XCTAssertTrue(other.isSelected)
        tap("sharing.confirmFriends", in: app)

        let updated = app.staticTexts.matching(NSPredicate(format: "identifier == 'sharing.pendingNames' AND label CONTAINS 'Sora'"))
        XCTAssertTrue(updated.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(names.label.contains("Kai"))
        XCTAssertTrue(pending.label.contains("2人"))
        for friend in [kai, sora] {
            let invitations = try await friendInbox(friend)
            XCTAssertEqual(invitations.count, 1)
            XCTAssertEqual(invitations.first?["id"] as? String, target)
            XCTAssertEqual(invitations.first?["sender"] as? String, "Nao")
        }
        tap("sharing.close", in: app)
        tap("diary.home", in: app)
        XCTAssertTrue(album.waitForExistence(timeout: 6))
        XCTAssertTrue((album.value as? String)?.contains("2冊") == true)
        tap("home.activity", in: app)
        tap("activity.invites", in: app)
        let sent = app.buttons.matching(identifier: "activity.row.inviteSent")
        XCTAssertTrue(sent.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(sent.count, 2)
        XCTAssertFalse(app.buttons["activity.markAllRead"].exists)
    }

    @MainActor
    func testGroupAlbumAutomaticallyInvitesFriendsAndReceivesRequests() async throws {
        let (app, owner, peer, id) = try await joinAlbumWithTwoFriends()
        let api = Self.friendDiaryAPI
        let source = try await post(api, ["action": "read", "id": id], bearer: owner)
        let members = try XCTUnwrap(source["members"] as? [[String: String]])
        let me = try XCTUnwrap(members.first { $0["name"] == "Nao" }?["uid"])
        tap("diary.home", in: app)
        tap("home.group.4-5", in: app)
        snapshot("aimasho-group-shelf-ja", in: app)
        tap("library.sharing", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 12))
        tap("diary.shared", in: app)
        XCTAssertTrue(app.staticTexts["sharing.pending"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["sharing.multiHint"].waitForExistence(timeout: 8))
        snapshot("aimasho-group-invited-ja", in: app)
        tap("sharing.close", in: app)
        var targetIDs = Set<String>()
        for friend in [owner, peer] {
            let invitations = try await friendInbox(friend)
            XCTAssertEqual(invitations.count, 1)
            XCTAssertEqual(invitations.first?["sender"] as? String, "Nao")
            targetIDs.insert(try XCTUnwrap(invitations.first?["id"] as? String))
        }
        XCTAssertEqual(targetIDs.count, 1)
        let newID = UUID().uuidString
        let another: [String: Any] = ["action": "create", "id": newID, "title": "Coffee", "name": "Kai",
                                      "date": Int(Date.now.timeIntervalSince1970), "dayZone": "Asia/Tokyo",
                                      "friends": [["uid": me, "sourceID": id]]]
        _ = try await post(api, another, bearer: owner)
        tap("diary.home", in: app)
        let accept = "inbox.accept." + newID
        XCTAssertTrue(app.buttons[accept].waitForExistence(timeout: 12))
        snapshot("aimasho-group-inbox-ja", in: app)
        tap(accept, in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 10))
        let joined = try await post(api, ["action": "read", "id": newID], bearer: owner)
        let names = try XCTUnwrap(joined["members"] as? [[String: String]])
        XCTAssertEqual(names.compactMap { $0["name"] }, ["Kai", "Nao"])
    }

    @MainActor
    func testGuestJoinsByHTTPSAndOnlyOwnerAppearsInNewDiary() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        // A separate client issues the ticket. The app starts with no credentials.
        let auth = try await post("9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key",
                                  ["returnSecureToken": true])
        let owner = try XCTUnwrap(auth["idToken"] as? String)
        let api = "5001/demo-aimasho-e2e/asia-northeast1/sharedDiary"
        let id = UUID().uuidString
        _ = try await post(api, ["action": "create", "id": id, "title": "Weekend", "name": "Kai",
                                 "date": Int(Date.now.timeIntervalSince1970), "dayZone": "Asia/Tokyo"], bearer: owner)
        _ = try await post(api, ["action": "setAvatar", "avatar": ["preset": "sticker-sun"]], bearer: owner)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        _ = try await post(api, ["action": "add", "id": id, "photoID": UUID().uuidString,
                                "minute": 765, "jpeg": image.base64EncodedString()], bearer: owner)
        let ticket = try await post(api, ["action": "invite", "id": id], bearer: owner)
        let code = try XCTUnwrap(ticket["token"] as? String)
        let link = try XCTUnwrap(URL(string: "https://aimasho-invite.web.app/join#" + code + ".aBcd1234"))
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.open(link)
        acceptRequiredConsent(in: app)
        let preview = app.staticTexts["sharing.previewTitle"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(preview.label, "Weekend")
        XCTAssertFalse(app.buttons["sharing.join"].isEnabled)
        let name = app.textFields["sharing.name"]
        name.tap()
        name.typeText("Nao\n")
        tap("sharing.join", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 8))
        tap("diary.photo.12:45", in: app)
        let ownerOnly = app.staticTexts["日時や場所を変更したり写真を削除したりできるのは投稿した人だけです。"]
        XCTAssertTrue(ownerOnly.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photo.delete"].exists)
        tap("detail.close", in: app)
        tap("diary.page.delete", in: app)
        let protected = app.alerts.firstMatch
        XCTAssertTrue(protected.waitForExistence(timeout: 5))
        XCTAssertFalse(protected.buttons["diary.page.confirm"].exists)
        protected.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(app.buttons["diary.photo.12:45"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["diary.albumSettings"].label, "日記の設定")
        tap("diary.albumSettings", in: app)
        XCTAssertTrue(app.textFields["library.title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["library.title"].isEnabled)
        XCTAssertFalse(app.buttons["album.delete"].exists)
        XCTAssertFalse(app.buttons["library.save"].exists)
        tap("album.cancel", in: app)
        XCTAssertTrue(app.buttons["diary.shared"].waitForExistence(timeout: 5))
        tap("diary.home", in: app)
        tap("home.albumSettings.0", in: app)
        let locked = app.textFields["library.title"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        XCTAssertFalse(locked.isEnabled)
        XCTAssertFalse(app.buttons["album.delete"].exists)
        XCTAssertFalse(app.buttons["library.save"].exists)
        snapshot("aimasho-album-member-ja", in: app)
        tap("album.cancel", in: app)
        tap("home.new", in: app)
        tap("editor.inviteFriend", in: app)
        tap("sharing.chooseFriends", in: app)
        let friends = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sharing.friend.'"))
        XCTAssertTrue(friends.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(friends.count, 1)
        XCTAssertEqual(friends.firstMatch.label, "Kai")
        snapshot("aimasho-joined-ja", in: app)
        tap("sharing.cancelFriends", in: app)
        tap("sharing.close", in: app)
        tap("home.cancelNew", in: app)
        tap("home.settings", in: app)
        let list = app.buttons["settings.friends"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(list.label, "友達一覧")
        XCTAssertEqual(list.value as? String, "1人")
        snapshot("aimasho-settings-friends-ja", in: app)
        tap("settings.friends", in: app)
        let entries = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.member.'"))
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.firstMatch.label, "Kai")
        snapshot("aimasho-friends-list-ja", in: app)
        let saved = try await post(api, ["action": "read", "id": id], bearer: owner)
        let members = try XCTUnwrap(saved["members"] as? [[String: Any]])
        XCTAssertEqual(members.compactMap { $0["name"] as? String }, ["Kai", "Nao"])
        XCTAssertEqual(Set(members.compactMap { $0["uid"] as? String }).count, 2)
    }

    @MainActor
    func testSharedDiaryKeepsBottomRowClearOfPageActions() {
        let app = launch(withParticipants: true, language: "ja")
        tap("home.recent.0", in: app)
        let paper = app.buttons["diary.paper"]
        let add = app.buttons["diary.add"]
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        let diary = app.scrollViews.containing(.button, identifier: "diary.add").firstMatch
        XCTAssertTrue(diary.exists)
        diary.swipeUp()
        snapshot("diaryroll-footer-shared-ja", in: app)
        XCTAssertTrue(paper.isHittable)
        XCTAssertTrue(add.isHittable)
        XCTAssertGreaterThanOrEqual(paper.frame.height, 44)
        XCTAssertLessThanOrEqual(add.frame.maxY, diary.frame.maxY)
        XCTAssertEqual(diary.frame.maxY, paper.frame.minY, accuracy: 1,
                       "The diary should extend to the paper button’s touch area.")
    }

    @MainActor
    func testPageDeleteStaysVisibleOnFullJapanesePage() {
        let app = launch(language: "ja")
        tap("home.import", in: app)
        for batch in 0..<2 {
            if batch > 0 { tap("diary.add", in: app) }
            tap("photo.sample.crossing", in: app)
            tap("photo.sample.window", in: app)
            tap("photo.add", in: app)
            XCTAssertTrue(app.buttons["diary.hour.10"].waitForExistence(timeout: 6))
        }
        let remove = app.buttons["diary.page.delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        XCTAssertEqual(remove.label, "ページを削除")
        snapshot("aimasho-page-visible-ja", in: app)
        XCTAssertTrue(remove.isHittable, "A full page must have a visible delete button before scrolling.")
        XCTAssertGreaterThanOrEqual(remove.frame.height, 44)
        XCTAssertLessThanOrEqual(remove.frame.maxY, app.frame.maxY)
        let initialY = remove.frame.midY
        // A quick swipe on the photo should scroll to the last row without lifting it.
        app.buttons.matching(identifier: "diary.photo.10:18").firstMatch.swipeUp()
        snapshot("diaryroll-footer-full-ja", in: app)
        XCTAssertTrue(remove.isHittable)
        XCTAssertEqual(remove.frame.midY, initialY, accuracy: 2)
        XCTAssertTrue(app.buttons["diary.add"].isHittable)
        XCTAssertLessThanOrEqual(app.buttons["diary.add"].frame.maxY, remove.frame.minY)
        remove.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        snapshot("aimasho-page-alert-ja", in: app)
        alert.buttons["diary.page.cancel"].firstMatch.tap()
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:18").count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:22").count, 2)
    }

    @MainActor
    func testDeletePagePreservesOtherHourAndEmptyBookUntilConfirmed() {
        let app = launch()
        tap("home.import", in: app)
        for sample in ["crossing", "window", "soda"] { tap("photo.sample." + sample, in: app) }
        tap("photo.add", in: app)
        tap("diary.hour.10", in: app)
        tap("diary.page.delete", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        snapshot("aimasho-page-confirm-ko", in: app)
        alert.buttons["diary.page.cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 5))
        tap("diary.page.delete", in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["diary.page.confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.hour.10"].exists)
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.hour.10"].exists)
        tap("diary.page.delete", in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["diary.page.confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["diary.empty.delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.page.delete"].exists)
        tap("diary.empty.delete", in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["diary.delete.confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDeleteFirstOfTwoPagesAtTheSameHour() {
        let app = launch()
        tap("home.import", in: app)
        for batch in 0..<3 {
            if batch > 0 { tap("diary.add", in: app) }
            tap("photo.sample.crossing", in: app)
            tap("photo.sample.window", in: app)
            tap("photo.add", in: app)
            XCTAssertTrue(app.buttons["diary.hour.10"].waitForExistence(timeout: 6))
        }
        tap("diary.hour.10", in: app)
        XCTAssertTrue(app.buttons["diary.page.next"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:18").count, 3)
        tap("diary.page.delete", in: app)
        let confirm = app.alerts.firstMatch.buttons["diary.page.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["diary.page.next"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:18").count, 0)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:22").count, 2)
    }

    @MainActor
    func testPhotoPlaceLookupOnFixtureSimulator() throws {
        #if targetEnvironment(simulator)
        // Opt in only on a disposable simulator with a synthetic geotagged JPEG as its latest photo.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_GPS_FIXTURE"] == "1")
        let app = launch(language: "en")
        tap("home.import", in: app)
        tap("photo.picker", in: app)
        let first = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let frame = first.frame
        XCTAssertTrue(app.frame.contains(frame))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        let confirm = app.buttons["Add"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()
        let lookup = app.buttons["photo.place.lookup"]
        XCTAssertTrue(lookup.waitForExistence(timeout: 10))
        let place = app.buttons["photo.place"]
        XCTAssertEqual(place.value as? String, "Optional")
        snapshot("places-gps-before-en", in: app)
        lookup.tap()
        let filled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@ AND value != nil", "Optional"), object: place)
        let result = XCTWaiter.wait(for: [filled], timeout: 20)
        snapshot("places-gps-result-en", in: app)
        XCTAssertEqual(result, .completed)
        let name = try XCTUnwrap(place.value as? String)
        XCTAssertFalse(name.isEmpty)
        tap("photo.add", in: app)
        tap("diary.page.place", in: app)
        let choice = app.buttons["place.photo.0"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertTrue(choice.label.contains(name))
        #endif
    }

    @MainActor
    func testPhotoPlaceCanBeCopiedToPageAndClearedIndependently() {
        let app = launch(language: "ja")
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        XCTAssertFalse(app.buttons["photo.place.lookup"].exists)
        tap("photo.place", in: app)
        let field = app.textFields["place.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Kamakura")
        tap("place.done", in: app)
        XCTAssertEqual(app.buttons["photo.place"].value as? String, "Kamakura")
        snapshot("places-import-ja", in: app)
        tap("photo.add", in: app)
        let page = app.buttons["diary.page.place"]
        XCTAssertTrue(page.waitForExistence(timeout: 6))
        tap("diary.page.place", in: app)
        XCTAssertTrue(app.buttons["place.photo.0"].waitForExistence(timeout: 5))
        snapshot("places-suggest-ja", in: app)
        tap("place.photo.0", in: app)
        tap("place.done", in: app)
        XCTAssertEqual(page.value as? String, "Kamakura")
        XCTAssertFalse(app.staticTexts["diary.place"].exists)
        snapshot("places-page-ja", in: app)
        tap("diary.photo.10:18", in: app)
        let detail = app.buttons["detail.place"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.value as? String, "Kamakura")
        snapshot("places-detail-ja", in: app)
        tap("detail.place", in: app)
        tap("place.remove", in: app)
        XCTAssertEqual(detail.value as? String, "任意")
        tap("detail.close", in: app)
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.value as? String, "Kamakura")
        tap("diary.page.place", in: app)
        XCTAssertFalse(app.buttons["place.photo.0"].exists)
        tap("place.remove", in: app)
        XCTAssertEqual(page.value as? String, "場所を追加")
    }

    @MainActor
    func testPlaceSurvivesCreationSearchAndRemoval() {
        let app = launch(language: "ja")
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Weekend\n")
        tap("library.place", in: app)
        let field = app.textFields["place.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Kamakura")
        XCTAssertTrue(app.buttons["place.search"].isEnabled)
        snapshot("place-picker-ja", in: app)
        tap("place.done", in: app)
        XCTAssertEqual(app.buttons["library.place"].value as? String, "Kamakura")
        snapshot("place-draft-ja", in: app)
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        let pin = app.staticTexts["diary.place"]
        XCTAssertTrue(pin.waitForExistence(timeout: 6))
        XCTAssertEqual(pin.label, "Kamakura")
        snapshot("place-page-ja", in: app)
        tap("diary.home", in: app)
        let card = app.buttons["home.recent.0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("Kamakura"))
        tap("home.library", in: app)
        let query = app.textFields["library.search"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("kamakura\n")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.book.'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Kamakura"))
        snapshot("place-search-ja", in: app)
        tap("library.close", in: app)
        tap("home.albumSettings.0", in: app)
        tap("library.place", in: app)
        tap("place.remove", in: app)
        tap("library.save", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(card.label.contains("Kamakura"))
        tap("home.recent.0", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        XCTAssertFalse(pin.exists)
    }

    @MainActor
    func testMovePhotoToDifferentDayKeepsSameHourPagesSeparate() {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.sample.window", in: app)
        tap("photo.add", in: app)
        tap("diary.photo.10:22", in: app)
        let picker = app.datePickers["photo.day"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let today = Calendar.current.component(.day, from: .now)
        let delta = today == 1 ? 1 : -1
        let target = today + delta
        picker.buttons.firstMatch.tap()
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label == %@",
                                                  "\(target)일", "\(target)日", "\(target)")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        if day.exists && day.isHittable { app.navigationBars.firstMatch.tap() }
        tap("photo.retime", in: app)
        let moved = app.buttons["diary.hour.\(10 + 24 * delta)"]
        XCTAssertTrue(moved.waitForExistence(timeout: 5))
        XCTAssertTrue(moved.isSelected)
        XCTAssertTrue(app.buttons["diary.photo.10:22"].exists)
        XCTAssertFalse(app.buttons["diary.photo.10:18"].exists)
        snapshot("diaryroll-separate-days", in: app)
        tap("diary.hour.10", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["diary.photo.10:22"].exists)
    }

    @MainActor
    func testAlbumDateChangeUpdatesCoverAndKeepsPhotoMinute() {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        tap("diary.home", in: app)
        let cover = app.buttons["home.recent.0"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let oldLabel = cover.label
        tap("home.albumSettings.0", in: app)
        let picker = app.datePickers["library.date"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let target = Calendar.current.component(.day, from: .now) == 16 ? 17 : 16
        picker.buttons.firstMatch.tap()
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label == %@",
                                                  "\(target)일", "\(target)日", "\(target)")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        snapshot("aimasho-album-date-ko", in: app)
        day.tap()
        if day.exists && day.isHittable {
            app.navigationBars.firstMatch.tap()
        }
        tap("library.save", in: app)
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertNotEqual(cover.label, oldLabel)
        XCTAssertTrue(cover.label.contains("\(target)"))
        cover.tap()
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAlbumSettingsOnHomeAndLibraryPreservePhotosAndConfirmDeletion() {
        let app = launch()
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Beach\n")
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        tap("diary.home", in: app)
        tap("home.albumSettings.0", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Beach")
        XCTAssertTrue(app.datePickers["library.date"].exists)
        snapshot("aimasho-album-settings-ko", in: app)
        title.tap()
        title.typeText(" day\n")
        tap("library.save", in: app)
        let recent = app.buttons["home.recent.0"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        XCTAssertTrue(recent.label.contains("Beach day"))
        recent.tap()
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.menu"].exists)
        XCTAssertFalse(app.buttons["diary.companions"].exists)
        XCTAssertEqual(app.buttons["diary.albumSettings"].label, "다이어리 설정")
        tap("diary.albumSettings", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["다이어리 설정"].exists)
        XCTAssertEqual(title.value as? String, "Beach day")
        tap("album.cancel", in: app)
        tap("diary.library", in: app)
        let gear = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.albumSettings.'")).firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        for choice in ["diary.delete.cancel", "diary.delete.confirm"] {
            tap("album.delete", in: app)
            let button = app.alerts.firstMatch.buttons[choice].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        XCTAssertTrue(app.buttons["library.close"].waitForExistence(timeout: 6))
        XCTAssertFalse(gear.exists)
        tap("library.close", in: app)
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDeleteOnePrivateDiaryFromHomeWithConfirmation() {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        tap("diary.home", in: app)
        let book = app.buttons["home.recent.0"]
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        for choice in ["diary.delete.cancel", "diary.delete.confirm"] {
            book.press(forDuration: 1.1)
            let menu = app.buttons.matching(NSPredicate(format: "identifier == 'home.delete' OR label == '일기 전체 삭제'")).firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            menu.tap()
            let button = app.alerts.firstMatch.buttons[choice].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        XCTAssertTrue(app.buttons["home.first"].waitForExistence(timeout: 5))
        XCTAssertFalse(book.exists)
    }

    @MainActor
    func testLongPressDragSwapsPhotosWithoutTurningPageAndPersists() {
        let app = launch()
        tap("home.import", in: app)
        for sample in ["crossing", "window", "soda"] { tap("photo.sample." + sample, in: app) }
        tap("photo.add", in: app)
        tap("diary.hour.10", in: app)
        let early = app.buttons["diary.photo.10:18"]
        let late = app.buttons["diary.photo.10:22"]
        XCTAssertTrue(early.waitForExistence(timeout: 5))
        XCTAssertLessThan(early.frame.midX, late.frame.midX)
        tap("diary.star.10:18", in: app)
        snapshot("aimasho-sort-before-ko", in: app)
        // Drag in the direction that would advance to the next hour on a quick swipe.
        late.press(forDuration: 0.8, thenDragTo: early)
        XCTAssertTrue(early.exists && late.exists)
        XCTAssertGreaterThan(early.frame.midX, late.frame.midX)
        XCTAssertTrue(app.buttons["diary.star.10:18"].isSelected)
        snapshot("aimasho-sort-after-ko", in: app)
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        tap("diary.hour.10", in: app)
        XCTAssertGreaterThan(early.frame.midX, late.frame.midX)
        let start = early.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: -120, dy: -180)))
        XCTAssertGreaterThan(early.frame.midX, late.frame.midX)
        early.swipeLeft()
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testDragPhotoIntoWideSlotThenSwapFromMenu() throws {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.sample.window", in: app)
        tap("photo.add", in: app)
        tap("diary.add", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        let late = app.buttons["diary.photo.10:22"]
        XCTAssertTrue(late.waitForExistence(timeout: 6))
        let early = app.buttons.matching(identifier: "diary.photo.10:18").allElementsBoundByIndex
        XCTAssertEqual(early.count, 2)
        // Both fixtures are square. They keep their aspect ratio even in the top slot.
        let panorama = try XCTUnwrap(early.min { $0.frame.midY < $1.frame.midY })
        let destination = panorama.frame
        let original = late.frame
        XCTAssertGreaterThan(original.midY, destination.midY)
        late.press(forDuration: 0.6, thenDragTo: panorama)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { element, _ in
            guard let photo = element as? XCUIElement, photo.exists else { return false }
            let frame = photo.frame
            return abs(frame.midX - destination.midX) <= 2 && abs(frame.midY - destination.midY) <= 2
        }, object: late)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 3), .completed)
        XCTAssertEqual(late.frame.width, destination.width, accuracy: 2)
        snapshot("aimasho-sort-wide-ko", in: app)
        late.press(forDuration: 1.1)
        let exchange = app.buttons["뒤 사진과 자리 바꾸기"].firstMatch
        XCTAssertTrue(exchange.waitForExistence(timeout: 4))
        snapshot("aimasho-sort-menu-ko", in: app)
        exchange.tap()
        XCTAssertTrue(exchange.waitForNonExistence(timeout: 4))
        snapshot("aimasho-sort-compact-ko", in: app)
        XCTAssertGreaterThan(late.frame.midY, destination.midY)
        XCTAssertLessThan(late.frame.midX, destination.midX)
        XCTAssertEqual(late.frame.width, original.width, accuracy: 10)
        late.press(forDuration: 0.7)
        let delete = app.buttons.matching(NSPredicate(format: "identifier == 'diary.photo.delete' OR label == '사진 삭제'")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        alert.buttons["photo.delete.cancel"].firstMatch.tap()
        XCTAssertTrue(late.exists)
    }

    @MainActor
    func testDeletePhotoWithConfirmationFromDetailAndLongPress() {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.sample.window", in: app)
        tap("photo.add", in: app)
        let first = app.buttons["diary.photo.10:18"]
        let second = app.buttons["diary.photo.10:22"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(second.exists)
        first.tap()
        XCTAssertTrue(app.buttons["photo.delete"].waitForExistence(timeout: 5))
        snapshot("aimasho-photo-detail-ko", in: app)
        tap("photo.delete", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["photo.delete.cancel"].firstMatch.tap()
        tap("photo.delete", in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["photo.delete.confirm"].firstMatch.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertFalse(first.exists)
        second.press(forDuration: 1.1)
        let menu = app.buttons.matching(NSPredicate(format: "identifier == 'diary.photo.delete' OR label == '사진 삭제'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        snapshot("aimasho-photo-confirmation-ko", in: app)
        alert.buttons["photo.delete.confirm"].firstMatch.tap()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["diary.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPlaceNoteOnFourPhotoPageAndReopen() {
        let app = launch()
        tap("home.import", in: app)
        for _ in 0..<2 {
            tap("photo.sample.crossing", in: app)
            tap("photo.sample.window", in: app)
            tap("photo.add", in: app)
            XCTAssertTrue(app.buttons["diary.photo.10:18"].firstMatch.waitForExistence(timeout: 6))
            if app.buttons.matching(identifier: "diary.photo.10:18").count == 1 { tap("diary.add", in: app) }
        }
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:18").count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.photo.10:22").count, 2)
        XCTAssertFalse(app.buttons["diary.page.next"].exists)
        tap("diary.notes", in: app)
        let field = app.descendants(matching: .any)["note.body"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Coffee break")
        tap("note.submit", in: app)
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'diary.note.' AND identifier != 'diary.note.add'")
        let note = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        let oldValue = note.value as? String
        let start = note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.25, thenDragTo: start.withOffset(CGVector(dx: -35, dy: -144)))
        let moved = note.value as? String
        XCTAssertNotEqual(moved, oldValue)
        snapshot("aimasho-four-photos", in: app)
        tap("diary.home", in: app)
        tap("home.recent.0", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        XCTAssertEqual(note.value as? String, moved)
        note.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Coffee break")
    }

    @MainActor
    func testSwipeFromHeadingInBothDirectionsRespectsPageEdgesAndEditing() {
        let app = openSample()
        let first = app.buttons["diary.photo.10:18"]
        let next = app.buttons["diary.photo.12:40"]
        let heading = app.buttons["바다가 보이는 자리"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let initialX = first.frame.midX
        heading.swipeRight()
        XCTAssertTrue(first.exists)
        let start = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -36, dy: 2)),
                    withVelocity: 150, thenHoldForDuration: 0.3)
        // A short drag springs back after release. Check the resting position
        // rather than sampling the animation's first accessibility frame.
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { item, _ in
            guard let photo = item as? XCUIElement, photo.exists else { return false }
            return abs(photo.frame.midX - initialX) <= 2
        }, object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 2), .completed)
        XCTAssertEqual(first.frame.midX, initialX, accuracy: 2)
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -150, dy: 3)),
                    withVelocity: 250, thenHoldForDuration: 0.6)
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        XCTAssertFalse(first.exists)
        tap("diary.stickers", in: app)
        next.swipeRight()
        XCTAssertTrue(next.exists)
        tap("sticker.done", in: app)
        next.swipeRight()
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertFalse(next.exists)
        XCTAssertTrue(app.buttons["diary.hour.10"].isSelected)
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
    func testCropOnePhotoInBatchAndCancelSecondEdit() {
        let app = launch(language: "ja")
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.sample.window", in: app)
        let choices = app.buttons.matching(identifier: "photo.crop")
        XCTAssertEqual(choices.count, 2)
        tap("photo.crop", in: app)
        tap("crop.portrait", in: app)
        let zoom = app.sliders["crop.zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 6))
        zoom.adjust(toNormalizedSliderPosition: 0.25)
        let canvas = app.otherElements["crop.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvas.swipeLeft()
        snapshot("aimasho-crop-diary-ja", in: app)
        tap("crop.apply", in: app)
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(choices.firstMatch.value as? String, "編集済み")
        XCTAssertEqual(choices.element(boundBy: 1).value as? String, "オリジナル")
        tap("photo.crop", in: app)
        XCTAssertTrue(app.buttons["crop.portrait"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["crop.portrait"].isSelected)
        tap("crop.reset", in: app)
        tap("crop.cancel", in: app)
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(choices.firstMatch.value as? String, "編集済み")
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:22"].waitForExistence(timeout: 6))
        tap("diary.photo.10:18", in: app)
        XCTAssertTrue(app.buttons["photo.share"].waitForExistence(timeout: 6))
        snapshot("aimasho-crop-saved-ja", in: app)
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
    func testPinnedGroupShortcutUsesJoinedMembersAndCountsDiaries() {
        let app = launch(withParticipants: true)
        let group = app.buttons["home.group.4-5"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["home.group.4"].label, "Ren")
        XCTAssertEqual(app.buttons["home.group.5"].label, "Yui")
        XCTAssertFalse(app.buttons["home.group.1"].exists)
        tap("home.group.4-5", in: app)
        tap("library.pin", in: app)
        XCTAssertTrue(app.buttons["library.unpin"].waitForExistence(timeout: 5))
        snapshot("aimasho-group", in: app)

        XCTAssertTrue(app.buttons["library.sharing"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["library.sharing"].label, "새 일기 만들고 초대")
        XCTAssertFalse(app.buttons["library.new"].exists)
        tap("library.close", in: app)
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertTrue((group.value as? String)?.contains("1") == true)
        snapshot("aimasho-friends", in: app)
    }

    @MainActor
    func testFriendsListOpensTheSelectedFriendsAlbum() {
        let app = launch(withParticipants: true)
        tap("home.settings", in: app)
        let list = app.buttons["settings.friends"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(list.label, "친구 목록")
        XCTAssertEqual(list.value as? String, "2명")
        tap("settings.friends", in: app)
        let first = app.buttons["settings.member.4"]
        let second = app.buttons["settings.member.5"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Ren")
        XCTAssertEqual(second.label, "Yui")
        XCTAssertFalse(app.textFields["settings.friendName"].exists)
        snapshot("aimasho-friends-list-ko", in: app)
        tap("settings.member.5", in: app)
        let selection = app.buttons["library.people"]
        XCTAssertTrue(selection.waitForExistence(timeout: 6))
        XCTAssertEqual(selection.value as? String, "Yui")
        XCTAssertTrue(app.buttons["library.pin"].exists)
    }

    @MainActor
    func testEmptyFriendsListOffersInvitationAndExcludesSamples() {
        let app = launch(withSamples: true)
        tap("home.settings", in: app)
        tap("settings.friends", in: app)
        XCTAssertTrue(app.staticTexts["friends.empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.member.'")).count, 0)
        snapshot("aimasho-friends-empty-ko", in: app)
        tap("friends.invite", in: app)
        XCTAssertTrue(app.textFields["sharing.title"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testSettingsEditsOnlyMyNameAndInvitesActualUsers() {
        let app = launch(withParticipants: true)
        tap("home.settings", in: app)
        let name = app.textFields["settings.myName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["settings.addFriend"].exists)
        XCTAssertFalse(app.buttons["settings.friend.4"].exists)
        XCTAssertFalse(app.textFields["settings.friendName"].exists)
        enterFriendTestName("Sung", in: name, app: app)
        tap("settings.done", in: app)
        tap("home.settings", in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Sung")
        snapshot("aimasho-participants", in: app)
        tap("settings.inviteFriend", in: app)
        let ownName = app.textFields["sharing.name"]
        XCTAssertTrue(ownName.waitForExistence(timeout: 5))
        XCTAssertEqual(ownName.value as? String, "Sung")
        XCTAssertTrue(app.textFields["sharing.title"].exists)

        let ren = app.buttons["sharing.friend.4"]
        let yui = app.buttons["sharing.friend.5"]
        let recipients = app.staticTexts["sharing.recipients"]
        tap("sharing.chooseFriends", in: app)
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        XCTAssertTrue(ren.label.contains("Ren"))
        XCTAssertTrue(yui.label.contains("Yui"))
        XCTAssertFalse(app.buttons["sharing.friend.0"].exists)
        XCTAssertFalse(ren.isSelected)
        XCTAssertFalse(yui.isSelected)
        tap("sharing.friend.4", in: app)
        tap("sharing.friend.5", in: app)
        XCTAssertTrue(ren.isSelected)
        XCTAssertTrue(yui.isSelected)
        tap("sharing.confirmFriends", in: app)
        XCTAssertTrue(recipients.waitForExistence(timeout: 5))
        XCTAssertTrue(recipients.label.contains("Ren"))
        XCTAssertTrue(recipients.label.contains("Yui"))

        tap("sharing.chooseFriends", in: app)
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        XCTAssertTrue(ren.isSelected)
        XCTAssertTrue(yui.isSelected)
        tap("sharing.friend.4", in: app)
        XCTAssertFalse(ren.isSelected)
        tap("sharing.confirmFriends", in: app)
        XCTAssertTrue(ren.waitForNonExistence(timeout: 5))
        XCTAssertFalse(recipients.label.contains("Ren"))
        XCTAssertTrue(recipients.label.contains("Yui"))

        // Cancelling the picker leaves the last confirmed audience intact.
        tap("sharing.chooseFriends", in: app)
        tap("sharing.friend.4", in: app)
        XCTAssertTrue(ren.isSelected)
        tap("sharing.cancelFriends", in: app)
        XCTAssertTrue(ren.waitForNonExistence(timeout: 5))
        XCTAssertFalse(recipients.label.contains("Ren"))
        XCTAssertTrue(recipients.label.contains("Yui"))
    }

    @MainActor
    func testExistingDiaryInviteKeepsItsPhotoAndDoesNotCreateAnotherBook() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        tap("diary.shared", in: app)
        acceptRequiredConsent(in: app)
        XCTAssertTrue(app.staticTexts["sharing.existingNotice"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["sharing.share"].exists)
        let name = app.textFields["sharing.name"]
        name.tap()
        name.typeText("Nao\n")
        tap("sharing.inviteExisting", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 15))
        tap("sharing.open", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        tap("diary.home", in: app)
        XCTAssertTrue(app.buttons["home.recent.0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.recent.1"].exists)
        tap("home.recent.0", in: app)
        tap("diary.shared", in: app)
        XCTAssertTrue(app.buttons["sharing.share"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["sharing.inviteExisting"].exists)
    }

    @MainActor
    func testCancelInviteKeepsTheSameDiaryAndPhoto() {
        let app = launch(language: "en")
        tap("home.import", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        for inSettings in [false, true] {
            if inSettings {
                tap("diary.albumSettings", in: app)
                tap("editor.inviteFriend", in: app)
            } else {
                tap("diary.shared", in: app)
            }
            XCTAssertTrue(app.staticTexts["sharing.existingTitle"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["sharing.existingNotice"].exists)
            XCTAssertTrue(app.buttons["sharing.inviteExisting"].exists)
            XCTAssertFalse(app.buttons["sharing.create"].exists)
            XCTAssertFalse(app.textFields["sharing.title"].exists)
            tap("sharing.close", in: app)
            if inSettings { tap("album.cancel", in: app) }
            XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["diary.shared"].label.contains("Only you"))
        }
        tap("diary.home", in: app)
        XCTAssertTrue(app.buttons["home.recent.0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.recent.1"].exists)
    }

    @MainActor
    func testNewDiaryInviteKeepsDraft() {
        let app = launch()
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["editor.addFriend"].exists)
        let tags = NSPredicate(format: "identifier BEGINSWITH 'editor.person.'")
        XCTAssertEqual(app.buttons.matching(tags).count, 0)
        title.tap()
        title.typeText("Seaside\n")
        tap("library.place", in: app)
        let field = app.textFields["place.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Busan")
        tap("place.done", in: app)
        tap("editor.inviteFriend", in: app)
        let sharedTitle = app.textFields["sharing.title"]
        XCTAssertTrue(sharedTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(sharedTitle.value as? String, "Seaside")
        XCTAssertEqual(app.buttons["sharing.place"].value as? String, "Busan")
        tap("sharing.place", in: app)
        tap("place.clear", in: app)
        tap("place.cancel", in: app)
        XCTAssertEqual(app.buttons["sharing.place"].value as? String, "Busan")
        snapshot("place-sharing-ko", in: app)
        XCTAssertTrue(app.textFields["sharing.name"].exists)
        tap("sharing.close", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Seaside")
        XCTAssertEqual(app.buttons["library.place"].value as? String, "Busan")
        XCTAssertTrue(app.buttons["library.create"].isEnabled)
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
