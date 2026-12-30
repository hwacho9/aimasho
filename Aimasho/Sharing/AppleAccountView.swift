#if os(iOS)
import AuthenticationServices
import CryptoKit
import SwiftUI

struct AppleChallenge {
    let nonce = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    let state = UUID().uuidString
    let mode: AppleLoginMode

    var digest: String {
        SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension DiaryStore {
    func checkAppleCredential() async {
        guard let client = appleClient else { return }
        if accountBusy { needsCredentialCheck = true; return }
        needsCredentialCheck = false
        do {
            appleAccount = try await client.appleAccount()
            guard let account = appleAccount, !account.needsLogin else { return }
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uiTestDiary") && arguments.contains("-uiTestProfile") { return }
            #endif
            let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: account.user)
            if accountBusy { needsCredentialCheck = true; return }
            guard appleAccount == account else { return }
            switch state {
            case .revoked, .notFound:
                accountBusy = true
                defer { accountBusy = false; syncDriver.resume(self) }
                await syncDriver.suspend()
                await DiaryNotifications.shared.disconnect()
                try await client.invalidateApple(user: account.user)
                appleAccount = try await client.appleAccount()
                PendingInvites.shared.clear()
            case .authorized:
                indexSharedBooks()
                if profileName != nil { try await refreshProfile(uid: account.uid) }
            default: break
            }
        } catch {
            // An offline check is not evidence of revocation. Retry on activation.
        }
    }
}

// Present from the host screen. A Section inside a lazy settings Form can have
// multiple presenters or lose its presentation while the sheet is opening.
extension View {
    func appleConsentSheet(_ presented: Binding<Bool>, store: DiaryStore, lang: Language) -> some View {
        sheet(isPresented: presented) {
            DiaryConsentView(lang: lang, purpose: store.appleAccount == nil ? .apple : .renewal, onAccept: {
                store.acceptConsent()
                presented.wrappedValue = false
            }, onCancel: { presented.wrappedValue = false })
        }
    }
}

struct AppleAccountSection: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let showConsent: () -> Void
    var signedIn: (() -> Void)? = nil
    @State private var challenge: AppleChallenge?
    @State private var notice: AccountNotice?
    @State private var consent = false
    @State private var recovering = false
    @State private var confirmLogout = false
    @State private var ready = false
    @State private var processing = false
    @State private var reauthenticate = false

    private var mode: AppleLoginMode? { try? store.appleMode(account: store.appleAccount) }
    private var needsConsent: Bool {
        if case .link = mode { return true }
        return false
    }

