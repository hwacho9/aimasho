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
        NavigationLink {
            DiaryModerationView(store: store, lang: lang)
        } label: {
            Label {
                Text(lang.moderationTitle).foregroundStyle(Theme.ink)
            } icon: {
                Image(systemName: "shield").foregroundStyle(Theme.teal)
            }
        }
        .accessibilityIdentifier("settings.moderation")
    }
}

private struct MemberLabel: View {
    let member: SharedMember
    let person: Int?
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            if let person {
                AvatarView(person: person, size: 46, name: member.name)
            } else {
                DiaryAvatarImage(avatar: nil, size: 46).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(member.name).font(.headline).foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct DiaryModerationView: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    var bookID: UUID?
    @State private var unblocking: SharedMember?
    @State private var pendingUID: String?
    @State private var failure: String?

    private var busy: Bool { pendingUID != nil }

    private var books: [DiaryBook] {
        store.visibleArchive.books.filter { book in
            guard let sharing = book.sharing, sharing.userID == store.avatarOwnerID else { return false }
            return (bookID == nil || bookID == book.id) && sharing.base.members.count > 1
        }
    }

    var body: some View {
        let diaries = books
        let blocked = bookID == nil && !store.requiresConsent && store.appleAccount?.needsLogin != true ? store.blockedUsers : []
        Form {
            if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { Task { await refresh() } } label: {
                        Label(lang("다시 시도", "再試行", "Try again"), systemImage: "arrow.clockwise")
                    }
                }
            }
            if !blocked.isEmpty {
                Section(lang("차단한 사람", "ブロックした人", "Blocked people")) {
                    ForEach(blocked, id: \.uid) { member in
                        blockedRow(member)
                    }
                }
            }
            if diaries.isEmpty && blocked.isEmpty && failure == nil {
                empty
                    .listRowBackground(Color.clear)
            }
            ForEach(diaries) { book in
                if let shared = book.sharing {
                    Section {
                        ForEach(shared.base.members.filter { $0.uid != shared.userID }, id: \.uid) { member in
                            NavigationLink {
                                DiaryMemberActions(store: store, lang: lang, id: book.id,
                                                   uid: shared.userID, member: member)
                            } label: {
                                MemberLabel(member: member, person: shared.people[member.uid],
                                            subtitle: member.uid == shared.base.owner
                                                ? lang("만든 사람", "作成者", "Creator") : nil)
                            }
                            .accessibilityIdentifier("moderation.member")
                        }
                    } header: {
                        Label(book.title, systemImage: "book.closed")
                            .font(.headline).foregroundStyle(Theme.teal).textCase(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .diarySettingsForm()
        .navigationTitle(lang.moderationTitle)
        .disabled(busy || store.accountBusy)
        .interactiveDismissDisabled(busy)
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

    private var empty: some View {
        VStack(spacing: 14) {
            StickerImage(kind: "heart").frame(width: 64, height: 64).accessibilityHidden(true)
            DiaryHeading(lang("아직 참여자가 없어요", "まだメンバーがいません", "No other members yet"))
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("moderation.empty")
            Text(lang("함께 일기를 쓰는 사람이 생기면 여기에서 신고하거나 차단할 수 있어요.",
                      "一緒に日記を書くメンバーが増えると、ここから通報やブロックができます。",
                      "When you share a diary, you can report or block other members here."))
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity).padding(.vertical, 36)
    }

    private func blockedRow(_ member: SharedMember) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                MemberLabel(member: member, person: nil).fixedSize()
                Spacer(minLength: 12)
                unblockButton(member).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                MemberLabel(member: member, person: nil)
                unblockButton(member)
            }
        }
    }

    private func unblockButton(_ member: SharedMember) -> some View {
        Button { unblocking = member } label: {
            HStack {
                if pendingUID == member.uid { ProgressView().controlSize(.small) }
                Text(lang.unblockTitle).font(.subheadline.bold()).foregroundStyle(Theme.teal)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Theme.linen, in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(lang("\(member.name) 차단 해제", "\(member.name)のブロックを解除", "Unblock \(member.name)"))
        .accessibilityIdentifier("moderation.unblock")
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
        pendingUID = member.uid
        failure = nil
        Task {
            defer { pendingUID = nil }
            do {
                try await store.changeBlock(targetUID: member.uid, uid: uid, in: nil)
            } catch { failure = error.diaryMessage(lang) }
        }
    }
}

private struct DiaryMemberActions: View {
    private enum Submission { case report, block }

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
    @State private var sending: Submission?
    @State private var failure: String?

    private var busy: Bool { sending != nil }

    var body: some View {
        Form {
            if let book = store.book(id), let shared = book.sharing, shared.userID == uid {
                Section {
                    MemberLabel(member: member, person: shared.people[member.uid], subtitle: book.title)
                }
                Section {
                    if reported {
                        Label(lang("신고가 접수됐어요.", "通報を受け付けました。", "Report submitted."),
                              systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(Theme.teal)
                            .accessibilityIdentifier("moderation.reported")
                    } else {
                        reportFields
                    }
                }
                Section {
                    Button(role: .destructive) { confirming = true } label: {
                        HStack {
                            if sending == .block { ProgressView() }
                            Image(systemName: "person.crop.circle.badge.minus")
                                .foregroundStyle(.red).accessibilityHidden(true)
                            Text(lang.blockTitle)
                        }
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("moderation.block")
                } footer: {
                    Text(lang("차단하면 이 사람과 함께 쓰는 모든 일기가 내 목록에서 숨겨지고 알림과 동기화가 멈춰요. 설정에서 차단을 해제할 수 있어요.",
                              "ブロックすると、その人との共同日記はすべて自分の一覧で非表示になり、通知と同期が停止します。設定から解除できます。",
                              "Blocking hides all diaries you share with this person and pauses their notifications and syncing for you. You can unblock in Settings."))
                        .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .diarySettingsForm()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(member.name)
        .disabled(busy || store.accountBusy)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
        .onChange(of: store.book(id)?.sharing?.base.members.contains { $0.uid == member.uid }) { _, present in
            if present != true { dismiss() }
        }
        .alert(lang("\(member.name)님을 차단할까요?", "\(member.name)さんをブロックしますか？", "Block \(member.name)?"),
               isPresented: $confirming) {
            Button(lang.blockTitle, role: .destructive) { submit(.block) }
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
        let valid = DiaryReportReason.validDetails(details)
        let reasonTitle = lang("신고 사유", "通報理由", "Reason")
        Menu {
            Picker(reasonTitle, selection: $reason) {
                ForEach(DiaryReportReason.allCases, id: \.self) { Text($0.title(lang)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(reasonTitle).font(.headline).foregroundStyle(Theme.ink)
                    Text(reason.title(lang)).font(.body).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.subheadline.bold())
            }
            .foregroundStyle(Theme.teal)
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(reasonTitle)
        .accessibilityValue(reason.title(lang))
        .accessibilityIdentifier("moderation.reason")

        VStack(alignment: .leading, spacing: 8) {
            let description = lang("설명 (선택)", "説明（任意）", "Description (optional)")
            let heading = Text(description).font(.headline).foregroundStyle(Theme.ink)
            let count = Text("\(details.count) / 500").font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    heading.fixedSize()
                    Spacer(minLength: 4)
                    count.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    count
                }
            }
            TextField(lang("어떤 일이 있었나요?", "何がありましたか？", "What happened?"), text: $details, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...5)
                .foregroundStyle(Theme.ink)
                .privacySensitive()
                .accessibilityLabel(description)
                .accessibilityHint(lang("500자 이내로 적어 주세요.", "500文字以内で入力してください。", "Use up to 500 characters."))
                .accessibilityIdentifier("moderation.details")
            if !valid {
                Label(lang("설명을 더 짧게 적어 주세요.", "説明を短くしてください。", "Please shorten the description."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.ink)
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            Text(lang("신고하면 운영자에게 계정과 일기 식별자, 신고 사유와 설명이 전달돼요. 사진은 첨부하지 않아요. 차단은 별도로 선택해 주세요.",
                      "運営者にアカウントと日記の識別子、通報理由、説明を送信します。写真は添付されません。ブロックは別途選択できます。",
                      "Your report sends account and diary IDs, the reason and your description to the operator. No photos are attached. Blocking is a separate choice."))
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button { submit(.report) } label: {
                HStack {
                    if sending == .report { ProgressView().tint(.white) }
                    Label(lang("신고 보내기", "通報を送信", "Send report"), systemImage: "flag")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill(tint: Theme.teal))
            .disabled(!valid)
            .accessibilityIdentifier("moderation.report")
        }
        .padding(.vertical, 6)
    }

    private func submit(_ action: Submission) {
        guard !busy else { return }
        sending = action
        Task {
            defer { sending = nil }
            do {
                if action == .block {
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
