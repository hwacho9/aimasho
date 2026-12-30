import SwiftUI
#if os(iOS)
import AuthenticationServices
import Combine
#endif

@main
struct AimashoApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(DiaryAppDelegate.self) private var appDelegate
    #endif
    var body: some Scene {
        #if os(macOS)
        Window(Text(verbatim: Brand.name), id: "diary") {
            DiaryRoot().frame(minWidth: 380, minHeight: 560)
        }
        .defaultSize(width: 1024, height: 830)
        #else
        WindowGroup { DiaryRoot() }
        #endif
    }
}

private enum Panel: String, Identifiable {
    case activity, sharing, members, library, newBook, albumSettings, add, today, note, photo, export, recap, stationery, settings
    var id: String { rawValue }
}

private struct SaveWarning: ViewModifier {
    let lang: Language
    @ObservedObject var store: DiaryStore
    var active: Bool
    var retry: (() -> Void)? = nil
    var cancel: (() -> Void)? = nil

    func body(content: Content) -> some View {
        content.alert(lang("저장하지 못했어요", "保存できませんでした", "Couldn’t save"), isPresented: Binding(
            get: { active && store.savingFailed },
            set: { if !$0 { store.savingFailed = false } }
        )) {
            if let retry {
                Button(lang("다시 저장", "保存を再試行", "Try saving again")) {
                    DiaryAnalytics.shared.action(.cameraSaveRetry)
                    retry()
                }
                Button(lang("사진 버리기", "写真を破棄", "Discard photo"), role: .destructive) {
                    DiaryAnalytics.shared.action(.cameraDiscard)
                    cancel?()
                }
            } else {
                Button(lang("확인", "閉じる", "Close"), role: .cancel) { DiaryAnalytics.shared.action(.saveErrorClose) }
            }
        } message: {
            Text(lang("기기의 저장 공간을 확인하고 다시 시도해 주세요.", "端末の空き容量を確認して、もう一度お試しください。", "Check the available storage on your device and try again."))
        }
    }
}

