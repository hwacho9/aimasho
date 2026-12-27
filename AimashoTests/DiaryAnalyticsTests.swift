import XCTest
@testable import Aimasho

final class DiaryAnalyticsTests: XCTestCase {
    func testEventsAllowOnlyFixedNamesAndCategories() {
        let events: [(DiaryEvent, String, [String: String])] = [
            (.diaryCreated(shared: true, hasPlace: false), "diary_created", ["diary_type": "shared", "has_place": "no"]),
            (.diaryCreated(shared: false, hasPlace: true), "diary_created", ["diary_type": "personal", "has_place": "yes"]),
            (.diaryJoined, "diary_joined", [:]),
            (.inviteCreated, "diary_invite_created", [:]),
            (.photoAdded(shared: false), "diary_photo_added", ["diary_type": "personal"]),
            (.noteAdded(shared: true), "diary_note_added", ["diary_type": "shared"]),
            (.stickerAdded(shared: false), "diary_sticker_added", ["diary_type": "personal"]),
            (.placeChanged(shared: true, hasPlace: false), "diary_place_changed", ["diary_type": "shared", "has_place": "no"])
        ]
        for (event, name, parameters) in events {
            XCTAssertEqual(event.name, name)
            XCTAssertEqual(event.parameters, parameters)
        }
    }

    func testScreensAndActionsUseStableReportingKeys() {
        let actions = UsageAction.allCases.map { DiaryEvent.action($0).name }
        XCTAssertEqual(Set(actions).count, UsageAction.allCases.count)
        XCTAssertLessThan(actions.count + 7, 500)
        for key in actions {
            XCTAssertNotNil(key.wholeMatch(of: #/ui_[a-z][a-z0-9_]{0,36}/#), key)
        }
        for screen in DiaryScreen.allCases {
            XCTAssertNotNil(screen.rawValue.wholeMatch(of: #/[a-z][a-z0-9_]{0,39}/#))
            let hit = DiaryHit(event: .screenView(screen, previous: .home), screen: screen)
            XCTAssertEqual(hit.event.name, "screen_view")
            XCTAssertEqual(hit.parameters, ["screen_name": screen.rawValue, "screen_class": screen.rawValue,
                                            "app_screen": screen.rawValue, "previous_screen": "home"])
        }
        XCTAssertEqual(DiaryHit(event: .action(.photoCropApply), screen: .photoCrop).parameters, ["app_screen": "photo_crop"])
    }

    @MainActor
    func testConsentReportsOnlyVisibleScreenAndNeverReplaysActivity() async throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var hits: [DiaryHit] = []
        let analytics = DiaryAnalytics(preferences: defaults, client: .init(setCollection: { _ in }, send: { hits.append($0) }))
        let root = UUID(), panel = UUID()
        analytics.appear(.welcome, id: root)
        analytics.action(.welcomeGuest)
        analytics.change(.home, id: root)
        analytics.appear(.settings, id: panel)
        XCTAssertTrue(hits.isEmpty)
        analytics.setEnabled(true)
        XCTAssertEqual(hits.map(\.event), [.screenView(.settings, previous: nil)])
        XCTAssertNil(hits.first?.parameters["previous_screen"])
        analytics.disappear(id: panel)
        analytics.setEnabled(false)
        analytics.action(.homeLibrary)
        analytics.appear(.library, id: panel)
        await Task.yield()
        XCTAssertEqual(hits.count, 1)
        analytics.setEnabled(true)
        analytics.action(.librarySearch)
        XCTAssertEqual(hits.map(\.event), [.screenView(.settings, previous: nil), .screenView(.library, previous: nil),
                                          .action(.librarySearch)])
        XCTAssertEqual(hits.last?.parameters, ["app_screen": "library"])
    }

    @MainActor
    func testNestedSheetsRedrawsModeChangesAndReturns() throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var hits: [DiaryHit] = []
        let analytics = DiaryAnalytics(preferences: defaults, client: .init(setCollection: { _ in }, send: { hits.append($0) }))
        let root = UUID(), library = UUID(), editor = UUID()
        analytics.appear(.home, id: root)
        analytics.setEnabled(true)
        analytics.appear(.home, id: root)
        analytics.action(.homeLibrary)
        analytics.appear(.library, id: library)
        analytics.action(.libraryShowCalendar)
        analytics.change(.calendar, id: library)
        analytics.action(.calendarSelectDay)
        analytics.appear(.newDiary, id: editor)
        analytics.action(.placeOpen)
        analytics.change(.library, id: library) // Covered by the editor.
        analytics.record(.diaryCreated(shared: false, hasPlace: true))
        XCTAssertEqual(hits.last?.parameters, ["diary_type": "personal", "has_place": "yes", "app_screen": "new_diary"])
        analytics.disappear(id: editor)
        analytics.change(.albumSettings, id: editor) // Late callback on a dismissed view.
        analytics.action(.libraryClose)
        analytics.disappear(id: library)
        analytics.action(.homeNewDiary)
        XCTAssertEqual(hits.map(\.event), [
            .screenView(.home, previous: nil), .action(.homeLibrary),
            .screenView(.library, previous: .home), .action(.libraryShowCalendar),
            .screenView(.calendar, previous: .library), .action(.calendarSelectDay),
            .screenView(.newDiary, previous: .calendar), .action(.placeOpen),
            .diaryCreated(shared: false, hasPlace: true),
            .screenView(.library, previous: .newDiary), .action(.libraryClose),
            .screenView(.home, previous: .library), .action(.homeNewDiary)
        ])
    }

    @MainActor
    func testScreenReportsWithoutATapAndDoesNotCountHiddenTransitions() async throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var events: [DiaryEvent] = []
        let analytics = DiaryAnalytics(preferences: defaults, client: .init(setCollection: { _ in }, send: { events.append($0.event) }))
        analytics.setEnabled(true)
        let home = UUID(), sheet = UUID()
        analytics.appear(.home, id: home)
        analytics.appear(.settings, id: sheet)
        analytics.disappear(id: home)
        for _ in 0..<10 where events.isEmpty { await Task.yield() }
        XCTAssertEqual(events, [.screenView(.settings, previous: nil)])
        analytics.background(true)
        analytics.change(.friends, id: sheet)
        analytics.change(.settings, id: sheet)
        analytics.background(false)
        analytics.background(false)
        analytics.action(.settingsDone)
        XCTAssertEqual(events, [.screenView(.settings, previous: nil), .screenView(.settings, previous: nil), .action(.settingsDone)])
    }

    @MainActor
    func testOnlyOptedInEventsAreSentAndOptOutSurvivesRestart() throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var changes: [Bool] = []
        var events: [DiaryEvent] = []
        let client = DiaryAnalytics.Client(setCollection: { changes.append($0) }, send: { events.append($0.event) })
        let first = DiaryAnalytics(preferences: defaults, client: client)
        XCTAssertTrue(first.needsDecision)
        first.record(.inviteCreated)
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(events.isEmpty)
        first.setEnabled(true)
        first.setEnabled(true)
        XCTAssertFalse(first.needsDecision)
        first.record(.diaryJoined)
        XCTAssertEqual(changes, [true])
        let next = DiaryAnalytics(preferences: defaults, client: client)
        XCTAssertFalse(next.needsDecision)
        XCTAssertEqual(next.choice, true)
        next.record(.photoAdded(shared: true))
        next.setEnabled(false)
        next.setEnabled(false)
        next.record(.noteAdded(shared: true))
        DiaryAnalytics(preferences: defaults, client: client).record(.inviteCreated)
        XCTAssertEqual(changes, [true, true, false])
        XCTAssertEqual(events, [.diaryJoined, .photoAdded(shared: true)])
    }

