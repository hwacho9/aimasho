import Foundation
import Combine
#if os(iOS) && !SWIFT_PACKAGE
import FirebaseAnalytics
import FirebaseCore
#endif

/// Only fixed event names and flags can leave this boundary. In particular, never
/// pass a diary, account, URL, location, photo or user-entered string to the SDK.
enum DiaryEvent: Equatable {
    case screenView(DiaryScreen, previous: DiaryScreen?)
    case action(UsageAction)
    case diaryCreated(shared: Bool, hasPlace: Bool)
    case diaryJoined
    case inviteCreated
    case photoAdded(shared: Bool)
    case noteAdded(shared: Bool)
    case stickerAdded(shared: Bool)
    case placeChanged(shared: Bool, hasPlace: Bool)

    var name: String {
        switch self {
        case .screenView: "screen_view"
        case .action(let action): action.rawValue
        case .diaryCreated: "diary_created"
        case .diaryJoined: "diary_joined"
        case .inviteCreated: "diary_invite_created"
        case .photoAdded: "diary_photo_added"
        case .noteAdded: "diary_note_added"
        case .stickerAdded: "diary_sticker_added"
        case .placeChanged: "diary_place_changed"
        }
    }

    var parameters: [String: String] {
        switch self {
        case let .screenView(screen, previous):
            ["screen_name": screen.rawValue, "screen_class": screen.rawValue,
             "previous_screen": previous?.rawValue].compactMapValues { $0 }
        case let .diaryCreated(shared, hasPlace), let .placeChanged(shared, hasPlace):
            ["diary_type": shared ? "shared" : "personal", "has_place": hasPlace ? "yes" : "no"]
        case let .photoAdded(shared), let .noteAdded(shared), let .stickerAdded(shared):
            ["diary_type": shared ? "shared" : "personal"]
        case .diaryJoined, .inviteCreated, .action:
            [:]
        }
    }
}

struct DiaryHit: Equatable {
    let event: DiaryEvent
    let screen: DiaryScreen?

    var parameters: [String: String] {
        var values = event.parameters
        values["app_screen"] = screen?.rawValue
        return values
    }
}

@MainActor
final class DiaryAnalytics: ObservableObject {
    nonisolated static let preferenceKey = "diary.analytics.enabled"
    static let shared = DiaryAnalytics(preferences: .diaryPreferences, client: .current)

    struct Client {
        let setCollection: (Bool) -> Void
        let send: (DiaryHit) -> Void
    }

    private let preferences: UserDefaults
    private let client: Client?
    // A sheet can cover a view without making it disappear. Tokens belong to
    // live SwiftUI views only and are never part of an event.
    private var layers: [(id: UUID, screen: DiaryScreen)] = []
    private var reported: DiaryScreen?
    private var inBackground = false
    private var pending = false
    @Published private(set) var choice: Bool?
    var isAvailable: Bool { client != nil }
    var needsDecision: Bool { isAvailable && choice == nil }

    init(preferences: UserDefaults, client: Client?) {
        self.preferences = preferences
        self.client = client
        // Build 11 saved explicit choices under this key. Absence is different
        // from a refusal, including when the first decision is "Don't allow".
        choice = preferences.object(forKey: Self.preferenceKey) as? Bool
        if choice == true { client?.setCollection(true) }
    }

    func setEnabled(_ enabled: Bool) {
        guard let client, enabled != choice else { return }
        preferences.set(enabled, forKey: Self.preferenceKey)
        if enabled || choice == true { client.setCollection(enabled) }
        choice = enabled
        reported = nil
        if enabled { reportScreen() }
    }

    func action(_ action: UsageAction) { record(.action(action)) }

    func record(_ event: DiaryEvent) {
        guard choice == true, let client else { return }
        reportScreen()
        client.send(DiaryHit(event: event, screen: layers.last?.screen))
    }

    func appear(_ screen: DiaryScreen, id: UUID) {
        guard isAvailable else { return }
        if let index = layers.firstIndex(where: { $0.id == id }) {
            layers[index].screen = screen
        } else {
            layers.append((id, screen))
        }
        scheduleScreen()
    }

    func change(_ screen: DiaryScreen, id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        layers[index].screen = screen
        scheduleScreen()
    }

    func disappear(id: UUID) {
        guard isAvailable else { return }
        layers.removeAll { $0.id == id }
        scheduleScreen()
    }

    func background(_ value: Bool) {
        guard inBackground != value else { return }
        inBackground = value
        if value { reported = nil } else { scheduleScreen() }
    }

    // Parent/child callbacks can arrive in either order in a navigation
    // transition. Coalesce them, but always flush before a user event.
    private func scheduleScreen() {
        guard choice == true, !pending, !inBackground else { return }
        pending = true
        Task { @MainActor [weak self] in
            self?.pending = false
            self?.reportScreen()
        }
    }

    private func reportScreen() {
        guard choice == true, !inBackground, let client,
              let screen = layers.last?.screen, screen != reported else { return }
        let previous = reported
        reported = screen
        client.send(DiaryHit(event: .screenView(screen, previous: previous), screen: screen))
    }
}

