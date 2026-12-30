import Combine
import Foundation

extension DiaryActivityItem {
    var invitation: DiaryInvitation? {
        guard kind == .inviteReceived, let expiresAt else { return nil }
        return DiaryInvitation(id: diaryID, title: title, sender: person, expiresAt: expiresAt)
    }

    // Older invitations have no activity record. The same request must stay
    // read if the service later starts returning its server event ID.
    static func requestID(_ diary: UUID, expiresAt: Int) -> String {
        "inbox.\(diary.uuidString).\(expiresAt)"
    }

    fileprivate var readID: String {
        guard kind == .inviteReceived, let expiresAt else { return id }
        return Self.requestID(diaryID, expiresAt: expiresAt)
    }
}

extension DiaryStore {
    var activityUID: String? {
        guard sharingAvailable, !accountBusy else { return nil }
        return avatarOwnerID
    }
}

@MainActor
final class DiaryActivityFeed: ObservableObject {
    @Published private(set) var items: [DiaryActivityItem] = []
    @Published private var readIDs: [String] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private let preferences: UserDefaults
    private(set) var uid: String?
    private var request = 0
    private static let readLimit = 200

    init(preferences: UserDefaults = .diaryPreferences) {
        self.preferences = preferences
    }

    var unreadCount: Int {
        let read = Set(readIDs)
        return items.filter { $0.kind != .inviteSent && !read.contains($0.readID) }.count
    }

    func isUnread(_ item: DiaryActivityItem) -> Bool {
        item.kind != .inviteSent && items.contains(item) && !readIDs.contains(item.readID)
    }

    func markRead(_ item: DiaryActivityItem) {
        guard isUnread(item) else { return }
        remember([item.readID])
    }

    func markAllRead() {
        guard unreadCount > 0 else { return }
        remember(items.map(\.readID))
    }

    func responded(to invitation: DiaryInvitation, as owner: String) {
        guard owner == uid else { return }
        // Ignore polls started before the response, even if their reply arrives later.
        request += 1
        loading = false
        items.removeAll { $0.kind == .inviteReceived && $0.diaryID == invitation.id &&
            $0.expiresAt == invitation.expiresAt }
    }

    func refresh(store: DiaryStore, includeHistory: Bool = true) async {
        guard let owner = store.activityUID, let client = store.service as? any DiaryInvitationService else { return }
        if uid != owner { update(uid: owner, items: [], invitations: []) }
        guard includeHistory || !loading else { return }
        request += 1
        let current = request
        loading = true
        defer { if current == request { loading = false } }
        let inbox = try? await client.inbox(uid: owner)
        guard current == request, !Task.isCancelled, owner == store.activityUID else { return }
        // Incoming invitations are usable even if loading the history is slow.
        if let inbox { update(uid: owner, items: items, invitations: inbox) }
        var history: [DiaryActivityItem]?
        if includeHistory, let service = client as? any DiaryActivityService {
            history = try? await service.activity(uid: owner)
            guard current == request, !Task.isCancelled, owner == store.activityUID else { return }
            failed = history == nil || inbox == nil
        }
        update(uid: owner, items: history ?? items, invitations: inbox ?? items.compactMap(\.invitation))
    }

    private func remember(_ ids: [String]) {
        guard let uid else { return }
        let recent = Set(ids)
        readIDs = Array((ids + readIDs.filter { !recent.contains($0) }).prefix(Self.readLimit))
        preferences.set(readIDs, forKey: "diary.activity.read.\(uid)")
    }