    @ViewBuilder private var controls: some View {
        Group {
            if store.appleAccountService == nil {
                Label(lang("이 빌드에서는 기기에만 저장해요.", "このビルドでは端末にのみ保存します。", "This version saves diaries only on this device."),
                      systemImage: "iphone")
                    .accessibilityIdentifier("account.unconfigured")
            } else if !ready {
                if notice == nil { ProgressView() }
                else {
                    Button(lang("다시 시도", "再試行", "Try again")) {
                        DiaryAnalytics.shared.action(.accountRetry)
                        Task { await prepare() }
                    }
                }
            } else if signedIn != nil && processing {
                EmptyView()
            } else if let account = store.appleAccount, !account.needsLogin && !reauthenticate {
                Label(lang("Apple로 로그인됨", "Appleでサインイン済み", "Signed in with Apple"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("account.connected")
                if store.requiresConsent {
                    reviewButton
                } else {
                    Button {
                        DiaryAnalytics.shared.action(.accountRestore)
                        Task { await restore(manual: true) }
                    } label: {
                        Label(lang("동기화한 일기 불러오기", "同期した日記を復元", "Restore synced diaries"), systemImage: "icloud.and.arrow.down")
                    }.accessibilityIdentifier("account.restore")
                }
                Button(lang("로그아웃", "サインアウト", "Sign out"), role: .destructive) {
                    DiaryAnalytics.shared.action(.accountLogoutPrompt)
                    confirmLogout = true
                }
                .accessibilityIdentifier("account.logout")
            } else if store.requiresConsent {
                reviewButton
            } else if let mode {
                if needsConsent {
                    Picker(lang("계정 연결", "アカウント連携", "Link account"), selection: Binding(
                        get: { recovering },
                        set: { value in
                            if value != recovering { DiaryAnalytics.shared.action(value ? .accountRecoverMode : .accountLinkMode) }
                            recovering = value
                        }
                    )) {
                        Text(lang("처음 연결", "初めて連携", "First time")).tag(false)
                        Text(lang("이미 연결했어요", "連携済み", "Already linked")).tag(true)
                    }.pickerStyle(.segmented)
                    if recovering {
                        Text(lang("이 일기에 연결한 Apple 계정으로 로그인해 주세요.",
                                  "この日記に連携したAppleアカウントでサインインしてください。",
                                  "Sign in with the Apple Account linked to this synced diary."))
                    } else {
                        Toggle(lang("이 기기에서 동기화한 일기를 Apple 계정에 연결할게요.",
                                    "この端末で同期した日記をAppleアカウントに連携します。",
                                    "Link the synced diaries on this device to my Apple Account."),
                               isOn: Binding(get: { consent }, set: { value in
                                   DiaryAnalytics.shared.action(.accountLinkToggle)
                                   consent = value
                               }))
                            .accessibilityIdentifier("account.consent")
                    }
                } else if store.appleAccount != nil {
                    Text(lang("같은 Apple 계정으로 다시 로그인해 주세요.", "同じAppleアカウントでもう一度サインインしてください。",
                              "Sign in again with the same Apple Account."))
                }
                SignInWithAppleButton(.continue) { request in
                    DiaryAnalytics.shared.action(.accountLoginStart)
                    let selected: AppleLoginMode
                    if recovering, case .link(let uid) = mode { selected = .recover(uid: uid) }
                    else { selected = mode }
                    let value = AppleChallenge(mode: selected)
                    challenge = value
                    request.nonce = value.digest
                    request.state = value.state
                    request.requestedScopes = []
                } onCompletion: { result in
                    let value = challenge
                    challenge = nil
                    switch result {
                    case .success(let authorization):
                        guard let value, let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                              credential.state == value.state,
                              let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                            DiaryAnalytics.shared.action(.accountLoginFailed)
                            notice = .loginFailure
                            return
                        }
                        let proof = AppleProof(user: credential.user, identityToken: token, nonce: value.nonce)
                        Task { await connect(proof, mode: value.mode) }
                    case .failure(let error):
                        if (error as? ASAuthorizationError)?.code == .canceled {
                            DiaryAnalytics.shared.action(.accountLoginCancel)
                        } else {
                            DiaryAnalytics.shared.action(.accountLoginFailed)
                            notice = .loginFailure
                        }
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .id(lang)
                .frame(height: signedIn == nil ? 48 : 54)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .disabled(needsConsent && !recovering && !consent)
                .accessibilityIdentifier("account.apple")
            } else {
                Text(lang("기존 일기의 계정을 확인할 수 없어요.", "既存の日記のアカウントを確認できません。",
                          "We couldn’t verify the account for your existing diaries."))
            }
            if store.restoringBooks {
                ProgressView(lang("동기화한 일기를 불러오고 있어요.", "同期した日記を復元しています。", "Restoring synced diaries…"))
            } else if processing { ProgressView() }
            if let notice {
                Text(notice.text(in: lang)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("account.notice")
            }
        }
    }

    private var reviewButton: some View {
        Button(action: showConsent) {
            Text(store.appleAccount == nil
                 ? lang("로그인·가입 시작하기", "ログイン・新規登録へ", "Sign in or create an account")
                 : lang("약관 확인하기", "規約を確認", "Review terms"))
                .font(.system(.body, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(ActionPill(tint: Theme.teal))
        .accessibilityIdentifier("account.start")
    }

    var body: some View {
        Group {
            if signedIn != nil {
                VStack(spacing: 14) { controls }
            } else {
                Section {
                    controls
                } header: {
                    Text(lang("내 계정", "アカウント", "Account"))
                } footer: {
                    if store.appleAccountService != nil {
                        Text(lang("다른 기기에서는 동기화한 일기만 복원할 수 있어요. 앱을 삭제하면 기기에만 저장한 일기는 지워져요.",
                                  "ほかの端末で復元できるのは同期した日記だけです。アプリを削除すると、この端末だけに保存した日記は消えます。",
                                  "Only synced diaries can be restored on another device. Deleting the app erases diaries stored only on this device."))
                    }
                }
            }
        }
        .disabled(processing || store.accountBusy)
        .confirmationDialog(lang("이 기기에서 로그아웃할까요?", "この端末でサインアウトしますか？", "Sign out on this device?"),
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(lang("로그아웃", "サインアウト", "Sign out"), role: .destructive) {
                DiaryAnalytics.shared.action(.accountLogoutConfirm)
                Task {
                    processing = true
                    defer { processing = false }
                    do {
                        try await store.disconnectApple()
                        DiaryAnalytics.shared.action(.accountLogoutSuccess)
                        consent = false
                        recovering = false
                        notice = nil
                    } catch AppleLoginError.pendingEdits {
                        DiaryAnalytics.shared.action(.accountLogoutFailed)
                        notice = .pendingEdits
                    } catch {
                        DiaryAnalytics.shared.action(.accountLogoutFailed)
                        notice = .logoutFailure
                    }
                }
            }
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                DiaryAnalytics.shared.action(.accountLogoutCancel)
            }
        } message: {
            let draftHint = store.hasHiddenPendingEdits
                ? lang("\n\n차단으로 숨겨진 일기의 미전송 사진과 글은 이 기기에 개인 일기로 남아요.",
                       "\n\nブロックで非表示になった日記の未送信の写真や文章は、個人の日記としてこの端末に残ります。",
                       "\n\nUnsent photos and text in hidden diaries will stay on this device as private drafts.") : ""
            Text(lang("이 기기에만 저장한 일기는 남아요. 동기화된 일기는 이 기기에서 지워져요. 같은 계정으로 복원하면 사진 화질이 낮아질 수 있어요. 필요한 원본은 미리 보관해 주세요.",
                      "この端末だけに保存した日記は残ります。同期した日記はこの端末から削除されます。同じアカウントで復元すると写真の画質が下がる場合があります。必要な原本は先に保存してください。",
                      "Diaries stored only on this device will stay here. Signing out removes local copies of synced diaries. Photos restored with the same account may be lower quality, so save any originals you need first.") + draftHint)
        }
        .task { await prepare() }
    }

    @MainActor private func prepare() async {
        notice = nil
        do {
            store.appleAccount = try await store.appleAccountService?.appleAccount()
            ready = true
            if store.indexNeedsRetry && !store.restoringBooks { notice = .retry }
            if !store.requiresConsent, store.appleAccount?.needsLogin == false { signedIn?() }
        } catch {
            notice = .loginFailure
        }
    }

    // An account operation can finish while the user is choosing another language.
    private enum AccountNotice {
        case loginFailure, logoutFailure, pendingEdits, conflict, disabled, retry, restored(Int)

        func text(in lang: Language) -> String {
            switch self {
            case .loginFailure:
                return lang("Apple 로그인에 실패했어요. 기기의 Apple 계정과 연결 상태를 확인해 주세요.",
                            "サインインできませんでした。端末のAppleアカウントと接続を確認してください。",
                            "Sign-in failed. Check your Apple Account and internet connection.")
            case .logoutFailure:
                return lang("로그아웃하지 못했어요. 연결 상태를 확인해 주세요.",
                            "サインアウトできませんでした。接続を確認してください。",
                            "Couldn’t sign out. Check your connection and try again.")
            case .pendingEdits:
                return lang("아직 동기화하지 못한 변경이 있어요. 동기화 후 다시 시도해 주세요.",
                            "未送信の変更があります。同期してからもう一度お試しください。",
                            "Some changes are still pending. Try again after they sync.")
            case .conflict:
                return lang("이미 다른 계정과 연결되어 있어요. 기존 일기는 그대로 유지했어요.",
                            "別のアカウントに連携済みです。今の日記はそのまま残っています。",
                            "This diary is already linked to another account. Your synced diaries haven’t changed.")
            case .disabled:
                return lang("Apple 로그인 설정이 완료되지 않았어요.", "Appleサインインの設定が完了していません。",
                            "Sign in with Apple hasn’t been set up yet.")
            case .retry:
                return lang("동기화한 일기를 모두 불러오지 못했어요. 불러오기를 다시 눌러 주세요.",
                            "まだ復元していない日記があります。もう一度「同期した日記を復元」を押してください。",
                            "Some diaries couldn’t be restored. Tap “Restore synced diaries” to try again.")
            case .restored(0):
                return lang("동기화한 일기 목록이 최신 상태예요.", "同期した日記は最新です。", "Your synced diaries are up to date.")
            case let .restored(count):
                return lang("동기화한 일기 \(count)권을 불러왔어요.", "同期した日記を\(count)冊復元しました。",
                            "Restored \(lang.count(count, "synced diary", "synced diaries")).")
            }
        }
    }

    @MainActor private func connect(_ proof: AppleProof, mode: AppleLoginMode) async {
        processing = true
        defer { processing = false }
        do {
            try await store.connectApple(proof, mode: mode)
            DiaryAnalytics.shared.action(.accountLoginSuccess)
            reauthenticate = false
            consent = false
            if let signedIn { signedIn() }
            else if store.profileName != nil { await restore() }
        } catch AppleLoginError.conflict {
            DiaryAnalytics.shared.action(.accountLoginFailed)
            notice = .conflict
        } catch AppleLoginError.disabled {
            DiaryAnalytics.shared.action(.accountLoginFailed)
            notice = .disabled
        } catch {
            DiaryAnalytics.shared.action(.accountLoginFailed)
            notice = .loginFailure
        }
    }

    @MainActor private func restore(manual: Bool = false) async {
        processing = true
        defer { processing = false }
        do {
            let count = try await store.restoreAppleBooks()
            if manual { DiaryAnalytics.shared.action(store.indexNeedsRetry ? .accountRestoreFailed : .accountRestoreSuccess) }
            notice = store.indexNeedsRetry ? .retry : .restored(count)
        } catch DiaryServiceError.authentication {
            if manual { DiaryAnalytics.shared.action(.accountRestoreFailed) }
            reauthenticate = true
            notice = .loginFailure
        } catch {
            if manual { DiaryAnalytics.shared.action(.accountRestoreFailed) }
            notice = .retry
        }
    }
}

struct DiaryProfileEditor: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let uid: String
    let editing: Bool
    let done: () -> Void
    let cancel: () -> Void
    var edits = DiaryFormEdits()
    @State private var name = ""
    @State private var avatar: DiaryAvatar?
    @State private var initialAvatar: DiaryAvatar?
    @State private var preparingImage = false
    @State private var loading = true
    @State private var saving = false
    @State private var lookupFailed = false
    @State private var saveFailed = false

    private var valid: String? { DiaryProfile.validName(name) }

    var body: some View {
        GeometryReader { size in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Brand()
                        Spacer()
                        if editing {
                            Button(lang("취소", "キャンセル", "Cancel")) {
                                DiaryAnalytics.shared.action(.profileCancel)
                                cancel()
                            }
                            .disabled(saving)
                            .accessibilityIdentifier("profile.cancel")
                        }
                    }
                    Spacer(minLength: 0)
                    if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if lookupFailed {
                        Text(lang("이름을 불러오지 못했어요. 연결 상태를 확인해 주세요.",
                                  "名前を読み込めませんでした。接続を確認してください。",
                                  "Couldn’t load your name. Check your connection."))
                        Button(lang("다시 시도", "再試行", "Try again")) {
                            DiaryAnalytics.shared.action(.profileRetry)
                            Task { await prepare() }
                        }
                        .buttonStyle(ActionPill(tint: Theme.teal))
                    } else {
                        fields
                    }
                    if !editing && (lookupFailed || saveFailed) && !saving {
                        Button(lang("나중에 설정에서 다시 시도", "あとで設定から再試行", "Try later in Settings")) {
                            DiaryAnalytics.shared.action(.profileSkip)
                            cancel()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Spacer(minLength: 0)
                }
                .padding(22)
                .frame(maxWidth: 500, minHeight: size.size.height)
                .frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !loading && !lookupFailed {
                saveButton.frame(maxWidth: 456)
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .frame(maxWidth: .infinity).background(Theme.paper)
            }
        }
        .foregroundStyle(Theme.ink)
        .background { Theme.paper.overlay { PaperTexture(grid: true).opacity(0.6) }.ignoresSafeArea() }
        .interactiveDismissDisabled(saving)
        .diaryScreen(editing ? .profileEditor : .profileSetup)
        .task { await prepare() }
        .onChange(of: store.avatars[0]) { _, latest in
            guard !loading, !saving, !preparingImage, avatar == initialAvatar else { return }
            initialAvatar = latest
            avatar = latest
        }
    }

    @ViewBuilder private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editing ? lang("내 프로필 수정", "プロフィールを編集", "Edit profile")
                 : lang("내 프로필 만들기", "プロフィールを作ろう", "Create your profile"))
                .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(editing
                 ? lang("새 이름은 앞으로 참여할 일기에, 아이콘은 기존 일기에도 표시돼요.",
                        "新しい名前はこれから参加する日記に、アイコンは今までの日記にも反映されます。",
                        "Your new name will appear in diaries you join from now on. Your icon will also update in existing diaries.")
                 : lang("친구에게 보일 이름을 적고 원하는 아이콘을 골라 보세요.",
                        "友だちに表示する名前を入力して、好きなアイコンを選ぼう。",
                        "Choose the name and icon your friends will see."))
                .font(.subheadline).foregroundStyle(Theme.muted).lineSpacing(3)
        }
        HStack {
            TextField(lang("이름 또는 별명", "名前またはニックネーム", "Name or nickname"), text: edits.track($name, .profileNameInput))
                .font(.title3.weight(.semibold)).autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("profile.name")
            Text("\(CompanionDirectory.normalized(name).count) / \(CompanionDirectory.nameLimit)")
                .font(.footnote.monospacedDigit()).foregroundStyle(valid == nil && !name.isEmpty ? Theme.coral : Theme.muted)
        }
        .padding(20).background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .top) { Tape(left: true).frame(width: 65, height: 15).offset(y: -7) }
        .disabled(saving)
        DiaryAvatarPicker(lang: lang, selection: $avatar, loading: $preparingImage)
            .disabled(saving)
        if saveFailed {
            Text(lang("저장하지 못했어요. 연결을 확인하고 다시 시도해 주세요.",
                      "保存できませんでした。接続を確認して再度お試しください。",
                      "Couldn’t save your profile. Check your connection and try again.")).font(.subheadline)
        } else if !name.isEmpty && valid == nil {
            Text(lang("이름을 1~12자로 입력해 주세요.", "名前を1〜12文字で入力してください。", "Enter a name with 1–12 characters.")).font(.subheadline)
        }
    }

    private var saveButton: some View {
        Button(action: save) {
            HStack {
                if saving { ProgressView().tint(.white) }
                Text(editing ? lang("저장", "保存", "Save") : lang("이 프로필로 시작하기", "このプロフィールで始める", "Get started"))
            }.frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(ActionPill(tint: Theme.teal))
        .disabled(saving || preparingImage || store.accountBusy || valid == nil)
        .accessibilityIdentifier("profile.save")
    }

    private func prepare() async {
        loading = true
        lookupFailed = false
        defer { loading = false }
        do {
            if store.profileName == nil { try await store.refreshProfile(uid: uid) }
            guard !Task.isCancelled, store.appleAccount?.uid == uid else { return }
            if let existing = store.profileName {
                if editing { name = existing } else { done() }
            }
            initialAvatar = store.avatars[0]
            avatar = initialAvatar
        } catch { lookupFailed = true }
    }

    private func save() {
        guard let valid, !saving, !preparingImage, !store.accountBusy else { return }
        DiaryAnalytics.shared.action(.profileSave)
        saving = true
        saveFailed = false
        Task {
            defer { saving = false }
            do {
                if valid != store.profileName { try await store.saveProfileName(valid, uid: uid) }
                guard store.appleAccount?.uid == uid else { return }
                if avatar != initialAvatar {
                    DiaryAnalytics.shared.action(.profileAvatarSave)
                    store.chooseAvatar(avatar, uid: uid)
                }
                DiaryAnalytics.shared.action(.profileSaveSuccess)
                done()
            } catch {
                DiaryAnalytics.shared.action(.profileSaveFailed)
                saveFailed = true
            }
        }
    }
}

struct DiaryWelcome: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let selectLanguage: (Language) -> Void
    let guest: () -> Void
    let signedIn: () -> Void
    @State private var document: DiaryLegalDocument?
    @State private var reviewing = false

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Brand()
                        Spacer()
                        LanguagePicker(lang: lang, select: selectLanguage, compact: true)
                            .accessibilityIdentifier("welcome.language")
                    }
                    Spacer(minLength: 24)
                    WelcomePhotos()
                        .aspectRatio(1.32, contentMode: .fit)
                        .frame(maxWidth: min(400, bounds.size.height * 0.5))
                    Spacer(minLength: 28)
                    VStack(spacing: 10) {
                        Text(lang("우리의 사진 일기", "みんなの写真日記", "Our photo diary"))
                            .font(.largeTitle.weight(.heavy))
                            .tracking(-1)
                            .background(alignment: .bottom) {
                                Capsule().fill(Theme.gold.opacity(0.45))
                                    .frame(height: 11).rotationEffect(.degrees(-2))
                            }
                            .accessibilityAddTraits(.isHeader)
                        Text(lang("같은 날, 서로 다른 시선으로 찍은 사진을\n한 권의 일기에 모아 보세요.",
                                  "同じ日にみんなが撮った写真を\n一冊の日記にまとめよう。",
                                  "Bring everyone’s photos from the day\ntogether in one diary."))
                            .font(.body).foregroundStyle(Theme.muted).lineSpacing(4)
                    }
                    Spacer(minLength: 34)
                    if store.appleAccount == nil && !store.archive.books.contains(where: { $0.sharing != nil }) {
                        Text(lang("Apple로 로그인하거나 새로 가입할 수 있어요.", "Appleでログイン・新規登録できます。",
                                  "Sign in or create an account with Apple."))
                            .font(.subheadline).foregroundStyle(Theme.muted)
                            .padding(.bottom, 12)
                    }
                    AppleAccountSection(store: store, lang: lang, showConsent: { reviewing = true }, signedIn: signedIn)
                    Button {
                        DiaryAnalytics.shared.action(.welcomeGuest)
                        guest()
                    } label: {
                        Text(lang("로그인 없이 시작하기", "ログインせずに始める", "Continue as a guest"))
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .disabled(store.accountBusy)
                    .accessibilityIdentifier("welcome.guest")
                    .padding(.top, 6)
                    HStack(spacing: 18) {
                        ForEach([DiaryLegalDocument.terms, .privacy], id: \.self) { item in
                            Button(item.title(lang)) { document = item }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("welcome.\(item.rawValue)")
                        }
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.teal)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 26)
                .padding(.vertical, 16)
                .frame(maxWidth: 500, minHeight: bounds.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { Theme.paper.overlay { PaperTexture(grid: true).opacity(0.65) }.ignoresSafeArea() }
        .diaryScreen(.welcome)
        .appleConsentSheet($reviewing, store: store, lang: lang)
        .sheet(item: $document) { item in
            NavigationStack {
                DiaryLegalReader(document: item, lang: lang)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(lang("닫기", "閉じる", "Close")) { document = nil }
                        }
                    }
            }
            .diarySheet()
        }
    }
}

