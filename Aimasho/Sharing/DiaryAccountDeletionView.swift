import SwiftUI
#if os(iOS)
import AuthenticationServices
#endif

struct DiaryDeletionSettings: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let saved: Bool

    var body: some View {
        if let client = store.service as? FirebaseDiaryService, saved || store.avatarOwnerID != nil {
            Section {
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
            Section { accountSummary }
            Section {
                impact("book.closed", lang("내가 만든 공동 일기", "自分が作った共同日記", "Shared diaries you created"),
                       lang("차단으로 숨긴 일기까지 모든 참여자에게서 삭제돼요. 초대 링크도 만료돼요.",
                            "ブロックで非表示にした日記も含め、全員から削除されます。招待リンクも無効になります。",
                            "These diaries are deleted for everyone, even if hidden by blocking. Invite links stop working."))
                impact("person.2", lang("내가 참여한 공동 일기", "参加した共同日記", "Diaries you joined"),
                       lang("내 사진과 한마디는 삭제돼요. 함께 편집한 제목·스티커·페이지 장소와 저장해 둔 사본은 남을 수 있어요.",
                            "自分の写真とひと言が削除されます。共同編集したタイトル、シール、ページの場所や保存済みのコピーは残る場合があります。",
                            "Your photos and notes are deleted. Shared titles, stickers, page locations and saved copies may remain."))
                impact("person.crop.circle", lang("계정과 활동 기록", "アカウントと履歴", "Account and activity"),
                       lang("프로필, 초대, 알림, 신고·차단 기록과 이 기기에서 아직 전송하지 않은 공동 일기 편집 내용이 삭제돼요.",
                            "プロフィール、招待、通知、通報・ブロック履歴、端末からまだ送信していない共同日記の編集内容が削除されます。",
                            "Your profile, invites, notifications, reports, blocks and unsent shared edits on this device are deleted."))
                Label(lang("기기에 저장한 개인 일기는 남아요.", "端末の個人の日記は残ります。", "Private diaries stay on this device."),
                      systemImage: "checkmark.shield")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.teal)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                if processing {
                    progress(lang("삭제 중이에요. 완료될 때까지 기다려 주세요.", "削除しています。完了までお待ちください。", "Deleting your account. Please wait."))
                } else if let notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("deletion.error")
                    Button { Task { await prepare() } } label: {
                        Label(lang("다시 확인", "再確認", "Check again"), systemImage: "arrow.clockwise")
                    }
                } else if let account {
                    #if os(iOS)
                    if authorize { verificationButton(account) } else { deleteButton }
                    #else
                    deleteButton
                    #endif
                } else {
                    progress(lang("계정을 확인하고 있어요.", "アカウントを確認しています。", "Checking your account…"))
                }
            }
        }
        .diarySettingsForm()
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

    private var accountSummary: some View {
        let linked = account.map { $0.appleUser != nil } ?? (store.appleAccount != nil)
        return HStack(spacing: 12) {
            if let account, account.uid == store.avatarOwnerID {
                AvatarView(person: 0, size: 42)
            } else {
                DiaryAvatarImage(avatar: nil, size: 42).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(linked ? lang("Apple로 연결한 계정", "Apple連携アカウント", "Account linked to Apple")
                            : lang("이 기기의 게스트 계정", "この端末のゲストアカウント", "Guest account on this device"))
                    .font(.headline).foregroundStyle(Theme.ink)
                Text(lang("탈퇴하면 복구할 수 없어요. 필요한 원본은 먼저 저장해 주세요.",
                          "削除は取り消せません。必要な原本は先に保存してください。",
                          "Deletion is permanent. Save any originals you need first."))
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func impact(_ icon: String, _ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(heading).font(.headline).foregroundStyle(Theme.ink)
            } icon: {
                Image(systemName: icon).foregroundStyle(Theme.teal)
            }
            Text(detail).font(.subheadline).foregroundStyle(Theme.muted).lineSpacing(2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func progress(_ message: String) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small).tint(Theme.teal)
            Text(message).font(.subheadline).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirming = true } label: {
            HStack {
                Image(systemName: "trash").foregroundStyle(.red).accessibilityHidden(true)
                Text(lang("계정 영구 삭제", "アカウントを完全に削除", "Delete account permanently"))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("deletion.request")
    }

    #if os(iOS)
    @ViewBuilder private func verificationButton(_ account: DiaryDeletionAccount) -> some View {
        Text(lang("같은 Apple 계정으로 본인 확인을 마치면 즉시 탈퇴를 진행합니다.",
                  "同じAppleアカウントで本人確認が完了すると、すぐに削除が始まります。",
                  "Deletion starts as soon as you verify with the same Apple Account."))
            .font(.callout).foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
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
        account = nil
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
