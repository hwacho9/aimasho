#if os(iOS)
import AuthenticationServices
import CryptoKit
import SwiftUI

private struct AppleChallenge {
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
            let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: account.user)
            if accountBusy { needsCredentialCheck = true; return }
            guard appleAccount == account else { return }
            switch state {
            case .revoked, .notFound:
                accountBusy = true
                defer { accountBusy = false; syncDriver.resume(self) }
                await syncDriver.suspend()
                try await client.invalidateApple(user: account.user)
                appleAccount = try await client.appleAccount()
                PendingInvites.shared.clear()
            case .authorized:
                indexSharedBooks()
            default: break
            }
        } catch {
            // An offline check is not evidence of revocation. Retry on activation.
        }
    }
}

struct AppleAccountSection: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    @State private var challenge: AppleChallenge?
    @State private var notice: String?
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

    var body: some View {
        Section {
            if store.appleClient == nil {
                Label(lang("이 빌드에서는 기기에만 저장해요.", "このビルドでは端末にのみ保存します。"),
                      systemImage: "iphone")
                    .accessibilityIdentifier("account.unconfigured")
            } else if !ready {
                ProgressView()
            } else if let account = store.appleAccount, !account.needsLogin && !reauthenticate {
                Label(lang("Apple로 로그인됨", "Appleでサインイン済み"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("account.connected")
                Button {
                    Task { await restore() }
                } label: {
                    Label(lang("공동 일기 불러오기", "みんなの日記を復元"), systemImage: "icloud.and.arrow.down")
                }.accessibilityIdentifier("account.restore")
                Button(lang("로그아웃", "サインアウト"), role: .destructive) { confirmLogout = true }
                    .accessibilityIdentifier("account.logout")
            } else if let mode {
                if needsConsent {
                    Picker(lang("계정 연결", "アカウント連携"), selection: $recovering) {
                        Text(lang("처음 연결", "初めて連携")).tag(false)
                        Text(lang("이미 연결했어요", "連携済み")).tag(true)
                    }.pickerStyle(.segmented)
                    if recovering {
                        Text(lang("이 공동 일기에 연결한 Apple 계정으로 로그인해 주세요.",
                                  "この日記に連携したAppleアカウントでサインインしてください。"))
                    } else {
                        Toggle(lang("이 기기의 공동 일기를 Apple 계정에 연결할게요.",
                                    "この端末のみんなの日記をAppleアカウントに連携します。"),
                               isOn: $consent)
                            .accessibilityIdentifier("account.consent")
                    }
                } else if store.appleAccount != nil {
                    Text(lang("같은 Apple 계정으로 다시 로그인해 주세요.", "同じAppleアカウントでもう一度サインインしてください。"))
                }
                SignInWithAppleButton(.continue) { request in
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
                            notice = loginFailure
                            return
                        }
                        let proof = AppleProof(user: credential.user, identityToken: token, nonce: value.nonce)
                        Task { await connect(proof, mode: value.mode) }
                    case .failure(let error):
                        if (error as? ASAuthorizationError)?.code != .canceled { notice = loginFailure }
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 48)
                .disabled(needsConsent && !recovering && !consent)
                .accessibilityIdentifier("account.apple")
            } else {
                Text(lang("기존 일기의 계정을 확인할 수 없어요.", "既存の日記のアカウントを確認できません。"))
            }
            if processing { ProgressView() }
            if let notice {
                Text(notice).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("account.notice")
            }
        } header: {
            Text(lang("내 계정", "アカウント"))
        } footer: {
            if store.appleClient != nil {
                Text(lang("다른 iPhone에서도 공동 일기를 불러올 수 있어요. 개인 일기는 이 기기에만 남아요.",
                          "ほかのiPhoneでもみんなの日記を復元できます。個人の日記はこの端末に残ります。"))
            }
        }
        .disabled(processing || store.accountBusy)
        .confirmationDialog(lang("이 기기에서 로그아웃할까요?", "この端末でサインアウトしますか？"),
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(lang("로그아웃", "サインアウト"), role: .destructive) {
                Task {
                    processing = true
                    defer { processing = false }
                    do {
                        try await store.disconnectApple()
                        consent = false
                        recovering = false
                        notice = nil
                    } catch AppleLoginError.pendingEdits {
                        notice = lang("공동 일기에 보내지 못한 변경이 있어요. 동기화 후 다시 시도해 주세요.",
                                      "未送信の変更があります。同期してからもう一度お試しください。")
                    } catch {
                        notice = lang("로그아웃하지 못했어요. 연결 상태를 확인해 주세요.",
                                      "サインアウトできませんでした。接続を確認してください。")
                    }
                }
            }
            Button(lang("취소", "キャンセル"), role: .cancel) {}
        } message: {
            Text(lang("개인 일기는 남고 공동 일기는 이 기기에서만 지워져요. 같은 계정으로 다시 불러올 수 있어요.",
                      "個人の日記は残ります。みんなの日記はこの端末からのみ削除され、同じアカウントで復元できます。"))
        }
        .task {
            do {
                store.appleAccount = try await store.appleClient?.appleAccount()
                ready = true
                if store.indexNeedsRetry { notice = retry }
            } catch {
                notice = loginFailure
            }
        }
    }

    private var loginFailure: String {
        lang("Apple 로그인에 실패했어요. 기기의 Apple 계정과 연결 상태를 확인해 주세요.",
             "サインインできませんでした。端末のAppleアカウントと接続を確認してください。")
    }

    private var retry: String {
        lang("공동 일기를 모두 불러오지 못했어요. 불러오기를 다시 눌러 주세요.",
             "まだ復元していない日記があります。もう一度「みんなの日記を復元」を押してください。")
    }

    @MainActor private func connect(_ proof: AppleProof, mode: AppleLoginMode) async {
        processing = true
        defer { processing = false }
        do {
            try await store.connectApple(proof, mode: mode)
            reauthenticate = false
            consent = false
            await restore()
        } catch AppleLoginError.conflict {
            notice = lang("이미 다른 계정과 연결되어 있어요. 기존 공동 일기는 그대로 유지했어요.",
                          "別のアカウントに連携済みです。今の日記はそのまま残っています。")
        } catch AppleLoginError.disabled {
            notice = lang("Apple 로그인 설정이 완료되지 않았어요.", "Appleサインインの設定が完了していません。")
        } catch {
            notice = loginFailure
        }
    }

    @MainActor private func restore() async {
        processing = true
        defer { processing = false }
        do {
            let count = try await store.restoreAppleBooks()
            notice = store.indexNeedsRetry ? retry : count == 0
                ? lang("공동 일기 목록이 최신 상태예요.", "みんなの日記は最新です。")
                : lang("공동 일기 \(count)권을 불러왔어요.", "みんなの日記を\(count)冊復元しました。")
        } catch DiaryServiceError.authentication {
            reauthenticate = true
            notice = loginFailure
        } catch {
            notice = retry
        }
    }
}
#endif