struct DiaryRoot: View {
    private enum Entry { case checking, welcome, profile, home }
    @State private var reviewingOnLaunch = false
    #if os(iOS)
    @State private var entry: Entry = .checking
    @ObservedObject private var alerts = DiaryNotifications.shared
    @ObservedObject private var analytics = DiaryAnalytics.shared
    @AppStorage("diary.enteredAsGuest", store: .diaryPreferences) private var enteredAsGuest = false
    #else
    private let entry: Entry = .home
    #endif
    @StateObject private var store: DiaryStore
    @StateObject private var activityFeed = DiaryActivityFeed()
    @State private var activityDestination: (uid: String, id: UUID, hour: Int?, page: Int?)?
    @State private var libraryReady = false
    @AppStorage("diary.language", store: .diaryPreferences) private var language = Language.system.rawValue
    @AppStorage("diary.contactsRevision", store: .diaryPreferences) private var contactsRevision = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var incomingInvite: String?
    @State private var queuedInvite: String?
    @State private var cameraBookID: UUID?
    @State private var group: CompanionGroup?
    @State private var selectedHour: Int?
    @State private var pair = 0
    @State private var editing = false
    @State private var showingDiary = false
    @State private var newBookDay = Date()
    @State private var albumTarget: DiaryBook?
    @State private var panel: Panel?
    @State private var nextPanel: Panel?
    @State private var camera = false
    @State private var cameraAfterDismiss = false
    @State private var waitingForCameraDismissal = false
    @State private var importingDay = Date()
    @State private var pendingShot: (photo: PreparedPhoto, time: Date)?
    @State private var writingShot = false
    @State private var focused: UUID?
    @State private var focusedNote: UUID?
    @State private var noteHour = 0
    @State private var notePage = 0
    @State private var changingTitle = false
    @State private var titleDraft = ""
    @State private var feedback: String?
    @State private var deletionComplete = false

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary") {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let emulator = ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1"
            let welcome = ProcessInfo.processInfo.arguments.contains("-uiTestWelcome")
            let disk = DiaryDisk(url: tmp.appendingPathComponent("test.json"))
            if ProcessInfo.processInfo.arguments.contains("-uiTestParticipants") {
                let pushTarget = ProcessInfo.processInfo.environment["AIMASHO_UI_PUSH_DIARY"].flatMap(UUID.init(uuidString:))
                let id = pushTarget ?? UUID()
                let scenes: [SharedScene] = pushTarget == nil ? [] : (10...18).map {
                    SharedScene(hour: $0, title: "Hour \($0)", notes: [], stickers: [])
                }
                let shared = SharedSnapshot(id: id, title: "Picnic", date: Int(Date().timeIntervalSince1970),
                                            dayZone: TimeZone.current.identifier, owner: "owner", revision: 3,
                                            members: [SharedMember(uid: "owner", name: "Me"),
                                                      SharedMember(uid: "guest-a", name: "Ren"),
                                                      SharedMember(uid: "guest-b", name: "Yui")],
                                            photos: [], scenes: scenes)
                if let book = try? DiaryBook.reconciled(shared, userID: "owner",
                                                        people: ["owner": 0, "guest-a": 4, "guest-b": 5],
                                                        sources: [:], local: nil) {
                    let archive = DiaryArchive(books: [book])
                    try? disk.save(archive)
                    CompanionDirectory.remember(archive.joinedFriends)
                }
            }
            let profile = ProcessInfo.processInfo.arguments.contains("-uiTestProfile")
            let service = profile ? FirebaseDiaryService.forTestingProfile() :
                (welcome || emulator ? FirebaseDiaryService.forTestingEmulator(offlineWelcome: welcome) : nil)
            let preferences = UserDefaults.diaryPreferences
            if profile || ProcessInfo.processInfo.arguments.contains("-uiTestParticipants") {
                let expired = ProcessInfo.processInfo.arguments.contains("-uiTestExpiredConsent")
                if DiaryConsentReceipt.load(from: preferences) == nil {
                    DiaryConsentReceipt(termsVersion: expired ? "0.9" : DiaryConsentReceipt.terms,
                                        appleUID: profile ? "profile-test" : nil).save(in: preferences)
                }
            }
            _store = StateObject(wrappedValue: DiaryStore(disk: disk, service: service, consentPreferences: preferences))
            return
        }
        #endif
        _store = StateObject(wrappedValue: DiaryStore())
    }

    private var lang: Language { Language(rawValue: language) ?? .system }
    private var current: DiaryBook? { store.archive.current.flatMap { store.book($0.id) }?.localized(lang) }
    private var hour: Int {
        guard let hours = current?.hours else { return 0 }
        if let selectedHour, hours.contains(selectedHour) { return selectedHour }
        return hours.first ?? 0
    }
    private var page: Int {
        min(pair, max(0, (current?.pageCount(at: hour) ?? 1) - 1))
    }
    private var canRename: Bool {
        !titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || current?.scene(at: hour).title.isEmpty == false
    }

    private var libraryContent: some View {
        Group {
            if store.unreadable {
                ContentUnavailableView {
                    Label(lang("일기를 열지 못했어요", "日記を開けませんでした", "Couldn’t open your diary"), systemImage: "book.closed")
                } description: {
                    Text(lang("기존 파일은 덮어쓰지 않았어요.", "元のファイルは変更されていません。", "Your original files are unchanged."))
                } actions: {
                    Button(lang("다시 시도", "再試行", "Try again")) {
                        DiaryAnalytics.shared.action(.archiveRetry)
                        store.reload()
                    }
                }
                .diaryScreen(.archiveError)
            } else {
                NavigationStack {
                    DiaryHome(lang: lang, store: store, feed: activityFeed, activity: { panel = .activity },
                              open: open, newBook: { date in
                        newBookDay = date
                        panel = .newBook
                    }, capture: startCapture, importToday: beginTodayImport,
                    library: { selected in
                        group = selected
                        panel = .library
                    }, settings: { panel = .settings }, sharing: {
                        incomingInvite = nil
                        panel = .sharing
                    }, albumSettings: showAlbumSettings, delete: deletePrivateBook)
                    .navigationDestination(isPresented: $showingDiary) {
                        if let current {
                            BookView(lang: lang, book: current, hour: hour, pair: page, editing: editing,
                                     pageRemoval: store.archive.current?.pageRemoval(at: hour, page: page),
                                     friends: store.visibleArchive.joinedFriends,
                                     syncIssue: store.sharingAvailable ? store.syncIssues[current.id] : .notConfigured,
                                     action: handle)
                                .id([current.id.uuidString, String(contactsRevision)] + current.people.map { current.participantName($0, lang: lang) })
                                .navigationBarBackButtonHidden()
                                .diaryScreen(.diary)
                        }
                    }
                }
                .onAppear { libraryReady = true }
                .onDisappear { libraryReady = false }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if reviewingOnLaunch {
            DiaryConsentView(lang: lang, purpose: .renewal, onAccept: {
                store.acceptConsent()
                #if os(iOS)
                if store.appleAccount?.needsLogin == true && !enteredAsGuest { entry = .welcome }
                #endif
                reviewingOnLaunch = false
            }, onCancel: {
                queuedInvite = nil
                reviewingOnLaunch = false
            })
        } else {
            entryContent
        }
    }

    @ViewBuilder private var entryContent: some View {
        #if os(iOS)
        switch entry {
        case .checking:
            Theme.paper.ignoresSafeArea().overlay { ProgressView() }
        case .welcome:
            DiaryWelcome(store: store, lang: lang, selectLanguage: { language = $0.rawValue }, guest: {
                enteredAsGuest = true
                entry = .home
            }, signedIn: enterWithApple)
        case .profile:
            if let account = store.appleAccount, !account.needsLogin {
                DiaryProfileEditor(store: store, lang: lang, uid: account.uid, editing: false,
                                   done: enterWithApple, cancel: { entry = .home })
                    .id(account.uid)
            } else {
                ProgressView().onAppear { entry = .welcome }
            }
        case .home:
            libraryContent
        }
        #else
        libraryContent
        #endif
    }

    #if os(iOS)
    private func enterWithApple() {
        guard store.appleAccount?.needsLogin == false else { return }
        enteredAsGuest = false
        guard store.profileName != nil else { entry = .profile; return }
        entry = .home
        // The account is ready. Downloading photo collections can take much longer.
        Task {
            do {
                let count = try await store.restoreAppleBooks()
                if store.indexNeedsRetry {
                    feedback = restoreHint
                } else if count > 0 {
                    feedback = lang("동기화한 일기 \(count)권을 불러왔어요.", "同期した日記を\(count)冊復元しました。", "Restored \(lang.count(count, "synced diary", "synced diaries")).")
                }
            } catch {
                feedback = restoreHint
            }
        }
    }

    private var restoreHint: String {
        lang("설정에서 동기화한 일기를 다시 불러와 주세요.", "設定からもう一度同期した日記を復元してください。", "Try restoring your synced diaries again in Settings.")
    }
    #endif

    private var observedContent: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .task(id: canPrepareNotifications) {
            guard canPrepareNotifications else { return }
            await alerts.prepare()
        }
        .onChange(of: alerts.ready && scenePhase == .active) { _, ready in
            if ready { presentQueuedInvite() }
        }
        .onChange(of: language) { _, _ in analytics.action(.languageChange) }
        .task(id: notificationContext) {
            guard notificationContext != nil else { return }
            await alerts.refresh(store: store, lang: lang)
        }
        .onReceive(alerts.foregroundDelivery.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) {
            guard scenePhase == .active, entry == .home, !showingDiary, panel == nil || panel == .activity else { return }
            Task { await activityFeed.refresh(store: store) }
        }
        .task(id: readyAlert) {
            guard let target = readyAlert, let uid = store.activityUID else { return }
            // Let startup and the current SwiftUI update finish before changing navigation.
            await Task.yield()
            guard !Task.isCancelled, target == readyAlert, uid == store.activityUID else { return }
            // A push can only open a diary already bound to this account.
            guard store.book(target.id)?.sharing?.userID == uid else {
                alerts.route = nil
                feedback = lang("이 일기를 열 수 없어요.", "この日記は開けません。", "This diary is unavailable.")
                return
            }
            if target.photoID != nil {
                // An upload can arrive before local sync, or move to another page before the tap.
                do {
                    try await store.openShared(id: target.id, activityUID: uid)
                } catch {
                    guard !Task.isCancelled, target == readyAlert, uid == store.activityUID else { return }
                    alerts.route = nil
                    feedback = error.diaryMessage(lang)
                    return
                }
            }
            guard !Task.isCancelled, target == readyAlert, uid == store.activityUID else { return }
            alerts.route = nil
            guard let book = store.book(target.id), book.sharing?.userID == uid else { return }
            guard let position = target.position(in: book) else {
                feedback = lang("삭제된 사진이에요.", "この写真は削除されました。", "This photo was deleted.")
                return
            }
            openActivity(target.id, hour: position.hour, page: position.pair)
        }
        #endif
        .task(id: scenePhase == .active && entry == .home && !store.requiresConsent ? store.avatarOwnerID : nil) {
            guard scenePhase == .active, entry == .home, !store.requiresConsent, store.avatarOwnerID != nil else { return }
            try? await store.refreshBlockedUsers()
        }
        .onChange(of: store.blockedUsers) { _, _ in
            activityFeed.update(uid: nil, items: [], invitations: [])
            Task { await activityFeed.refresh(store: store) }
        }
        .task(id: avatarRequest) {
            guard let request = avatarRequest else { return }
            await store.refreshAvatars(focus: request.focus)
        }
        .onOpenURL { url in
            guard let token = DiaryLink.token(from: url.absoluteString) else {
                DiaryAnalytics.shared.action(.linkInvalid)
                return
            }
            DiaryAnalytics.shared.action(.inviteLinkOpen)
            queuedInvite = DiaryLink.url(token: token).absoluteString
            presentQueuedInvite()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .inactive { DiaryAnalytics.shared.background(phase == .background) }
            observeSharing()
        }
        .onChange(of: entry) { _, _ in
            observeSharing()
            presentQueuedInvite()
        }
        .onChange(of: store.unreadable) { _, unreadable in
            if !unreadable { presentQueuedInvite() }
        }
        .onChange(of: store.requiresConsent) { _, required in
            observeSharing()
            #if os(iOS)
            if !required {
                if store.appleAccount?.needsLogin == false && store.profileName == nil && entry == .home {
                    if panel == .sharing { queuedInvite = incomingInvite }
                    panel = nil
                    entry = .profile
                }
                if !store.accountBusy && entry != .checking {
                    Task { await store.checkAppleCredential() }
                }
            }
            #endif
        }
        .onChange(of: reviewingOnLaunch) { _, showing in
            if !showing { presentQueuedInvite() }
        }
        .onChange(of: store.appleAccount) { old, new in
            #if os(iOS)
            if new?.needsLogin == false {
                enteredAsGuest = false
                // Linking an existing guest from Settings follows the same setup as first sign-in.
                if entry == .home && !store.requiresConsent && store.profileName == nil {
                    panel = nil
                    showingDiary = false
                    entry = .profile
                }
            } else if entry == .profile {
                entry = .welcome
            }
            if old != nil && new == nil && store.deletionNotice == nil {
                showingDiary = false
                panel = nil
                enteredAsGuest = false
                entry = .welcome
            }
            #endif
            if new?.needsLogin == true && current?.sharing != nil {
                showingDiary = false
                if panel != .settings { panel = nil }
            }
            observeSharing()
        }
        .onChange(of: store.deletionNotice) { _, receipt in
            guard receipt != nil else { return }
            nextPanel = nil
            queuedInvite = nil
            incomingInvite = nil
            group = nil
            if panel == nil { deletionComplete = true }
            panel = nil
            showingDiary = false
            #if os(iOS)
            if store.appleAccountService != nil { entry = .welcome }
            #endif
        }
        .onChange(of: sharedFocus) { _, _ in observeSharing() }
        .onChange(of: store.activityUID) { _, uid in
            if activityFeed.uid != uid { activityFeed.update(uid: uid, items: [], invitations: []) }
        }
        .onChange(of: current?.id) { previous, _ in
            // A remote deletion must not redirect an open editor to the next book.
            guard showingDiary, let previous, store.book(previous) == nil else { return }
            showingDiary = false
            selectedHour = nil
            pair = 0
            editing = false
            changingTitle = false
            if panel != .library && panel != .settings && panel != .albumSettings { transition() }
        }
        .onDisappear { store.syncDriver.observe(store, foreground: false, focus: nil) }
        .onChange(of: current?.photos.map(\.id)) { _, ids in
            if panel == .photo, let focused, ids?.contains(focused) != true { transition() }
        }
    }

    var body: some View {
        observedContent
        .disabled(writingShot)
        .overlay { if writingShot && !camera { ProgressView() } }
        .overlay(alignment: .bottom) {
            if let feedback {
                Text(feedback).font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 17).padding(.vertical, 11)
                    .background(Theme.ink.opacity(0.94), in: Capsule())
                    .padding(.bottom, 12 + (showingDiary ? BookView.pageBarHeight : 0))
                    .allowsHitTesting(false)
            }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)); feedback = nil } catch {}
        }
        .sheet(item: $panel, onDismiss: {
            albumTarget = nil
            if store.deletionNotice != nil {
                // Present the confirmation after the settings sheet is offscreen.
                activityDestination = nil
                deletionComplete = true
                return
            }
            if let target = activityDestination {
                activityDestination = nil
                if panel == nil && entry == .home && store.activityUID == target.uid {
                    openActivity(target.id, hour: target.hour, page: target.page)
                }
                presentQueuedInvite()
            } else if cameraAfterDismiss {
                cameraAfterDismiss = false
                startCapture()
            } else if let nextPanel {
                self.nextPanel = nil
                panel = nextPanel
            } else { presentQueuedInvite() }
        }) { item in
            sheet(for: item)
                .modifier(SaveWarning(lang: lang, store: store, active: true))
                .environment(\.locale, lang.locale)
                .tint(Theme.teal)
                .preferredColorScheme(.light)
        }
        #if os(iOS)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if entry == .checking {
                try? await store.resumeAccountCleanup()
                guard !store.unreadable else { entry = .home; return }
                guard let client = store.appleAccountService else {
                    reviewingOnLaunch = store.requiresConsent && store.avatarOwnerID != nil
                    entry = .home
                    return
                }
                // Decide locally, without signing in anonymously or waiting on the network.
                do {
                    let account = try await client.appleAccount()
                    guard !Task.isCancelled else { return }
                    store.appleAccount = account
                    if store.requiresConsent && (account != nil || store.avatarOwnerID != nil || store.consentReceipt != nil) {
                        reviewingOnLaunch = true
                        entry = .home
                    } else if account?.needsLogin == false {
                        entry = store.profileName == nil ? .profile : .home
                    } else {
                        entry = enteredAsGuest ? .home : .welcome
                    }
                } catch {
                    entry = .welcome
                }
            }
            await store.checkAppleCredential()
        }
        .onChange(of: store.accountBusy) { _, busy in
            if !busy && store.needsCredentialCheck {
                Task { await store.checkAppleCredential() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await store.checkAppleCredential() }
        }
        .fullScreenCover(isPresented: $camera, onDismiss: {
            waitingForCameraDismissal = false
            if nextPanel == .today {
                nextPanel = nil
                if let cameraBookID { beginBookImport(cameraBookID) } else { beginTodayImport() }
            } else { presentQueuedInvite() }
        }) {
            QuickCameraView(lang: lang, target: cameraBookID.flatMap { store.book($0) }, onShot: { photo, time in
                pendingShot = (photo, time)
                saveShot()
            }, onLibrary: {
                nextPanel = .today
                camera = false
            }, onClose: { camera = false })
            .overlay { if writingShot { ProgressView().tint(.white) } }
            .environment(\.locale, lang.locale)
        }
        #endif
        #if os(macOS)
        .task {
            try? await store.resumeAccountCleanup()
            reviewingOnLaunch = store.requiresConsent && !store.unreadable && store.avatarOwnerID != nil
        }
        #endif
        .alert(lang("탈퇴가 완료됐어요", "アカウントを削除しました", "Account deleted"), isPresented: $deletionComplete) {
            Button(lang("확인", "閉じる", "OK")) { store.deletionNotice = nil }
        } message: {
            if store.deletionNotice?.manualRevocation == true {
                Text(lang("Apple 연결 해제를 확인하지 못했어요. 기기 설정 → Apple 계정 → Apple로 로그인에서 DiaryRoll 연결을 해제해 주세요.",
                          "Appleとの連携解除を確認できませんでした。端末の設定 → Apple Account → AppleでサインインからDiaryRollの連携を解除してください。",
                          "Apple revocation could not be confirmed. In Settings → Apple Account → Sign in with Apple, remove DiaryRoll."))
            } else {
                Text(lang("이 기기에 저장한 개인 일기는 그대로 남아 있어요.", "端末の個人の日記はそのまま残っています。", "Your private diaries are still on this device."))
            }
        }
        .alert(lang("장면 제목", "シーンのタイトル", "Scene title"), isPresented: $changingTitle) {
            TextField(lang("제목", "タイトル", "Title"), text: $titleDraft)
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) { DiaryAnalytics.shared.action(.sceneTitleCancel) }
            Button(lang("저장", "保存", "Save")) {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
                let saved = editScene { $0.title = title; $0.japanese = nil }
                DiaryAnalytics.shared.action(saved ? .sceneTitleSaved : .sceneTitleSaveFailed)
            }.disabled(!canRename)
        }
        .modifier(SaveWarning(lang: lang, store: store, active: panel == nil && !camera && !waitingForCameraDismissal,
                              retry: pendingShot == nil ? nil : saveShot, cancel: { pendingShot = nil }))
        .environment(\.diaryAvatars, store.avatars)
        .environment(\.locale, lang.locale)
        .tint(Theme.teal)
        .preferredColorScheme(.light)
    }

    #if os(iOS)
    private var canPrepareNotifications: Bool {
        entry != .checking && scenePhase == .active && !store.unreadable &&
            !store.accountBusy && !alerts.ready
    }

    private var readyAlert: DiaryAlertRoute? {
        guard entry == .home, libraryReady, scenePhase == .active, alerts.ready, !store.unreadable, !store.accountBusy,
              activityDestination == nil, store.activityUID != nil,
              panel == nil, nextPanel == nil, !changingTitle, !editing, !camera, !writingShot,
              !waitingForCameraDismissal, pendingShot == nil, queuedInvite == nil else { return nil }
        return alerts.route
    }

    private struct NotificationContext: Equatable {
        let uid: String?
        let shared: Bool
        let lang: Language
    }

    private var notificationContext: NotificationContext? {
        guard entry == .home, scenePhase == .active, alerts.ready, !store.unreadable, !store.accountBusy else { return nil }
        return NotificationContext(uid: !store.sharingAvailable ? nil : store.avatarOwnerID,
                                   shared: store.archive.books.contains { $0.sharing != nil }, lang: lang)
    }
    #endif

    private struct AvatarRequest: Equatable {
        var generation: Int
        var focus: UUID?
        var members: [UUID: [String: Int]]
    }

    private var avatarRequest: AvatarRequest? {
        guard entry == .home, scenePhase == .active, store.sharingAvailable,
              let uid = store.avatarOwnerID else { return nil }
        var members: [UUID: [String: Int]] = [:]
        let focus = sharedFocus
        for book in store.visibleArchive.books where book.sharing?.userID == uid && (focus == nil || book.id == focus) {
            members[book.id] = book.sharing?.people
        }
        return AvatarRequest(generation: store.avatarGeneration, focus: focus, members: members)
    }

    private var sharedFocus: UUID? {
        if let id = store.invitationBookID { return id }
        guard showingDiary, current?.sharing != nil else { return nil }
        return current?.id
    }

    private func observeSharing() {
        store.syncDriver.observe(store, foreground: !store.requiresConsent && entry == .home && scenePhase == .active, focus: sharedFocus)
    }

    // Keep a pending link until an active editor or camera finishes, without losing its draft.
    private func presentQueuedInvite() {
        #if os(iOS)
        guard alerts.ready, scenePhase == .active else { return }
        #endif
        guard entry == .home, !reviewingOnLaunch, !store.unreadable, let queuedInvite, panel == nil,
              !camera, pendingShot == nil, !writingShot else { return }
        incomingInvite = queuedInvite
        self.queuedInvite = nil
        panel = .sharing
    }

    private func transition(to destination: Panel? = nil) {
        nextPanel = destination
        panel = nil
    }

    private func open(_ id: UUID) {
        guard store.visibleArchive.books.contains(where: { $0.id == id }) else { return }
        if store.archive.activeID == id || store.commit({ $0.activeID = id }) {
            DiaryAnalytics.shared.action(.diaryOpened)
            selectedHour = nil; pair = 0; editing = false
            showingDiary = true
            transition()
        } else { DiaryAnalytics.shared.action(.diaryOpenFailed) }
    }

    private func openActivity(_ id: UUID, hour: Int?, page: Int?) {
        guard let uid = store.activityUID, store.book(id)?.sharing?.userID == uid else { return }
        open(id)
        if current?.id == id && showingDiary {
            selectedHour = hour
            pair = page ?? 0
        }
    }

    private func create(title: String, date: Date, people: [Int], place: String?) {
        guard DiaryPlace.isValid(place) else { return }
        let book = DiaryBook(title: title, date: date, people: people, place: DiaryPlace.normalized(place),
                             dayZone: TimeZone.current.identifier)
        if store.commit({ $0.insert(book) }) {
            DiaryAnalytics.shared.record(.diaryCreated(shared: false, hasPlace: book.place != nil))
            selectedHour = nil; pair = 0; editing = false
            showingDiary = true
            transition(to: .add)
        } else { DiaryAnalytics.shared.action(.newDiaryFailed) }
    }

    private func deletePrivateBook(_ id: UUID) {
        let deleted = store.deletePrivateAlbum(id)
        DiaryAnalytics.shared.action(deleted ? .albumDeleteSuccess : .albumDeleteFailed)
    }

    private func deletePage(_ target: DiaryPageRemoval) {
        // Use the latest archive. A sync may have moved photos while the alert was open.
        guard hour == target.hour, page == target.page, var updated = store.archive.current,
              updated.removePage(target) else {
            DiaryAnalytics.shared.action(.pageDeleteStale)
            feedback = lang("페이지가 바뀌었어요. 내용을 다시 확인해 주세요.",
                            "ページが更新されました。もう一度内容をご確認ください。", "This page has changed. Check it before trying again.")
            return
        }
        guard store.update({ $0 = updated }) else {
            DiaryAnalytics.shared.action(.pageDeleteFailed)
            return
        }
        DiaryAnalytics.shared.action(.pageDeleted)
        let next = updated.hours.first { $0 >= target.hour } ?? updated.hours.last ?? 0
        selectedHour = next
        let lastPage = updated.pageCount(at: next) - 1
        pair = next == target.hour ? min(target.page, lastPage) : (next < target.hour ? lastPage : 0)
        editing = false
        feedback = lang("페이지를 삭제했어요.", "ページを削除しました。", "Page deleted.")
    }

    private func startCapture() { launchCamera(bookID: nil) }

    private func launchCamera(bookID: UUID?) {
        cameraBookID = bookID
        #if os(iOS)
        waitingForCameraDismissal = true
        camera = true
        #else
        if let bookID { beginBookImport(bookID) } else { beginTodayImport() }
        #endif
    }

    private func beginTodayImport() {
        importingDay = .now
        panel = .today
    }

    private func beginBookImport(_ id: UUID) {
        guard current?.id == id else { return }
        importingDay = .now
        panel = .add
    }

    private func saveShot() {
        guard let shot = pendingShot, !writingShot else { return }
        writingShot = true
        Task {
            if let destination = await store.capture(shot.photo, at: shot.time, lang: lang, bookID: cameraBookID) {
                selectedHour = destination.hour
                pair = destination.pair
                editing = false
                showingDiary = true
                pendingShot = nil
                feedback = cameraBookID == nil ? lang("오늘 일기에 한 장 붙였어요", "今日の日記に一枚貼りました", "Photo added to today’s diary")
                    : lang("일기에 붙였어요", "日記に貼りました", "Photo added to the diary")
            } else { DiaryAnalytics.shared.action(.cameraSaveFailed) }
            writingShot = false
            camera = false
        }
    }

    private func importPhotos(_ drafts: [PhotoDraft], on day: Date? = nil) {
        if let destination = store.receive(drafts, on: day, lang: lang) {
            selectedHour = destination.hour
            pair = destination.pair
            editing = false
            showingDiary = true
            if let book = current, book.pagePhotos(at: destination.hour, page: destination.pair).count > 1 {
                feedback = lang("사진을 길게 눌러 자리를 바꿔 보세요", "写真を長押しして入れ替えられます", "Touch and hold a photo to move it")
            } else {
                feedback = lang("사진 \(drafts.count)장을 추가했어요", "写真を\(drafts.count)枚追加しました", "Added \(lang.count(drafts.count, "photo"))")
            }
            transition()
        } else { DiaryAnalytics.shared.action(.photoImportSaveFailed) }
    }

    private func showAlbumSettings(_ book: DiaryBook) {
        guard !book.isSample, store.visibleArchive.books.contains(where: { $0.id == book.id }) else { return }
        albumTarget = book
        panel = .albumSettings
    }

    @ViewBuilder private func sheet(for item: Panel) -> some View {
        switch item {
        case .activity:
            DiaryActivityView(lang: lang, store: store, feed: activityFeed,
                              close: { transition() }, open: { id, hour, page in
                guard panel == .activity, let uid = store.activityUID, uid == activityFeed.uid else { return }
                activityDestination = (uid, id, hour, page)
                transition()
            })
                .diarySheet()
        case .sharing, .members:
            SharingView(lang: lang, store: store, bookID: item == .members ? current?.id : nil,
                        incoming: item == .members ? nil : incomingInvite,
                        open: { id in
                            if showingDiary && current?.id == id && item == .members { transition() }
                            else { open(id) }
                        })
        case .newBook, .albumSettings:
            NavigationStack {
                LibraryEditor(lang: lang, store: store, openShared: open, book: item == .albumSettings ? albumTarget : nil,
                              day: newBookDay, fromDiary: showingDiary, create: create, cancel: { transition() })
            }
            .diarySheet()
        case .settings:
            SettingsSheet(store: store, lang: lang, selectLanguage: { language = $0.rawValue }, invite: {
                incomingInvite = nil
                transition(to: .sharing)
            }, openAlbum: { id in
                guard store.visibleArchive.joinedFriends[id] != nil else { return }
                group = CompanionGroup([id])
                transition(to: .library)
            })
        case .library:
            LibraryView(lang: lang, store: store, books: store.visibleArchive.books.map { $0.localized(lang) },
                        activeID: store.archive.activeID, group: $group, open: open,
                        create: create, delete: deletePrivateBook, capture: {
                            cameraAfterDismiss = true
                            transition()
                        }, shared: { id, count in
                            open(id)
                            feedback = lang("친구 \(count)명에게 초대를 보냈어요.", "友だち\(count)人に招待を送りました。", "Invited \(lang.count(count, "friend")).")
                        })
                .diarySheet()
        case .today:
            let destination = store.archive.bookForCapture(at: importingDay)
            let clock = Calendar.current.dateComponents([.hour, .minute], from: importingDay)
            PhotoInputView(lang: lang, people: [0],
                           defaultMinute: (clock.hour ?? 0) * 60 + (clock.minute ?? 0),
                           defaultDay: DiaryTimeline.day(of: importingDay),
                           destination: destination?.title ?? lang("오늘 일기", "今日の日記", "Today’s diary")) { drafts in
                importPhotos(drafts, on: importingDay)
            }
        default:
            if let book = current {
                activeSheet(item, book: book)
            }
        }
    }

    @ViewBuilder private func activeSheet(_ item: Panel, book: DiaryBook) -> some View {
        switch item {
        case .stationery:
            StationeryView(lang: lang, book: book) { style in
                if store.update({ $0.paperID = style.rawValue }) {
                    DiaryAnalytics.shared.action(.stationerySaved)
                    transition()
                } else { DiaryAnalytics.shared.action(.stationerySaveFailed) }
            }
        case .add:
            // A photo without metadata must not inherit yesterday's first photo time.
            let empty = book.photos.isEmpty && book.scenes.isEmpty
            let clock = Calendar.current.dateComponents([.hour, .minute], from: importingDay)
            PhotoInputView(lang: lang, people: book.isSample ? book.people : [0],
                           defaultMinute: empty ? book.startMinute : (clock.hour ?? 0) * 60 + (clock.minute ?? 0),
                           defaultDay: empty ? book.startDay : DiaryTimeline.day(of: importingDay),
                           destination: book.title,
                           remainingSharedSlots: book.sharing == nil ? nil : max(0, 200 - book.photos.count)) { drafts in importPhotos(drafts) }
        case .recap:
            RecapView(lang: lang, book: book, onPick: { id in store.update { $0.pick(id) } })
        case .export:
            PageExportView(lang: lang, book: book, hour: hour, page: page)
        case .note:
            NoteSheet(lang: lang, book: book,
                      notes: book.pageNotes(at: noteHour, page: notePage),
                      initialNote: focusedNote, canAdd: book.sharing == nil || book.scene(at: noteHour).notes.count < 32,
                      save: { note in
                var added = false
                var edited = false
                if store.update({ diary in
                    diary.edit(noteHour) { scene in
                        if let i = scene.notes.firstIndex(where: { $0.id == note.id }) {
                            guard diaryOwnerAllowed(scene.notes[i], in: book) else { return }
                            let before = scene.notes[i]
                            scene.notes[i].body = note.body
                            scene.notes[i].person = note.person
                            scene.notes[i].japanese = nil
                            edited = scene.notes[i] != before
                        } else {
                            var placed = note
                            placed.page = notePage
                            scene.notes.append(placed)
                            added = true
                        }
                    }
                }) {
                    if added && !book.isSample { DiaryAnalytics.shared.record(.noteAdded(shared: book.sharing != nil)) }
                    if edited { DiaryAnalytics.shared.action(.noteEdited) }
                    selectedHour = noteHour; pair = notePage; transition()
                } else { DiaryAnalytics.shared.action(.noteSaveFailed) }
            }, remove: { id in
                var deleted = false
                let saved = store.update { diary in
                    diary.edit(noteHour) { scene in
                        let count = scene.notes.count
                        scene.notes.removeAll { $0.id == id && diaryOwnerAllowed($0, in: book) }
                        deleted = scene.notes.count < count
                    }
                }
                DiaryAnalytics.shared.action(saved && deleted ? .noteDeleted : .noteDeleteFailed)
            })
        case .photo:
            if let photo = book.photos.first(where: { $0.id == focused }) {
                DetailSheet(lang: lang, book: book, photo: photo, place: Binding(get: {
                    current?.photos.first { $0.id == photo.id }?.place ?? ""
                }, set: { value in
                    guard let active = current, active.id == book.id,
                          let shot = active.photos.first(where: { $0.id == photo.id }),
                          active.canEditPhoto(shot), shot.place != DiaryPlace.normalized(value) else { return }
                    if store.update({ $0.setPhotoPlace(value, for: shot.id) }) {
                        DiaryAnalytics.shared.action(.photoPlaceChanged)
                    }
                }), pick: {
                    if toggleStar(photo.id) { transition() }
                }, retime: { minute, day in
                    guard let active = current, active.id == book.id else { return }
                    let offset = DiaryTimeline.days(from: active.startDay, to: day)
                    guard store.update({ $0.retime(photo.id, minute: minute, dayOffset: offset) }),
                          let updated = current?.photos.first(where: { $0.id == photo.id }),
                          updated.minute == minute, (updated.dayOffset ?? 0) == offset,
                          let destination = current?.spread(for: photo.id) else {
                        DiaryAnalytics.shared.action(.photoRetimeFailed)
                        return
                    }
                    if photo.timelineMinute != updated.timelineMinute {
                        DiaryAnalytics.shared.action(.photoRetimed)
                    }
                    selectedHour = destination.hour
                    pair = destination.pair
                    transition()
                }, remove: {
                    guard deletePhoto(photo.id) else { return }
                    pair = page
                    transition()
                })
            }
        default: EmptyView()
        }
    }

    private func diaryOwnerAllowed(_ note: DiaryNote, in book: DiaryBook) -> Bool {
        book.sharing == nil || note.person == 0
    }

    private func openNotes(_ id: UUID? = nil) {
        focusedNote = id
        notePage = page
        noteHour = hour
        panel = .note
    }

    @discardableResult private func editScene(_ change: (inout DiaryScene) -> Void) -> Bool {
        let slot = hour
        return store.update { $0.edit(slot, change) }
    }

    private func deletePhoto(_ id: UUID) -> Bool {
        var deleted = false
        let saved = store.update { deleted = $0.remove(id) != nil }
        DiaryAnalytics.shared.action(saved && deleted ? .photoDeleted : .photoDeleteFailed)
        return saved
    }

    @discardableResult private func toggleStar(_ id: UUID) -> Bool {
        guard let photo = current?.photos.first(where: { $0.id == id }),
              store.update({ $0.pick(id) }) else {
            DiaryAnalytics.shared.action(.photoStarFailed)
            return false
        }
        DiaryAnalytics.shared.action(photo.isPick ? .photoUnstarred : .photoStarred)
        feedback = photo.isPick ? lang("별표를 뗐어요", "星を外しました", "Star removed") : lang("별표를 붙였어요", "星をつけました", "Photo starred")
        return true
    }

    private func handle(_ action: DiaryAction) {
        let analytics = DiaryAnalytics.shared
        switch action {
        case .home:
            analytics.action(.diaryHome)
            group = nil
            editing = false
            feedback = nil
            showingDiary = false
        case .library:
            analytics.action(.diaryLibrary)
            if let current, group?.matches(current) != true { group = nil }
            panel = .library
        case .companions:
            analytics.action(.diaryCompanions)
            panel = .members
        case .albumSettings:
            analytics.action(.diaryAlbumSettings)
            if let current { showAlbumSettings(current) }
        case .capture:
            analytics.action(.diaryCapture)
            if let current, current.sharing != nil, current.photos.count >= 200 {
                analytics.action(.diaryPhotoLimit)
                feedback = lang("한 일기에 사진을 200장까지 넣을 수 있어요.", "一冊に写真を200枚まで追加できます。", "You can add up to 200 photos per diary.")
            } else { launchCamera(bookID: current?.isSample == false ? current?.id : nil) }
        case .stationery:
            analytics.action(.diaryStationery)
            panel = .stationery
        case .recap:
            analytics.action(.diaryRecap)
            panel = .recap
        case .note:
            analytics.action(.diaryNote)
            openNotes()
        case .editNote(let id):
            analytics.action(.diaryEditNote)
            openNotes(id)
        case .moveNote(let note):
            guard let book = current, let x = note.x, let y = note.y else { return }
            let destination = page
            var moved = false
            let saved = editScene { scene in
                guard let i = scene.notes.firstIndex(where: { $0.id == note.id }),
                      diaryOwnerAllowed(scene.notes[i], in: book) else { return }
                let before = scene.notes[i]
                scene.notes[i].move(x: x, y: y, page: destination)
                moved = scene.notes[i] != before
            }
            if moved { analytics.action(saved ? .noteMoved : .noteMoveFailed) }
        case .add:
            analytics.action(.diaryImport)
            if current?.isSample == true { beginTodayImport() }
            else if let id = current?.id { beginBookImport(id) }
        case .export:
            analytics.action(.diaryExport)
            panel = .export
        case .edit:
            analytics.action(.sceneTitleOpen)
            titleDraft = current?.scene(at: hour).title ?? ""
            changingTitle = true
        case .pagePlace(let id, let position, let value):
            guard let book = current, book.id == id, hour == position.hour, page == position.pair,
                  book.pagePlace(at: position.hour, page: position.pair) != DiaryPlace.normalized(value) else { return }
            var applied = false
            if store.update({ applied = $0.setPagePlace(value, at: position.hour, page: position.pair) }), applied {
                analytics.action(.pagePlaceChanged)
            }
        case .photo(let id):
            analytics.action(.diaryPhotoOpen)
            focused = id; panel = .photo
        case .swapPhotos(let first, let second):
            let (slot, sheet) = (hour, page)
            var swapped = false
            let saved = store.update { swapped = $0.swapPhotos(first, second, at: slot, page: sheet) }
            analytics.action(saved && swapped ? .photoSwapped : .photoSwapFailed)
        case .removePhoto(let id):
            if deletePhoto(id) { pair = page }
        case .removePage(let target): deletePage(target)
        case .removeBook(let id): deletePrivateBook(id)
        case .pick(let id): toggleStar(id)
        case .show(let key, let page):
            selectedHour = key; pair = page; editing = false
        case .stickers:
            editing.toggle()
            analytics.action(editing ? .stickersOpen : .stickersClose)
        case .stick(let kind):
            guard let current else { return }
            analytics.action(.stickerSelect)
            if current.sharing != nil, current.scene(at: hour).stickers.count >= 32 {
                analytics.action(.stickerLimit)
                feedback = lang("한 시간에 스티커를 32개까지 붙일 수 있어요.", "1時間にシールを32枚まで貼れます。", "You can add up to 32 stickers per hour.")
                return
            }
            let saved = editScene { scene in
                let points = [(0.46, 0.82), (0.69, 0.23), (0.2, 0.58), (0.81, 0.7), (0.23, 0.2), (0.52, 0.52)]
                let point = points[scene.stickers.count % points.count]
                scene.stickers.append(DiarySticker(kind: kind, x: point.0, y: point.1))
            }
            if saved && !current.isSample { DiaryAnalytics.shared.record(.stickerAdded(shared: current.sharing != nil)) }
            if !saved { analytics.action(.stickerSaveFailed) }
        case .move(let sticker):
            var moved = false
            let saved = editScene { scene in
                if let i = scene.stickers.firstIndex(where: { $0.id == sticker.id }) {
                    moved = scene.stickers[i] != sticker
                    scene.stickers[i] = sticker
                }
            }
            if moved { analytics.action(saved ? .stickerMoved : .stickerMoveFailed) }
        case .unstick(let id):
            var removed = false
            let saved = editScene { scene in
                let count = scene.stickers.count
                scene.stickers.removeAll { $0.id == id }
                removed = scene.stickers.count < count
            }
            analytics.action(saved && removed ? .stickerRemoved : .stickerRemoveFailed)
        }
    }
}