private struct WelcomePhotos: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            ZStack {
                VStack(spacing: 0) {
                    PhotoFiles.image("friends")?.resizable().scaledToFill()
                        .frame(width: w * 0.66, height: w * 0.46).clipped()
                    Text("Kamakura, 8.29")
                        .font(.custom("Noteworthy-Bold", fixedSize: w * 0.044))
                        .foregroundStyle(Theme.teal)
                        .frame(width: w * 0.59, height: w * 0.093, alignment: .leading)
                }
                .padding(w * 0.023).background(.white)
                .shadow(color: Theme.ink.opacity(0.16), radius: 5, y: 5)
                .overlay(alignment: .top) {
                    Tape(left: true).frame(width: w * 0.28, height: w * 0.066).offset(y: -w * 0.023)
                }
                .rotationEffect(.degrees(-7))
                .position(x: w * 0.39, y: w * 0.36)
                PhotoFiles.image("soda")?.resizable().scaledToFill()
                    .frame(width: w * 0.36, height: w * 0.36).clipped()
                    .padding(w * 0.02).padding(.bottom, w * 0.035).background(.white)
                    .shadow(color: Theme.ink.opacity(0.2), radius: 5, y: 4)
                    .overlay(alignment: .top) {
                        Tape(left: false).frame(width: w * 0.2, height: w * 0.06).offset(y: -w * 0.02)
                    }
                    .rotationEffect(.degrees(10))
                    .position(x: w * 0.77, y: w * 0.51)
                StickerImage(kind: "sun").frame(width: w * 0.23)
                    .rotationEffect(.degrees(12)).position(x: w * 0.79, y: w * 0.12)
                StickerImage(kind: "heart").frame(width: w * 0.15)
                    .rotationEffect(.degrees(-13)).position(x: w * 0.067, y: w * 0.56)
            }
        }.accessibilityHidden(true)
    }
}
#endif