private extension DiaryAnalytics.Client {
    @MainActor static var current: Self? {
        #if os(iOS) && !SWIFT_PACKAGE
        let process = ProcessInfo.processInfo
        #if DEBUG
        // Tests never contact the production stream.
        if process.arguments.contains("-uiTestDiary") {
            guard process.arguments.contains("-uiTestAnalytics") else { return nil }
            return Self(setCollection: { _ in }, send: { hit in
                NSLog("DiaryRollUITest %@ %@", hit.event.name, hit.screen?.rawValue ?? "-")
            })
        }
        #endif
        guard process.environment["XCTestConfigurationFilePath"] == nil,
              process.environment["AIMASHO_EMULATOR_HOST"] == nil,
              process.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
              NSClassFromString("XCTestCase") == nil,
              Bundle.main.bundleIdentifier == "app.aimasho.diary",
              let key = Bundle.main.object(forInfoDictionaryKey: "AimashoFirebaseAPIKey") as? String,
              key.wholeMatch(of: #/AIza[A-Za-z0-9_-]{35}/#) != nil else { return nil }

        // Use only the registered DiaryRoll stream. Delay even configuring Firebase
        // until opt-in. Auth, shared diaries, and APNs use independent transports.
        var configured = false
        return Self(setCollection: { enabled in
            if enabled && !configured {
                let options = FirebaseOptions(googleAppID: "1:656790983004:ios:bc7277ac2242e436f13199",
                                              gcmSenderID: "656790983004")
                options.projectID = "aimasho"
                options.apiKey = key
                FirebaseApp.configure(options: options)
                configured = true
            }
            guard configured else { return }
            if !enabled { Analytics.setAnalyticsCollectionEnabled(false) }
            Analytics.setConsent([.analyticsStorage: enabled ? .granted : .denied,
                                  .adStorage: .denied, .adUserData: .denied, .adPersonalization: .denied])
            if enabled { Analytics.setAnalyticsCollectionEnabled(true) }
            else { Analytics.resetAnalyticsData() }
        }, send: { hit in
            Analytics.logEvent(hit.event.name, parameters: hit.parameters)
        })
        #else
        return nil
        #endif
    }
}

#if os(iOS)
import SwiftUI

private extension Language {
    var analyticsExplanation: String {
        self("앱 개선을 위해 Google Analytics로 방문한 화면과 사용한 기능, 앱 설치 ID, 대략적인 지역을 수집해요. 일기 내용, 사진, 검색어, 장소 이름은 보내지 않아요.",
             "アプリの改善のため、Google Analytics で閲覧した画面や操作、アプリのインストールID、おおよその地域を収集します。日記の内容、写真、検索語、場所の名前は送りません。",
             "To improve DiaryRoll, Google Analytics collects screen visits, actions, an app instance ID and approximate region. Diary text, photos, searches and place names are excluded.")
    }
}

struct DiaryAnalyticsPrompt: ViewModifier {
    let lang: Language
    let ready: Bool
    @ObservedObject private var analytics = DiaryAnalytics.shared
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .onChange(of: ready && analytics.needsDecision, initial: true) { _, show in
                if show { asking = true }
            }
            .alert(lang("앱 사용 분석을 허용할까요?", "利用状況の分析を許可しますか？", "Allow app analytics?"),
                   isPresented: $asking) {
                Button(lang("허용 안 함", "許可しない", "Don’t allow"), role: .cancel) { analytics.setEnabled(false) }
                Button(lang("허용", "許可する", "Allow")) { analytics.setEnabled(true) }
            } message: {
                Text(lang.analyticsExplanation + "\n\n" +
                     lang("설정 → 개인정보에서 언제든 바꿀 수 있어요.",
                          "あとから設定の「プライバシー」で変更できます。",
                          "Change your choice anytime in Settings → Privacy."))
            }
    }
}

struct DiaryPrivacyButton: View {
    let lang: Language
    @ObservedObject private var analytics = DiaryAnalytics.shared
    @State private var showing = false

    var body: some View {
        let enabled = analytics.choice == true
        Button {
            analytics.action(.settingsPrivacy)
            showing = true
        } label: {
            Label(lang("개인정보", "プライバシー", "Privacy"), systemImage: "hand.raised")
        }
        .accessibilityIdentifier("settings.privacy")
        .alert(enabled
               ? lang("앱 사용 분석 켜짐", "利用状況の分析はオンです", "App analytics is on")
               : lang("앱 사용 분석 꺼짐", "利用状況の分析はオフです", "App analytics is off"),
               isPresented: $showing) {
            Button(enabled
                   ? lang("분석 중단", "分析を停止", "Stop analytics")
                   : lang("분석 허용", "分析を許可", "Allow analytics")) { analytics.setEnabled(!enabled) }
            Button(lang("닫기", "閉じる", "Close"), role: .cancel) {}
        } message: {
            Text(lang.analyticsExplanation)
        }
    }
}
#endif
