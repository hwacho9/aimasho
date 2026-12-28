import SwiftUI
#if os(iOS)
import AuthenticationServices
#endif

struct DiaryDeletionSettings: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let saved: Bool

    var body: some View {
        if let client = store.service as? FirebaseDiaryService {
            Section {
                if saved || store.avatarOwnerID != nil {
                    NavigationLink {
                        DiaryAccountDeletionView(store: store, client: client, lang: lang)
                    } label: {
                        Label(lang("회원 탈퇴", "アカウントを削除", "Delete account"), systemImage: "person.crop.circle.badge.minus")
                            .foregroundStyle(.red)
                    }
                    .accessibilityIdentifier("settings.deleteAccount")
                    .disabled(store.accountBusy)
                }
            }
        }
    }
}

private struct DiaryAccountDeletionView: View {
    @ObservedObject var store: DiaryStore
    let client: FirebaseDiaryService
    let lang: Language
    @State private var account: DiaryDeletionAccount?
    @State private var notice: String?
    @State private var confirming = false
    @State private var processing = false
    #if os(iOS)
    @State private var authorize = false
    @State private var challenge: AppleChallenge?
    #endif

    private var title: String { lang("회원 탈퇴", "アカウントを削除", "Delete account") }
    private var remove: String { lang("영구 삭제", "完全に削除", "Delete permanently") }

    var body: some View {
        Form {
            Section {
                Label(store.appleAccount == nil
                      ? lang("이 기기의 게스트 계정", "この端末のゲストアカウント", "Guest account on this device")
                      : lang("Apple로 연결한 계정", "Apple連携アカウント", "Account linked to Apple"),
                      systemImage: "person.crop.circle")
                    .font(.headline)
                Text(lang("내가 만든 공동 일기는 모든 참여자에게서 삭제되고 초대 링크는 무효가 돼요. 차단으로 숨긴 일기도 포함돼요.",
                          "自分が作成した共同日記は参加者全員から削除され、招待リンクも無効になります。ブロックで非表示の日記も対象です。",
                          "Diaries you created for sharing are deleted for everyone. This includes hidden diaries. Invitation links stop working."))
                Text(lang("참여한 일기에서 내 사진과 한마디가 삭제돼요. 함께 편집한 제목·스티커·페이지 장소와 이미 저장한 사본은 남을 수 있어요.",
                          "参加した日記から自分の写真とひと言が削除されます。共同編集したタイトル、シール、ページの場所や保存済みのコピーは残る場合があります。",
                          "Your photos and notes are deleted from diaries you joined. Shared titles, stickers, page places and exported copies may remain."))
                Text(lang("프로필과 초대, 알림, 신고·차단 기록, 이 기기의 미전송 공동 일기 편집 내용도 삭제돼요. 필요한 원본은 먼저 저장하세요.",
                          "プロフィール、招待、通知、通報・ブロック履歴、端末の未送信の共同編集内容も削除されます。必要な原本は先に保存してください。",
                          "Your profile, invites, notifications, reports, blocks and unsent shared edits on this device are removed. Save any originals you need first."))
                Label(lang("기기에 저장한 개인 일기는 남아요.", "端末の個人の日記は残ります。", "Private diaries stay on this device."),
                      systemImage: "checkmark.shield").foregroundStyle(Theme.teal)
            }
            Section {
                if processing {
                    ProgressView(lang("삭제 중이에요. 완료될 때까지 기다려 주세요.", "削除しています。完了までお待ちください。", "Deleting your account. Please wait."))
                } else if let account {
                    #if os(iOS)
                    if authorize { verificationButton(account) } else { deleteButton }
                    #else
                    deleteButton
                    #endif
                } else if notice == nil {
                    ProgressView()
                }
                if let notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("deletion.error")
                    Button(lang("다시 확인", "再確認", "Check again")) { Task { await prepare() } }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        .navigationBarBackButtonHidden(processing)
        .interactiveDismissDisabled(processing)
        .task { await prepare() }
        .alert(lang("계정을 영구 삭제할까요?", "アカウントを完全に削除しますか？", "Permanently delete your account?"),
               isPresented: $confirming) {
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {}
            Button(remove, role: .destructive) {
                guard let account else { return }
                #if os(iOS)
                if account.appleUser != nil { authorize = true; return }
                #endif
                submit(account, verification: nil)
            }.accessibilityIdentifier("deletion.confirm")
        } message: {
            Text(lang("내가 만든 공동 일기는 모두에게서 삭제됩니다. 이 작업은 되돌릴 수 없습니다.",
                      "自分が作成した共同日記は全員から削除されます。この操作は取り消せません。",
                      "The shared diaries you created will be deleted for everyone. This can’t be undone."))
        }
    }

    private var deleteButton: some View {
        Button(remove, role: .destructive) { confirming = true }
            .accessibilityIdentifier("deletion.request")
    }

    #if os(iOS)
    @ViewBuilder private func verificationButton(_ account: DiaryDeletionAccount) -> some View {
        Text(lang("같은 Apple 계정으로 본인 확인을 마치면 즉시 탈퇴를 진행합니다.",
                  "同じAppleアカウントで本人確認が完了すると、すぐに削除が始まります。",
                  "Deletion starts as soon as you verify with the same Apple Account."))
        SignInWithAppleButton(.continue) { request in
            let value = AppleChallenge(mode: .recover(uid: account.uid))
            challenge = value
            request.state = value.state
            request.nonce = value.digest
            request.requestedScopes = []
        } onCompletion: { result in
            let pending = challenge
            challenge = nil
            authorize = false
            if case .failure(let error) = result, (error as? ASAuthorizationError)?.code == .canceled { return }
            guard let pending, case .success(let authorization) = result,
                  let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  credential.state == pending.state, credential.user == account.appleUser,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                notice = lang("같은 Apple 계정으로 다시 확인해 주세요.", "同じAppleアカウントで再確認してください。",
                              "Verify with the same Apple Account and try again.")
                return
            }
            let proof = AppleProof(user: credential.user, identityToken: token, nonce: pending.nonce)
            let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            submit(account, verification: .init(proof: proof, code: code))
        }
        .signInWithAppleButtonStyle(.black).frame(height: 48)
        .accessibilityIdentifier("deletion.apple")
    }
    #endif

    @MainActor private func prepare() async {
        notice = nil
        do {
            if try await client.deletionReceipt() != nil {
                try await store.resumeAccountCleanup()
                return
            }
            account = try await client.deletionAccount(expectedUID: store.avatarOwnerID)
        } catch { notice = error.diaryMessage(lang) }
    }

    private func submit(_ account: DiaryDeletionAccount, verification: DiaryAppleVerification?) {
        guard !processing else { return }
        processing = true
        notice = nil
        Task {
            defer { processing = false }
            do {
                try await store.deleteAccount(account, verification: verification)
            } catch DiaryServiceError.sharedAccount {
                self.account = nil
                notice = DiaryServiceError.sharedAccount.diaryMessage(lang)
            } catch {
                self.account = nil
                notice = lang("탈퇴 완료를 확인하지 못했어요. 인터넷 연결과 저장 공간을 확인한 후 다시 확인해 주세요.",
                              "削除の完了を確認できませんでした。接続と空き容量を確認して再度お試しください。",
                              "Deletion couldn’t be confirmed. Check your connection and storage, then try again.")
            }
        }
    }
}
