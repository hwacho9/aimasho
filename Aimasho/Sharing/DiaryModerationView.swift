import SwiftUI

private extension Language {
    var moderationTitle: String { self("신고 및 차단", "通報とブロック", "Report and block") }
    var unblockTitle: String { self("차단 해제", "ブロックを解除", "Unblock") }
    var blockTitle: String { self("차단하기", "ブロックする", "Block") }
    var cancelSafety: String { self("취소", "キャンセル", "Cancel") }
}

struct DiaryModerationSettings: View {
    @ObservedObject var store: DiaryStore
    let lang: Language

    var body: some View {
        Section {
            NavigationLink {
                DiaryModerationView(store: store, lang: lang)
            } label: {
                Label(lang.moderationTitle, systemImage: "hand.raised.slash")
            }
            .accessibilityIdentifier("settings.moderation")
        }
    }
}

struct DiaryModerationView: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    var bookID: UUID?
    @State private var unblocking: SharedMember?
    @State private var busy = false
    @State private var failure: String?

    private var books: [DiaryBook] {
        store.visibleArchive.books.filter { book in
            guard let sharing = book.sharing, sharing.userID == store.avatarOwnerID else { return false }
            return (bookID == nil || bookID == book.id) && sharing.base.members.count > 1
        }
    }

    var body: some View {
        Form {
            if let failure {
                Section {
                    Text(failure).foregroundStyle(.secondary)
                    Button(lang("다시 시도", "再試行", "Try again")) { Task { await refresh() } }
                }
            }
            if bookID == nil, store.appleAccount?.needsLogin != true, !store.blockedUsers.isEmpty {
                Section(lang("차단한 사람", "ブロックした人", "Blocked people")) {
                    ForEach(store.blockedUsers, id: \.uid) { member in
                        HStack {
                            Text(member.name)
                            Spacer()
                            Button(lang.unblockTitle) { unblocking = member }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(lang("\(member.name) 차단 해제", "\(member.name)のブロックを解除", "Unblock \(member.name)"))
                                .accessibilityIdentifier("moderation.unblock")
                        }
                    }
                }
            }
            if books.isEmpty {
                Section {
                    Text(lang("함께 일기를 쓰는 사람이 있으면 이곳에서 신고하거나 차단할 수 있어요.",
                              "共同日記のほかのメンバーをここから通報またはブロックできます。",
                              "When you share a diary, you can report or block other members here."))
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(books) { book in
                if let shared = book.sharing {
                    Section {
                        ForEach(shared.base.members.filter { $0.uid != shared.userID }, id: \.uid) { member in
                            NavigationLink {
                                DiaryMemberActions(store: store, lang: lang, id: book.id,
                                                   uid: shared.userID, member: member)
                            } label: {
                                HStack {
                                    if let person = shared.people[member.uid] {
                                        AvatarView(person: person, size: 32, name: member.name)
                                    }
                                    Text(member.name)
                                    if member.uid == shared.base.owner {
                                        Text(lang("만든 사람", "作成者", "Creator")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("moderation.member")
                        }
                    } header: { Text(book.title) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.moderationTitle)
        .disabled(busy || store.accountBusy)
        .overlay { if busy { ProgressView() } }
        .task(id: store.avatarOwnerID) { await refresh() }
        .alert(lang("차단을 해제할까요?", "ブロックを解除しますか？", "Unblock this person?"),
               isPresented: Binding(get: { unblocking != nil }, set: { if !$0 { unblocking = nil } }),
               presenting: unblocking) { member in
            Button(lang.unblockTitle) { unblock(member) }
            Button(lang.cancelSafety, role: .cancel) {}
        } message: { member in
            Text(lang("\(member.name)님과 다시 초대할 수 있어요. 다른 차단이 없는 공동 일기는 다시 보이고 미전송 내용도 동기화돼요.",
                      "\(member.name)さんと再び招待し合えます。ほかにブロックした人がいない共同日記が再表示され、未送信の内容も同期されます。",
                      "You and \(member.name) can invite each other again. Diaries with no other blocked members will reappear and unsent changes will sync."))
        }
    }

    private func refresh() async {
        do {
            try await store.refreshBlockedUsers()
            failure = nil
        } catch {
            if !Task.isCancelled { failure = error.diaryMessage(lang) }
        }
    }

    private func unblock(_ member: SharedMember) {
        guard let uid = store.avatarOwnerID, !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                try await store.changeBlock(targetUID: member.uid, uid: uid, in: nil)
            } catch { failure = error.diaryMessage(lang) }
        }
    }
}

private struct DiaryMemberActions: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let id: UUID
    let uid: String
    let member: SharedMember
    @Environment(\.dismiss) private var dismiss
    @State private var reason = DiaryReportReason.harassment
    @State private var details = ""
    @State private var reported = false
    @State private var confirming = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Form {
            if let book = store.book(id), book.sharing?.userID == uid {
                Section {
                    if reported {
                        Label(lang("신고가 접수됐어요.", "通報を受け付けました。", "Report submitted."),
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.teal)
                            .accessibilityIdentifier("moderation.reported")
                    } else {
                        reportFields
                    }
                } header: {
                    Text(book.title)
                } footer: {
                    Text(lang("신고하면 운영자에게 계정과 일기 식별자, 신고 사유와 설명이 전달돼요. 사진은 첨부하지 않아요. 차단은 별도로 선택해 주세요.",
                              "運営者にアカウントと日記の識別子、通報理由、説明を送信します。写真は添付されません。ブロックは別途選択できます。",
                              "Your report sends account and diary IDs, the reason and your description to the operator. No photos are attached. Blocking is a separate choice."))
                }
                Section {
                    Button(role: .destructive) { confirming = true } label: {
                        Label(lang.blockTitle, systemImage: "person.crop.circle.badge.minus")
                    }
                    .accessibilityIdentifier("moderation.block")
                } footer: {
                    Text(lang("차단한 사람과 함께 쓰는 모든 일기가 내 목록에서 숨겨지고 알림과 동기화가 멈춰요. 설정에서 차단을 해제할 수 있어요.",
                              "ブロックした人との共同日記はすべて自分の一覧で非表示になり、通知と同期が停止します。設定から解除できます。",
                              "Blocking hides all diaries you share with this person and pauses their notifications and syncing for you. You can unblock in Settings."))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(member.name)
        .disabled(busy || store.accountBusy)
        .overlay { if busy { ProgressView() } }
        .interactiveDismissDisabled(busy)
        .onChange(of: store.book(id)?.sharing?.base.members.contains { $0.uid == member.uid }) { _, present in
            if present != true { dismiss() }
        }
        .alert(lang("\(member.name)님을 차단할까요?", "\(member.name)さんをブロックしますか？", "Block \(member.name)?"),
               isPresented: $confirming) {
            Button(lang.blockTitle, role: .destructive) { submit(blocking: true) }
            Button(lang.cancelSafety, role: .cancel) {}
        } message: {
            Text(lang("서로 초대할 수 없게 됩니다. 상대방을 포함한 기존 참여자는 계속 공동 일기를 볼 수 있어요. 내 미전송 내용은 차단을 해제하면 동기화돼요.",
                      "お互いに招待できなくなります。相手を含む既存のメンバーは引き続き共同日記を閲覧できます。未送信の内容はブロック解除後に同期されます。",
                      "You won’t be able to invite each other. Existing members, including this person, can still see shared diaries. Your unsent changes will sync when you unblock."))
        }
        .alert(lang("처리하지 못했어요", "処理できませんでした", "Couldn’t complete the request"),
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    @ViewBuilder private var reportFields: some View {
        Picker(lang("신고 사유", "通報理由", "Reason"), selection: $reason) {
            ForEach(DiaryReportReason.allCases, id: \.self) { Text($0.title(lang)).tag($0) }
        }
        .accessibilityIdentifier("moderation.reason")
        TextField(lang("설명 (선택, 500자 이내)", "説明（任意・500文字以内）", "Description (optional, up to 500 characters)"),
                  text: $details, axis: .vertical)
            .lineLimit(2...5)
            .privacySensitive()
            .accessibilityIdentifier("moderation.details")
        if !DiaryReportReason.validDetails(details) {
            Text(lang("설명을 더 짧게 적어 주세요.", "説明を短くしてください。", "Please shorten the description."))
                .font(.footnote).foregroundStyle(Theme.coral)
        }
        Button { submit(blocking: false) } label: {
            Label(lang("신고 보내기", "通報を送信", "Send report"), systemImage: "flag")
        }
        .disabled(!DiaryReportReason.validDetails(details))
        .accessibilityIdentifier("moderation.report")
    }

    private func submit(blocking: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if blocking {
                    try await store.changeBlock(targetUID: member.uid, uid: uid, in: id)
                } else {
                    try await store.sendReport(id: id, targetUID: member.uid, uid: uid, reason: reason, details: details)
                    details = ""
                    reported = true
                }
            } catch { failure = error.diaryMessage(lang) }
        }
    }
}