    @MainActor
    func testFirstRefusalIsStoredWithoutStartingTheSDK() throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = DiaryAnalytics.Client(setCollection: { _ in XCTFail("SDK must remain idle") },
                                           send: { _ in XCTFail("Unexpected event") })
        let initial = DiaryAnalytics(preferences: defaults, client: client)
        initial.setEnabled(false)
        XCTAssertEqual(defaults.object(forKey: "diary.analytics.enabled") as? Bool, false)
        let reopened = DiaryAnalytics(preferences: defaults, client: client)
        XCTAssertFalse(reopened.needsDecision)
        XCTAssertEqual(reopened.choice, false)
        reopened.record(.diaryCreated(shared: false, hasPlace: false))
    }

    @MainActor
    func testBuild11ChoiceIsRespectedOnUpdate() throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for prior in [false, true] {
            defaults.set(prior, forKey: "diary.analytics.enabled")
            var collections: [Bool] = []
            var events: [DiaryEvent] = []
            let client = DiaryAnalytics.Client(setCollection: { collections.append($0) }, send: { events.append($0.event) })
            let analytics = DiaryAnalytics(preferences: defaults, client: client)
            XCTAssertFalse(analytics.needsDecision)
            analytics.record(.inviteCreated)
            XCTAssertEqual(collections, prior ? [true] : [])
            XCTAssertEqual(events, prior ? [.inviteCreated] : [])
        }
    }

    @MainActor
    func testMissingConfigurationAndUnitTestsDoNotStartFirebase() throws {
        let suite = "test.analytics.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let disabled = DiaryAnalytics(preferences: defaults, client: nil)
        disabled.setEnabled(true)
        XCTAssertFalse(disabled.isAvailable)
        XCTAssertFalse(disabled.needsDecision)
        XCTAssertFalse(defaults.bool(forKey: DiaryAnalytics.preferenceKey))
        XCTAssertFalse(DiaryAnalytics.shared.isAvailable)
    }

    #if os(iOS) && !SWIFT_PACKAGE
    func testProductDefaultsDisableAutomaticCollectionAndAdSignals() {
        for key in ["FIREBASE_ANALYTICS_COLLECTION_ENABLED", "FirebaseAutomaticScreenReportingEnabled",
                    "FirebaseAppDelegateProxyEnabled", "GOOGLE_ANALYTICS_IDFV_COLLECTION_ENABLED",
                    "GOOGLE_ANALYTICS_DEFAULT_ALLOW_ANALYTICS_STORAGE", "GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_STORAGE",
                    "GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_USER_DATA", "GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_PERSONALIZATION_SIGNALS"] {
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: key) as? Bool, false, key)
        }
    }
    #endif
}