    func update(uid: String?, items: [DiaryActivityItem], invitations: [DiaryInvitation]) {
        if uid != self.uid {
            request += 1
            self.uid = uid
            self.items = []
            failed = false
            loading = false
            readIDs = uid.flatMap { preferences.stringArray(forKey: "diary.activity.read.\($0)") } ?? []
        }
        guard uid != nil else { return }
        // Only the inbox can confirm an invitation still has a reserved seat.
        // A fresh invitation to the same diary has a different expiration.
        let now = Int(Date().timeIntervalSince1970)
        var next = items.filter { $0.kind != .inviteReceived && ($0.expiresAt ?? Int.max) > now }
        var seen = Set<UUID>()
        for invite in invitations where invite.expiresAt > now && seen.insert(invite.id).inserted {
            let start = invite.expiresAt - 86_400
            let event = items.first {
                $0.kind == .inviteReceived && $0.diaryID == invite.id &&
                    ($0.expiresAt == invite.expiresAt || ($0.expiresAt == nil && $0.createdAt >= start))
            }
            let fallback = DiaryActivityItem.requestID(invite.id, expiresAt: invite.expiresAt)
            next.append(DiaryActivityItem(id: event?.id ?? fallback, diaryID: invite.id, kind: .inviteReceived,
                                          createdAt: event?.createdAt ?? start, title: invite.title,
                                          person: invite.sender, personUID: event?.personUID, expiresAt: invite.expiresAt))
        }
        next.sort { $0.createdAt > $1.createdAt }
        if next != self.items { self.items = next }
    }
}

struct DiaryAlertRoute: Equatable {
    let id: UUID
    let hour: Int
    let page: Int
    let photoID: UUID?

    init(id: UUID, hour: Int, page: Int, photoID: UUID? = nil) {
        self.id = id
        self.hour = hour
        self.page = page
        self.photoID = photoID
    }

    init?(_ data: [AnyHashable: Any]) {
        let dayOffset = data["dayOffset"] as? Int
        guard let raw = data["diaryID"] as? String, let id = UUID(uuidString: raw),
              data["dayOffset"] == nil || dayOffset != nil, DiaryTimeline.isValid(dayOffset: dayOffset),
              let clockHour = data["hour"] as? Int, (0..<24).contains(clockHour),
              let page = data["page"] as? Int, (0..<50).contains(page) else { return nil }
        let hour = DiaryTimeline.hour(dayOffset: dayOffset, minute: clockHour * 60)
        if let value = data["photoID"] {
            guard let raw = value as? String, let photoID = UUID(uuidString: raw) else { return nil }
            self.init(id: id, hour: hour, page: page, photoID: photoID)
        } else {
            self.init(id: id, hour: hour, page: page)
        }
    }

    func position(in book: DiaryBook) -> DiaryPagePosition? {
        guard book.id == id else { return nil }
        guard let photoID else { return DiaryPagePosition(hour: hour, pair: page) }
        guard let current = book.spread(for: photoID) else { return nil }
        return DiaryPagePosition(hour: current.hour, pair: current.pair)
    }
}

struct DiaryDevice: Codable, Equatable {
    let token: String
    let locale: String
    let environment: String

    init(token: Data, language: Language) {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        locale = language.rawValue
        #if DEBUG
        environment = "sandbox"
        #else
        environment = "production"
        #endif
    }
}

/// A private guest has no Firebase UID. Their device choice is the default
/// when they first join a diary. An account's own choice always takes priority.
struct DiaryNotificationPreferences {
    let defaults: UserDefaults
    private let guestKey = "diary.guestNotificationEnabled"

    private func key(_ uid: String?) -> String {
        uid.map { "diary.notificationEnabled." + $0 } ?? guestKey
    }

    func wantsAlerts(for uid: String?) -> Bool {
        if let uid, let saved = defaults.object(forKey: key(uid)) as? Bool { return saved }
        return defaults.object(forKey: guestKey) as? Bool ?? true
    }

    func set(_ value: Bool, for uid: String?) {
        defaults.set(value, forKey: key(uid))
    }
}

#if os(iOS)
import SwiftUI
import UserNotifications

final class DiaryAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Restore the local analytics choice when a previously opted-in user returns.
        _ = DiaryAnalytics.shared
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        DiaryNotifications.shared.receive(token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        DiaryNotifications.shared.failed = true
    }

    // The async delegate bridge can invoke UIKit's completion on a worker
    // thread even after MainActor.run. UIKit restores its scene in that callback.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification,
                                             withCompletionHandler finish: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        let valid = DiaryAlertRoute(notification.request.content.userInfo) != nil
        Task { @MainActor in
            guard valid else { return finish([]) }
            let notifications = DiaryNotifications.shared
            notifications.foregroundDelivery.send()
            finish(notifications.enabled ? [.banner, .sound] : [])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             didReceive response: UNNotificationResponse,
                                             withCompletionHandler finish: @escaping @Sendable () -> Void) {
        let route = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? DiaryAlertRoute(response.notification.request.content.userInfo) : nil
        Task { @MainActor in
            defer { finish() }
            guard let route else { return }
            DiaryAnalytics.shared.action(.pushOpen)
            DiaryNotifications.shared.route = route
        }
    }
}

