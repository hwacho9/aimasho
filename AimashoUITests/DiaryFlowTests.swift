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
    func testCreateSharedDiaryAndIssueQRWithEmulator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestDiary", "-diary.language", "ko"]
        app.launchEnvironment["AIMASHO_EMULATOR_HOST"] = "127.0.0.1"
        app.launch()
        tap("home.sharing", in: app)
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
    func testPinnedGroupShortcutPrefillsCompanionsAndCountsDiaries() {
        let app = launch()
        tap("home.new", in: app)
        let title = app.textFields["library.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Seaside")
        tap("editor.person.1", in: app)
        tap("editor.person.2", in: app)
        tap("library.create", in: app)
        tap("photo.sample.soda", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:40"].waitForExistence(timeout: 6))
        tap("diary.home", in: app)

        XCTAssertTrue(app.buttons["home.group.1"].waitForExistence(timeout: 5))
        tap("home.group.1-2", in: app)
        tap("library.pin", in: app)
        XCTAssertTrue(app.buttons["library.unpin"].waitForExistence(timeout: 5))
        snapshot("aimasho-group", in: app)

        tap("library.new", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["editor.person.1"].isSelected)
        XCTAssertTrue(app.buttons["editor.person.2"].isSelected)
        title.tap()
        title.typeText("Weekend")
        tap("library.create", in: app)
        tap("photo.sample.crossing", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.10:18"].waitForExistence(timeout: 6))
        tap("diary.home", in: app)

        let group = app.buttons["home.group.1-2"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertTrue((group.value as? String)?.contains("2") == true)
        snapshot("aimasho-friends", in: app)
    }

    @MainActor
    func testTagAnExistingDiaryWithANewLocalFriend() {
        let app = launch()
        tap("home.import", in: app)
        tap("photo.sample.pudding", in: app)
        tap("photo.add", in: app)
        XCTAssertTrue(app.buttons["diary.photo.12:42"].waitForExistence(timeout: 6))
        tap("diary.companions", in: app)
        tap("editor.addFriend", in: app)
        let dialog = app.alerts.firstMatch
        let field = dialog.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Ren")
        dialog.buttons["추가"].tap()
        let ren = app.buttons["editor.person.4"]
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        XCTAssertTrue(ren.isSelected)
        tap("library.save", in: app)
        tap("diary.home", in: app)
        let shortcut = app.buttons["home.group.4"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        XCTAssertEqual(shortcut.label, "Ren")
        tap("home.group.4", in: app)
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.book.'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.tap()
        XCTAssertTrue(app.buttons["diary.photo.12:42"].waitForExistence(timeout: 6))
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