@MainActor
final class DiaryNotifications: ObservableObject {
    static let shared = DiaryNotifications()
    let foregroundDelivery = PassthroughSubject<Void, Never>()
    @Published private(set) var ready = false
    @Published var route: DiaryAlertRoute?
    @Published var failed = false
    @Published private(set) var denied = false
    @Published private(set) var enabled = false
    private let preferences: UserDefaults
    let choices: DiaryNotificationPreferences
    private let permission: Permission
    private var client: FirebaseDiaryService?
    private var uid: String?
    private var language = Language.system
    private var writes: Task<Void, Never>?
    private var generation = 0
    private var authorizing = false
    private var refreshID = 0

    struct Permission {
        var status: () async -> UNAuthorizationStatus
        var request: () async throws -> Bool

        static var system: Self {
            #if DEBUG
            let process = ProcessInfo.processInfo
            if (process.arguments.contains("-uiTestDiary") || process.environment["XCTestConfigurationFilePath"] != nil)
                && process.environment["AIMASHO_UI_PUSH_DIARY"] == nil {
                let denied = process.arguments.contains("-uiTestNotificationsDenied")
                return Self(status: { denied ? .denied : .authorized }, request: { false })
            }
            #endif
            let center = UNUserNotificationCenter.current()
            return Self(status: { await center.notificationSettings().authorizationStatus },
                        request: { try await center.requestAuthorization(options: [.alert, .sound]) })
        }
    }

    init(preferences: UserDefaults = .diaryPreferences, permission: Permission = .system) {
        self.preferences = preferences
        choices = DiaryNotificationPreferences(defaults: preferences)
        self.permission = permission
    }

    private var installation: UUID {
        let key = "diary.notificationInstallation"
        if let value = preferences.string(forKey: key), let id = UUID(uuidString: value) { return id }
        let id = UUID()
        preferences.set(id.uuidString, forKey: key)
        return id
    }

    // Startup can restore a previous decision but must never open the permission
    // dialog above the welcome screen, a consent sheet or an incoming invitation.
    func prepare() async {
        guard !ready else { return }
        let status = await permission.status()
        guard !ready else { return }
        denied = status == .denied
        ready = true
    }

    private func requestIfNeeded() async {
        guard !authorizing else { return }
        authorizing = true
        defer { authorizing = false }
        let status = await permission.status()
        denied = status == .denied
        if status == .notDetermined {
            do {
                let allowed = try await permission.request()
                denied = !allowed
                DiaryAnalytics.shared.action(allowed ? .pushPermissionAllow : .pushPermissionDecline)
            } catch {
                // A temporary system error is not a user denial. The toggle can retry.
                failed = true
            }
        }
    }

    func refresh(store: DiaryStore, lang: Language, requested: Bool? = nil) async {
        guard ready, !authorizing else { return }
        let owner = store.avatarOwnerID
        if let requested { choices.set(requested, for: owner) }
        if requested == true { await requestIfNeeded() }
        refreshID += 1
        let revision = refreshID
        let status = await permission.status()
        guard refreshID == revision, owner == store.avatarOwnerID else { return }
        denied = status == .denied
        let allowed = status == .authorized || status == .provisional || status == .ephemeral
        let shouldEnable = allowed && choices.wantsAlerts(for: owner)
        let service = store.service as? FirebaseDiaryService
        let target = owner.flatMap { id -> String? in
            guard service != nil, !store.unreadable, store.sharingAvailable,
                  store.archive.books.contains(where: { $0.sharing?.userID == id }) else { return nil }
            return id
        }
        if let uid, uid != target { await disconnect() }
        guard refreshID == revision, owner == store.avatarOwnerID else { return }
        enabled = shouldEnable
        if status != .notDetermined { failed = false }
        // Stop delivery immediately even when renewal is deferred. Keep the saved
        // registration flag until the server can process a removal after consent.
        if requested == false && target == nil && preferences.bool(forKey: "diary.pushRegistered") {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
        // Permission alone must not create a Firebase session or upload a token.
        guard let target, let service else { return }
        #if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("-uiTestDiary"),
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #endif
        uid = target
        language = lang
        client = service
        if enabled {
            UIApplication.shared.registerForRemoteNotifications()
        } else if preferences.bool(forKey: "diary.pushRegistered") {
            UIApplication.shared.unregisterForRemoteNotifications()
            await update(nil)
        }
    }

    func receive(_ token: Data) {
        guard enabled, let uid, !token.isEmpty else { return }
        Task {
            guard enabled, self.uid == uid else { return }
            await update(DiaryDevice(token: token, language: language))
        }
    }

    private func update(_ device: DiaryDevice?) async {
        guard let uid, let client else { return }
        let previous = writes
        let install = installation
        generation += 1
        let current = generation
        if device != nil { preferences.set(true, forKey: "diary.pushRegistered") }
        let task = Task {
            await previous?.value
            guard generation == current else { return }
            do {
                try await client.setNotifications(device, installation: install, uid: uid)
                guard generation == current else { return }
                preferences.set(device != nil, forKey: "diary.pushRegistered")
                failed = false
            } catch {
                if generation == current { failed = true }
            }
        }
        writes = task
        await task.value
    }

    // The deletion endpoint has already removed every registration. Sending an
    // opt-out now could try to authenticate as a new anonymous user.
    func clearDeletedAccount() {
        generation += 1
        refreshID += 1
        enabled = false
        route = nil
        uid = nil
        client = nil
        preferences.removeObject(forKey: "diary.notificationInstallation")
        preferences.removeObject(forKey: "diary.pushRegistered")
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    func disconnect() async {
        enabled = false
        route = nil
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        if preferences.bool(forKey: "diary.pushRegistered") {
            UIApplication.shared.unregisterForRemoteNotifications()
            await update(nil)
        }
        uid = nil
        client = nil
    }
}

struct DiaryNotificationSettings: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    @ObservedObject private var alerts = DiaryNotifications.shared
    @State private var busy = false

    var body: some View {
        Section {
            if alerts.denied {
                Button {
                    DiaryAnalytics.shared.action(.pushOpenSettings)
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    Label(lang("기기 설정에서 알림 허용", "設定で通知を許可する", "Allow notifications in Settings"), systemImage: "bell.slash")
                }
                .accessibilityIdentifier("settings.notificationPermission")
            } else {
                Toggle(isOn: Binding(get: { alerts.enabled }, set: { value in
                    DiaryAnalytics.shared.action(value ? .pushEnable : .pushDisable)
                    change(value)
                })) {
                    Label(lang("사진·한마디·스티커", "写真・ひと言・シール", "Photos, notes and stickers"), systemImage: "bell")
                }
                .accessibilityIdentifier("settings.diaryNotifications")
                .disabled(!alerts.ready || busy || store.accountBusy)
            }
            if alerts.failed {
                Button(lang("알림 설정 다시 시도", "通知設定を再試行", "Retry notification setup")) {
                    DiaryAnalytics.shared.action(.pushRetry)
                    change(alerts.choices.wantsAlerts(for: store.avatarOwnerID))
                }
            }
        } header: {
            Text(lang("일기 알림", "日記の通知", "Diary notifications"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(lang("함께 쓰는 일기에 친구가 사진, 한마디, 스티커를 추가하면 알려드려요.",
                          "一緒に書いている日記に友だちが写真やひと言、シールを追加すると通知します。",
                          "Get notified when a friend adds a photo, note or sticker to a shared diary."))
                if alerts.denied {
                    Text(lang("iPhone 설정 → 알림 → DiaryRoll에서 ‘알림 허용’을 켜세요.",
                              "iPhoneの「設定」→「通知」→「DiaryRoll」で「通知を許可」をオンにしてください。",
                              "Go to iPhone Settings → Notifications → DiaryRoll and turn on Allow Notifications."))
                }
            }
        }
    }

    private func change(_ value: Bool) {
        busy = true
        Task {
            await alerts.refresh(store: store, lang: lang, requested: value)
            busy = false
        }
    }
}
#endif
