import SwiftUI
import CoreImage.CIFilterBuiltins
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct SharingView: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let bookID: UUID?
    let incoming: String?
    private let fromAlbum: Bool
    @State private var people: [Int]
    let open: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var createdID: UUID?
    @State private var selectedID: UUID?
    @State private var draftID = UUID()
    @State private var joining = false
    var edits = DiaryFormEdits()
    @State private var title: String
    @State private var date: Date
    @State private var place: String
    @State private var nickname = UserDefaults.diaryPreferences.string(forKey: "diary.sharing.nickname") ?? ""
    @State private var link = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var checkedLink: String?
    @State private var summary: DiaryPreview?
    @State private var previewError: String?
    @State private var attempt = 0

    init(lang: Language, store: DiaryStore, bookID: UUID?, incoming: String?,
         initialTitle: String = "", initialDate: Date = .now, initialPlace: String = "",
         people: [Int] = [], fromDraft: Bool = false, open: @escaping (UUID) -> Void) {
        self.lang = lang
        self.store = store
        self.bookID = bookID
        self.incoming = incoming
        self.fromAlbum = fromDraft || !people.isEmpty
        _people = State(initialValue: people)
        self.open = open
        _title = State(initialValue: initialTitle)
        _date = State(initialValue: initialDate)
        _place = State(initialValue: initialPlace)
        _joining = State(initialValue: incoming != nil)
        _link = State(initialValue: incoming ?? "")
    }

    private var targetID: UUID? { bookID ?? selectedID ?? createdID }
    private var book: DiaryBook? { store.visibleArchive.books.first { $0.id == targetID && !$0.isSample } }
    private var eligibleBooks: [DiaryBook] {
        store.visibleArchive.books.filter { !$0.isSample && $0.sharing?.isOwner != false }
            .sorted { $0.date > $1.date }
    }
    private var friends: [Int: String] {
        guard let uid = store.avatarOwnerID else { return [:] }
        return store.visibleArchive.invitableFriends(uid: uid)
    }
    private var cleanName: String {
        if store.appleAccount != nil { return store.profileName ?? "" }
        return CompanionDirectory.normalized(nickname)
    }
    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var token: String? { DiaryLink.token(from: link) }
    private var previewToken: String? {
        joining && targetID == nil && store.sharingAvailable ? token : nil
    }
    private var invitation: DiaryPreview? {
        checkedLink == previewToken ? summary : nil
    }
    private var canSubmit: Bool {
        guard store.sharingAvailable, !store.accountBusy, DiaryProfile.validName(cleanName) != nil else { return false }
        if joining { return targetID == nil && invitation != nil }
        guard people.count <= 7, Set(people).isSubset(of: friends.keys) else { return false }
        if let book { return book.sharing == nil && validForSharing(book) }
        return targetID == nil && (1...60).contains(cleanTitle.count) && cleanTitle.utf8.count <= 512 && DiaryPlace.isValid(place)
    }

    private func validForSharing(_ book: DiaryBook) -> Bool {
        (1...60).contains(book.title.count) && book.title.utf8.count <= 512 && book.photos.count <= 200
    }
    private var screen: DiaryScreen {
        if let book { return book.sharing?.isOwner == false ? .sharingMembers : .inviteFriends }
        if joining { return invitation == nil ? .inviteJoin : .invitePreview }
        return people.isEmpty ? .sharing : .sharingFriends
    }

    var body: some View {
        if store.requiresConsent {
            DiaryConsentView(lang: lang, purpose: store.appleAccount == nil ? .sharing : .renewal,
                             onAccept: store.acceptConsent, onCancel: { dismiss() })
        } else {
            sharingContent
        }
    }

    // Mount the preview task only after a decision, including deep links and editor sheets.
    private var sharingContent: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.appleAccount?.needsLogin == true {
                        Label(lang("설정에서 Apple로 다시 로그인해 주세요.", "設定からAppleで再度サインインしてください。",
                                   "Sign in with Apple again in Settings."),
                              systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.subheadline).foregroundStyle(Theme.teal)
                    } else if !store.sharingAvailable {
                        Label(lang("초대 서버에 연결할 수 없어요. 일기는 계속 쓸 수 있어요.",
                                   "招待機能に接続できません。日記は引き続き書けます。",
                                   "Invitations aren’t available right now. You can still write in your diary."),
                              systemImage: "icloud.slash")
                            .font(.subheadline).foregroundStyle(Theme.teal)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("sharing.unavailable")
                    }
                    if let book, book.sharing != nil {
                        // Wait for a first direct invitation to finish before loading the pending list.
                        if !busy {
                            InvitationPanel(lang: lang, store: store, book: book)
                                .id(book.id)
                        }
                    } else if targetID == nil || book != nil {
                        form
                    } else {
                        Text(lang("일기를 찾을 수 없어요.", "日記が見つかりません。", "Diary not found."))
                    }
                }
                .padding(.vertical, 12).padding(.horizontal, 20)
                .frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .disabled(busy)
            .foregroundStyle(Theme.ink)
            .background { ZStack { Theme.paper; PaperTexture().opacity(0.32) }.ignoresSafeArea() }
            .navigationTitle(book?.sharing?.isOwner == false ? lang("참여자", "メンバー", "Members")
                             : joining ? lang("초대받은 일기", "招待された日記", "Join a diary")
                             : lang("친구 초대", "友だちを招待", "Invite friends"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(.sharingClose)
                        if let createdID { open(createdID) } else { dismiss() }
                    }
                    .disabled(busy).accessibilityIdentifier("sharing.close")
                }
            }
        }
        .onChange(of: incoming) { _, value in
            if let value, !busy { receive(value) }
        }
        .task(id: PreviewRequest(token: previewToken, attempt: attempt)) { await preview() }
        .interactiveDismissDisabled(busy || createdID != nil)
        .diarySheet()
        .diaryScreen(screen)
    }

    private func receive(_ value: String) {
        guard bookID == nil, createdID == nil else { return }
        selectedID = nil
        joining = true
        link = value
        failure = nil
    }

    private struct PreviewRequest: Equatable {
        let token: String?
        let attempt: Int
    }

    private func preview() async {
        summary = nil
        checkedLink = nil
        previewError = nil
        failure = nil
        guard let token = previewToken else { return }
        do {
            let result = try await store.previewShared(token: token)
            guard !Task.isCancelled, token == previewToken else { return }
            if result.joined {
                // A member can follow the link without using up a guest's invitation.
                try await store.openShared(id: result.id)
                guard !Task.isCancelled, token == previewToken else { return }
                DiaryAnalytics.shared.action(.inviteOpenExisting)
                open(result.id)
                return
            }
            guard !result.redeemed, result.expiresAt > Int(Date().timeIntervalSince1970) else {
                throw DiaryServiceError.invalidInvite
            }
            guard result.memberCount < 8 else { throw DiaryServiceError.limit }
            checkedLink = token
            summary = result
        } catch {
            guard !Task.isCancelled, token == previewToken else { return }
            DiaryAnalytics.shared.action(.invitePreviewFailed)
            previewError = error.diaryMessage(lang)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !fromAlbum && targetID == nil {
                HStack(spacing: 4) {
                    tab(false, lang("친구 초대", "友だちを招待", "Invite friends"), "person.badge.plus")
                    tab(true, lang("초대받았어요", "招待を受ける", "Join"), "envelope")
                }
                .padding(4).background(Theme.linen, in: Capsule())
                if !joining, !eligibleBooks.isEmpty {
                    Menu {
                        ForEach(eligibleBooks) { diary in
                            Button("\(diary.title) · \(diary.dateStamp(lang))") {
                                selectedID = diary.id
                                people = []
                                failure = nil
                            }
                        }
                    } label: {
                        Label(lang("기존 일기에 초대", "既存の日記に招待", "Invite to an existing diary"), systemImage: "book")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("sharing.existing")
                }
            }
            if let book {
                existingDiary(book)
            }
            if !joining, !friends.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    FriendInviteButton(lang: lang, friends: friends, limit: 7, selected: people, sending: false) { chosen in
                        if people != chosen { draftID = UUID() }
                        people = chosen
                        failure = nil
                    }
                    if !people.isEmpty {
                        Text(people.compactMap { friends[$0] }.joined(separator: " · "))
                            .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("sharing.recipients")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if book == nil {
                    HStack {
                        Text(joining ? lang("친구의 초대 링크", "友だちの招待リンク", "Your friend’s invite link")
                             : lang("일기 제목", "日記のタイトル", "Diary title"))
                            .font(.headline)
                        Spacer()
                        StickerImage(kind: joining ? "heart" : "camera")
                            .frame(width: 49, height: 42).rotationEffect(.degrees(9)).accessibilityHidden(true)
                    }
                }
                if joining {
                    invitationDetail
                } else if book == nil {
                    TextField(lang("예) 우리 셋의 바다 여행", "例）3人で行った海", "Our day at the beach"), text: edits.track($title, .sharingTitleInput))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityLabel(lang("일기 제목", "日記のタイトル", "Diary title"))
                        .accessibilityIdentifier("sharing.title")
                    if cleanTitle.count > 60 {
                        Text(lang("제목은 60자 이내로 써 주세요.", "タイトルは60文字以内で入力してください。", "Keep the title to 60 characters or fewer."))
                            .font(.footnote).foregroundStyle(Theme.coral)
                    }
                    Divider()
                    DatePicker(lang("기록할 날짜", "日付", "Date"), selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact).frame(minHeight: 44).accessibilityIdentifier("sharing.date")
                        .onChange(of: date) { _, _ in DiaryAnalytics.shared.action(.sharingDateChange) }
                    Divider()
                    DiaryPlaceField(lang: lang, place: $place, shared: true)
                        .accessibilityIdentifier("sharing.place")
                }
                if !joining || invitation != nil {
                    if book == nil { Divider() }
                    Text(lang("친구에게 보일 내 이름", "友だちに表示する自分の名前", "Your display name")).font(.headline)
                    if store.appleAccount != nil {
                        HStack {
                            AvatarView(person: 0)
                            Text(store.profileName ?? lang("설정에서 내 이름을 정해 주세요.", "設定で名前を登録してください。", "Set your name in Settings."))
                                .foregroundStyle(Theme.teal)
                                .accessibilityIdentifier("sharing.profileName")
                        }
                    } else {
                        HStack {
                            AvatarView(person: 0)
                            TextField(lang("내 이름 · 12자 이내", "自分の名前・12文字以内", "Name · Up to 12 characters"), text: edits.track($nickname, .sharingNameInput))
                                .frame(minHeight: 44)
                                .accessibilityLabel(lang("친구에게 보일 내 이름", "友だちに表示する自分の名前", "Your display name"))
                                .accessibilityIdentifier("sharing.name")
                        }
                        if !nickname.isEmpty && DiaryProfile.validName(cleanName) == nil {
                            Text(lang("이름을 1~12자로 입력해 주세요.", "名前を1〜12文字で入力してください。", "Enter a name with 1–12 characters."))
                                .font(.footnote).foregroundStyle(Theme.coral)
                        }
                    }
                }
            }
            .textFieldStyle(.plain)
            .submitLabel(.done)
            .padding(20)
            .background {
                RoundedRectangle(cornerRadius: 9).fill(.white)
                    .shadow(color: Theme.ink.opacity(0.09), radius: 5, y: 3)
            }
            .overlay(alignment: .top) { Tape(left: false).frame(width: 68, height: 16).offset(y: -7) }

            if book == nil, !joining, !people.isEmpty {
                Label(lang("새 일기를 만들면 선택한 친구에게 초대가 바로 도착해요. 친구가 수락하면 함께 쓸 수 있어요.",
                           "日記を作ると選んだ友だちに招待が届きます。友だちが承諾すると一緒に書けます。",
                           "Your friends will get an invitation when you create the diary. They can add photos once they accept."),
                      systemImage: "envelope")
                    .font(.subheadline).foregroundStyle(Theme.teal).fixedSize(horizontal: false, vertical: true)
            } else if book == nil, !joining {
                Label(lang("링크나 QR 코드를 받은 친구가 자기 이름으로 참여하면 멤버에 추가돼요.",
                           "リンクやQRコードを受け取った友だちが、自分の名前で参加するとメンバーに加わります。",
                           "Friends can use the link or QR code to join under their own names."),
                      systemImage: "person.badge.plus")
                    .font(.subheadline).foregroundStyle(Theme.teal).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharing.inviteHint")
            }
            if book == nil {
                Label(lang("참여한 친구에게 내 이름과 이 일기의 장소, 사진, 한마디가 보여요.",
                           "参加した友だちには自分の名前とこの日記の場所、写真、ひと言が表示されます。",
                           "Friends who join can see your name and this diary’s place, photos, and notes."),
                      systemImage: "lock")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func existingDiary(_ diary: DiaryBook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(diary.title).font(.title2.bold()).accessibilityIdentifier("sharing.existingTitle")
            Text(diary.dateStamp(lang) + " · " + lang("사진 \(diary.photos.count)장", "写真\(diary.photos.count)枚",
                                                       lang.count(diary.photos.count, "photo")))
                .font(.subheadline).foregroundStyle(Theme.muted)
            if let place = diary.displayPlace { Label(place, systemImage: "mappin") }
            if !validForSharing(diary) {
                Text(lang("친구를 초대하려면 제목은 60자, 사진은 200장 이내여야 해요.",
                          "友だちを招待するにはタイトルを60文字以内、写真を200枚以内にしてください。",
                          "Invites support up to 60 characters in the title and 200 photos."))
                    .font(.footnote).foregroundStyle(Theme.coral)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var invitationDetail: some View {
        if previewToken == nil {
            TextField(lang("링크 또는 코드 붙여넣기", "リンクかコードを貼り付け", "Paste a link or code"), text: edits.track($link, .inviteLinkInput))
                .font(.system(.subheadline, design: .monospaced))
                .frame(minHeight: 44)
                .autocorrectionDisabled().privacySensitive()
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.URL)
                #endif
                .accessibilityIdentifier("sharing.link")
            if !link.isEmpty && token == nil {
                Text(lang("초대 링크나 코드 전체를 붙여넣어 주세요.", "招待リンクかコードをすべて貼り付けてください。", "Paste the full invite link or code."))
                    .font(.footnote).foregroundStyle(Theme.coral)
            }
        } else {
            if let invitation {
                Text(invitation.title)
                    .font(.system(.title2, design: .rounded).bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharing.previewTitle")
                let count = invitation.memberCount
                Label(lang("지금 \(count)명이 함께 쓰고 있어요", "現在\(count)人が参加しています", lang.count(count, "member")),
                      systemImage: "person.2.fill")
                    .font(.subheadline).foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("sharing.previewCount")
            } else if let previewError {
                Text(previewError).foregroundStyle(Theme.coral).accessibilityIdentifier("sharing.previewError")
                Button(lang("다시 확인", "再確認", "Try again")) {
                    DiaryAnalytics.shared.action(.invitePreviewRetry)
                    attempt += 1
                }
                .accessibilityIdentifier("sharing.previewRetry")
            } else {
                ProgressView(lang("초대장을 확인하고 있어요", "招待を確認しています", "Checking invitation…"))
                    .frame(maxWidth: .infinity, minHeight: 70)
            }
            Button(lang("다른 링크 입력", "別のリンクを入力", "Enter a different link")) {
                DiaryAnalytics.shared.action(.inviteReplaceLink)
                link = ""
            }
            .font(.subheadline.bold()).frame(minHeight: 44)
            .accessibilityIdentifier("sharing.replaceLink")
        }
    }

    private func tab(_ isJoin: Bool, _ text: String, _ symbol: String) -> some View {
        let selected = joining == isJoin
        return Button {
            if !selected { DiaryAnalytics.shared.action(isJoin ? .sharingJoinTab : .sharingCreateTab) }
            joining = isJoin
            failure = nil
        } label: {
            Label(text, systemImage: symbol).font(.subheadline.bold())
                .foregroundStyle(selected ? .white : Theme.teal)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Theme.teal : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(isJoin ? "sharing.joinTab" : "sharing.createTab")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let failure {
                Text(failure).font(.subheadline).foregroundStyle(Theme.coral)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharing.error")
            }
            if busy {
                ProgressView().frame(height: 44)
            } else if let book, book.sharing == nil {
                Text(lang("이 일기를 서버에 저장해요. 초대를 수락한 친구는 기존 사진, 한마디, 스티커와 일기·페이지·사진에 저장한 장소 이름을 볼 수 있어요.",
                          "この日記をサーバーに保存します。参加した友だちには、これまでの写真、ひと言、シールと、日記・ページ・写真に保存した場所の名前が表示されます。",
                          "This uploads your diary. Friends who join can see existing photos, notes, stickers, and place names saved on the diary, pages and photos."))
                    .font(.footnote).foregroundStyle(Theme.teal).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharing.existingNotice")
                Button(action: submit) {
                    Label(people.isEmpty
                          ? lang("이 일기의 초대 링크 만들기", "この日記の招待リンクを作る", "Create invite link for this diary")
                          : lang("선택한 친구에게 초대 보내기", "選んだ友だちに招待を送る", "Send invitations"),
                          systemImage: people.isEmpty ? "link" : "paperplane")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill()).disabled(!canSubmit)
                .accessibilityIdentifier("sharing.inviteExisting")
            } else if let book {
                Button {
                    DiaryAnalytics.shared.action(.sharingOpenDiary)
                    open(book.id)
                } label: {
                    Label(lang("일기 열기", "日記を開く", "Open diary"), systemImage: "book")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("sharing.open")
            } else if targetID == nil {
                Button(action: submit) {
                    Label(joining ? lang("일기에 참여하기", "日記に参加", "Join diary")
                          : people.isEmpty ? lang("일기와 초대 링크 만들기", "日記と招待リンクを作る", "Create diary and invite link")
                          : lang("일기 만들고 초대 보내기", "日記を作って招待を送る", "Create diary and send invites"),
                          systemImage: joining || !people.isEmpty ? "person.badge.plus" : "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill()).disabled(!canSubmit)
                .accessibilityIdentifier(joining ? "sharing.join" : "sharing.create")
            }
        }
        .frame(maxWidth: 500).padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity).background(Theme.paper)
    }

    private func submit() {
        guard canSubmit, !busy else { return }
        let name = cleanName
        let guest = store.appleAccount == nil
        let original = book
        let chosen = people
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                if joining, let token {
                    DiaryAnalytics.shared.action(.sharingJoin)
                    let id = try await store.joinShared(token: token, name: name)
                    open(id)
                } else if let original {
                    DiaryAnalytics.shared.action(.diaryInviteExisting)
                    try await store.enableSharing(original, name: name)
                    DiaryAnalytics.shared.action(.diarySharingEnabled)
                    if !chosen.isEmpty {
                        do {
                            _ = try await store.inviteFriends(id: original.id, people: chosen)
                            open(original.id)
                        } catch {
                            DiaryAnalytics.shared.action(.invitePickFailed)
                            failure = lang("초대를 보내지 못했어요. 친구 목록에서 다시 시도해 주세요.",
                                           "招待を送れませんでした。友だちリストからもう一度お試しください。",
                                           "Couldn’t send invitations. Try again from the friends list.")
                        }
                    }
                } else if !joining && targetID == nil {
                    DiaryAnalytics.shared.action(people.isEmpty ? .sharingCreate : .sharingCreateWithFriends)
                    let id = try await store.createShared(title: cleanTitle, date: date, name: name, people: people,
                                                          id: draftID, place: DiaryPlace.normalized(place))
                    if people.isEmpty { createdID = id } else { open(id) }
                }
                if guest && store.appleAccount == nil {
                    UserDefaults.diaryPreferences.set(name, forKey: "diary.sharing.nickname")
                }
            } catch {
                DiaryAnalytics.shared.action(original != nil ? .diarySharingFailed : joining ? .sharingJoinFailed : .sharingCreateFailed)
                if original?.plan != nil {
                    failure = lang("이전 버전의 약속 정보가 있는 일기는 이 기기에만 보관돼요.",
                                   "以前の予定情報が残っている日記は、この端末だけに保存されます。",
                                   "Diaries with legacy plans are kept only on this device.")
                } else if original != nil, error as? DiaryServiceError == .forbidden {
                    failure = lang("다른 사람의 기록이 있거나 이미 다른 계정에서 공유 중인 일기예요.",
                                   "ほかの人の記録があるか、すでに別のアカウントで共有されています。",
                                   "This diary has entries by someone else or is already shared by another account.")
                } else if original != nil, error as? DiaryServiceError == .conflict {
                    failure = lang("일기 상태가 바뀌었어요. 일기를 다시 열고 내용을 확인해 주세요.",
                                   "日記の状態が変わりました。開き直して内容を確認してください。",
                                   "The diary changed. Reopen it to review its contents.")
                } else {
                    failure = error.diaryMessage(lang)
                }
            }
        }
    }
}

/// Keep pending links in memory for this app session, scoped to the owner and book.
/// Never write an invitation token to the archive or preferences.
@MainActor final class PendingInvites {
    static let shared = PendingInvites()

    struct Key: Hashable {
        let id: UUID
        let owner: String
    }

    private var cache: [Key: DiaryInvite] = [:]
    private var loading: [Key: Task<DiaryInvite, Error>] = [:]

    func clear() {
        loading.values.forEach { $0.cancel() }
        loading.removeAll()
        cache.removeAll()
    }

    func load(key: Key,
              preview: @escaping (String) async throws -> DiaryPreview,
              issue: @escaping () async throws -> DiaryInvite) async throws -> DiaryInvite {
        // Reopening a sheet during the first request must not issue another link.
        if let pending = loading[key] { return try await pending.value }
        let pending = Task { @MainActor in
            if let current = cache[key], current.expiresAt > Int(Date().timeIntervalSince1970) {
                do {
                    let info = try await preview(current.token)
                    guard info.id == key.id && info.joined else { throw DiaryServiceError.forbidden }
                    guard info.memberCount < 8 else { throw DiaryServiceError.limit }
                    if !info.redeemed && info.expiresAt > Int(Date().timeIntervalSince1970) {
                        return current
                    }
                } catch DiaryServiceError.invalidInvite {
                    // Reissue only if the server marked this link invalid.
                }
                cache[key] = nil
            }
            let ticket = try await issue()
            guard DiaryLink.token(from: ticket.token) == ticket.token,
                  ticket.expiresAt > Int(Date().timeIntervalSince1970) else {
                throw DiaryServiceError.invalidResponse
            }
            if !Task.isCancelled { DiaryAnalytics.shared.record(.inviteCreated) }
            return ticket
        }
        loading[key] = pending
        defer { loading[key] = nil }
        let ticket = try await pending.value
        guard !pending.isCancelled else { throw CancellationError() }
        cache[key] = ticket
        return ticket
    }
}

/// A draft keeps the selection until creation. An existing diary sends only
/// after the owner confirms, using the same friend list and seat limit.
private struct FriendInviteButton: View {
    let lang: Language
    let friends: [Int: String]
    let limit: Int
    let selected: [Int]
    let sending: Bool
    let confirm: ([Int]) async throws -> Void
    @State private var presenting = false
    @State private var selection = Set<Int>()
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        Button {
            DiaryAnalytics.shared.action(.invitePickOpen)
            selection = Set(selected).intersection(friends.keys)
            errorText = nil
            presenting = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.2.badge.plus")
                Text(selected.isEmpty
                     ? lang("친구 목록에서 추가", "友だちリストから追加", "Add from friends")
                     : lang("초대할 친구 변경", "招待する友だちを変更", "Change invited friends"))
                Spacer()
                if !selected.isEmpty { Text("\(selected.count)/\(limit)").monospacedDigit() }
                Image(systemName: "chevron.right").font(.caption.bold())
            }
            .font(.subheadline.bold()).foregroundStyle(Theme.teal)
            .padding(.horizontal, 15).frame(minHeight: 48)
            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sharing.chooseFriends")
        .sheet(isPresented: $presenting) {
            NavigationStack {
                VStack(spacing: 0) {
                    List {
                        Section {
                            ForEach(friends.keys.sorted(), id: \.self) { person in
                                row(person, name: friends[person] ?? "")
                            }
                        } header: {
                            Text(lang("\(selection.count)명 선택 · 최대 \(limit)명",
                                      "\(selection.count)人選択中・最大\(limit)人",
                                      "\(selection.count) of \(limit) selected"))
                        } footer: {
                            Text(lang("초대를 수락한 친구는 이 일기의 사진, 한마디와 저장된 장소 이름을 볼 수 있어요.",
                                      "参加した友だちは、日記の写真やひと言、保存した場所の名前を見られます。",
                                      "Friends who join can see the photos, notes and saved place names in this diary."))
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .disabled(busy)
                    if let errorText {
                        Text(errorText).font(.subheadline).foregroundStyle(Theme.coral)
                            .padding(.horizontal).accessibilityIdentifier("sharing.friendsError")
                    }
                    Button(action: submit) {
                        Group {
                            if busy { ProgressView().tint(.white) }
                            else {
                                Text(sending ? lang("초대 보내기", "招待を送る", "Send invites")
                                     : lang("선택 완료", "選択を完了", "Done"))
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ActionPill(tint: Theme.teal))
                    .disabled(busy || (sending && selection.isEmpty) || selection.count > limit)
                    .accessibilityIdentifier("sharing.confirmFriends")
                    .padding()
                }
                .background(Theme.paper)
                .navigationTitle(lang("친구 목록", "友だちリスト", "Friends"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(lang("취소", "キャンセル", "Cancel")) {
                            DiaryAnalytics.shared.action(.invitePickCancel)
                            presenting = false
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("sharing.cancelFriends")
                    }
                }
            }
            .onChange(of: friends) { _, latest in selection.formIntersection(latest.keys) }
            .interactiveDismissDisabled(busy)
            .diarySheet()
            .diaryScreen(.friendPicker)
        }
    }

    private func row(_ id: Int, name: String) -> some View {
        let checked = selection.contains(id)
        return Button {
            DiaryAnalytics.shared.action(checked ? .invitePickRemove : .invitePickAdd)
            if checked { selection.remove(id) } else { selection.insert(id) }
            errorText = nil
        } label: {
            HStack(spacing: 12) {
                AvatarView(person: id, size: 36, name: name)
                Text(name).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(checked ? Theme.teal : Theme.muted)
            }.frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!checked && selection.count >= limit)
        .accessibilityLabel(name)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier("sharing.friend.\(id)")
    }

    private func submit() {
        guard !busy, selection.count <= limit, selection.isSubset(of: friends.keys),
              !sending || !selection.isEmpty else { return }
        DiaryAnalytics.shared.action(sending ? .invitePickSend : .invitePickApply)
        busy = true
        errorText = nil
        let chosen = selection.sorted()
        Task { @MainActor in
            defer { busy = false }
            do {
                try await confirm(chosen)
                presenting = false
            } catch {
                DiaryAnalytics.shared.action(.invitePickFailed)
                errorText = error.diaryMessage(lang)
            }
        }
    }
}

private struct InvitationPanel: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let book: DiaryBook
    @Environment(\.scenePhase) private var phase
    @State private var ticket: DiaryInvite?
    @State private var waiting: [String] = []
    @State private var checkedPending = false
    @State private var refresh = 0
    @State private var failure: String?
    @State private var copied = false

    private var owner: Bool { book.sharing?.isOwner == true }
    private var membersAndInvites: Set<String> {
        Set(book.sharing?.base.members.map(\.uid) ?? []).union(waiting)
    }
    private var waitingCount: Int { membersAndInvites.count - (book.sharing?.base.members.count ?? 0) }
    private var pendingNames: String {
        guard let shared = book.sharing else { return "" }
        let pending = Set(waiting).subtracting(shared.people.keys)
        return store.visibleArchive.invitationDirectory(uid: shared.userID).values
            .filter { pending.contains($0.recipient.uid) }.map(\.name).sorted().joined(separator: " · ")
    }
    private var full: Bool { membersAndInvites.count >= 8 }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 7) {
                Text(book.title).font(.system(.title2, design: .rounded).bold()).multilineTextAlignment(.center)
                if let shared = book.sharing { members(shared) }
            }
            .frame(maxWidth: .infinity)
            if owner, waitingCount > 0 {
                let count = waitingCount
                Label(lang("친구 \(count)명에게 초대 보냄 · 수락 대기 중", "友だち\(count)人を招待済み・返事待ち", lang.count(count, "pending invitation")),
                      systemImage: "envelope")
                    .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("sharing.pending")
                if !pendingNames.isEmpty {
                    Text(pendingNames).font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("sharing.pendingNames")
                }
            }
            if !owner {
                Text(lang("이 일기를 만든 친구만 다른 친구를 초대할 수 있어요.", "友だちを招待できるのは日記を作った人だけです。",
                          "Only the person who created this diary can invite more friends."))
            } else if full {
                Text(lang("초대 중인 친구를 포함해 정원 8명이 찼어요.", "招待中の友だちを含めて定員の8人に達しました。",
                          "This diary has reached its limit of 8 people, including pending invitations."))
            } else if store.sharingAvailable {
                if checkedPending, let shared = book.sharing {
                    let friends = store.visibleArchive.invitableFriends(uid: shared.userID, excluding: membersAndInvites)
                    if !friends.isEmpty {
                        FriendInviteButton(lang: lang, friends: friends, limit: 8 - membersAndInvites.count,
                                           selected: [], sending: true) { chosen in
                            do {
                                waiting = try await store.inviteFriends(id: book.id, people: chosen)
                                refresh += 1
                            } catch {
                                refresh += 1
                                throw error
                            }
                        }
                    }
                }
                if let failure {
                    Text(failure).foregroundStyle(Theme.coral).accessibilityIdentifier("sharing.inviteError")
                    Button(lang("다시 시도", "もう一度試す", "Try again")) {
                        DiaryAnalytics.shared.action(.inviteRetry)
                        refresh += 1
                    }
                    .buttonStyle(ActionPill(tint: Theme.teal))
                    .accessibilityIdentifier("sharing.inviteRetry")
                } else if let ticket {
                    pass(ticket)
                    Text(lang("같은 링크나 QR로 24시간 동안 여러 명이 참여할 수 있어요. 만든 사람 포함 최대 8명이에요. 참여하면 모든 사진이 보이니 함께할 친구에게만 보내 주세요.",
                              "24時間以内なら同じリンクやQRコードで複数人が参加できます。作成者を含めて最大8人です。参加するとすべての写真を見られるので、招待したい友だちにだけ送ってください。",
                              "Friends can use this link or QR code for 24 hours. There’s room for 8 people including you. Only invite friends you want to see all the photos."))
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("sharing.multiHint")
                } else {
                    ProgressView(lang("초대장을 준비하고 있어요", "招待を準備しています", "Preparing invitation…"))
                        .frame(maxWidth: .infinity, minHeight: 150)
                }
            }
        }
        // A new member must appear while the owner is still showing the QR code,
        // including when this panel was opened over a private diary draft.
        .onAppear { store.invitationBookID = book.id }
        .onDisappear {
            if store.invitationBookID == book.id { store.invitationBookID = nil }
        }
        .task(id: refresh) { await load() }
        .task(id: phase == .active && waitingCount > 0) {
            guard phase == .active, waitingCount > 0 else { return }
            // Declining a direct invite doesn't change the diary revision.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await checkPending()
            }
        }
        .onChange(of: book.sharing?.base.members) { _, _ in refresh += 1 }
        .onChange(of: phase) { _, new in if new == .active { refresh += 1 } }
        .task(id: ticket) {
            guard let ticket else { return }
            let seconds = TimeInterval(ticket.expiresAt) - Date().timeIntervalSince1970
            do {
                try await Task.sleep(for: .seconds(max(0, seconds)))
                refresh += 1
            } catch {}
        }
    }

    private func members(_ shared: SharedBinding) -> some View {
        VStack(spacing: 8) {
            let count = shared.base.members.count
            Label(lang("참여 중인 멤버 \(count)명", "参加中のメンバー \(count)人", lang.count(count, "member")), systemImage: "person.2.fill")
                .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                .accessibilityIdentifier("sharing.memberCount")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(shared.base.members, id: \.uid) { member in
                    let me = member.uid == shared.userID
                    HStack(spacing: 6) {
                        if let person = shared.people[member.uid] {
                            AvatarView(person: person, size: 27, name: member.name)
                        }
                        Text(member.name).font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if me {
                            Text(lang("나", "自分", "Me")).font(.caption.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3).background(Theme.teal, in: Capsule())
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(Theme.linen, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(me ? "sharing.member.me" : "sharing.member.\(shared.people[member.uid] ?? -1)")
                }
            }
            .frame(maxWidth: count == 1 ? 220 : .infinity)
        }
    }

    private func pass(_ ticket: DiaryInvite) -> some View {
        let url = DiaryLink.shareURL(token: ticket.token)
        let expiration = Date(timeIntervalSince1970: TimeInterval(ticket.expiresAt))
        let deadline = expiration.formatted(.dateTime.month().day().hour().minute().locale(lang.locale))
        return VStack(spacing: 5) {
            Text(lang("초대 링크", "招待リンク", "Invite link")).font(.headline)
            InvitationQR(url: url, lang: lang).id(url)
            Text(verbatim: DiaryLink.host)
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.teal)
                .accessibilityIdentifier("sharing.linkHost")
            Label(lang("\(deadline)까지", "\(deadline)まで", "Expires \(deadline)"), systemImage: "clock")
                .font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                ShareLink(item: url) {
                    Label(lang("초대 링크 공유", "招待リンクを共有", "Share invite link"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill()).accessibilityIdentifier("sharing.share")
                .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.inviteShareTap) })
                Button {
                    DiaryAnalytics.shared.action(.inviteCopy)
                    #if os(iOS)
                    UIPasteboard.general.setItems([["public.utf8-plain-text": url.absoluteString]],
                                                  options: [.expirationDate: expiration, .localOnly: true])
                    #else
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    #endif
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.body.bold()).frame(width: 44, height: 44)
                        .foregroundStyle(Theme.teal).background(Theme.linen, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? lang("복사했어요", "コピーしました", "Copied") : lang("링크 복사", "リンクをコピー", "Copy link"))
                .accessibilityIdentifier("sharing.copy")
            }
            .padding(.top, 9)
        }
        .frame(maxWidth: .infinity).padding(17).privacySensitive()
        .background {
            RoundedRectangle(cornerRadius: 9).fill(.white)
                .shadow(color: Theme.ink.opacity(0.09), radius: 5, y: 3)
        }
        .overlay(alignment: .top) { Tape(left: true).frame(width: 68, height: 16).offset(y: -7) }
    }

    private func checkPending() async {
        guard let shared = book.sharing, shared.isOwner,
              let client = store.service as? any DiaryInvitationService else { return }
        let before = waiting
        guard let result = try? await client.pending(id: book.id, uid: shared.userID),
              !Task.isCancelled, waiting == before, result != before else { return }
        refresh += 1
    }

    private func load() async {
        copied = false
        failure = nil
        guard let shared = book.sharing, owner, shared.base.members.count < 8, store.sharingAvailable else { return }
        let id = book.id
        let key = PendingInvites.Key(id: id, owner: shared.userID)
        do {
            if let client = store.service as? any DiaryInvitationService {
                let pending = try await client.pending(id: id, uid: shared.userID)
                guard !Task.isCancelled else { return }
                waiting = pending
                checkedPending = true
                store.rememberPending(id: id, uid: shared.userID, recipients: pending)
                if full { ticket = nil; return }
            }
            let value = try await PendingInvites.shared.load(
                key: key,
                preview: { try await store.previewShared(token: $0) },
                issue: { try await store.inviteShared(id: id) }
            )
            guard !Task.isCancelled else { return }
            ticket = value
        } catch {
            if !Task.isCancelled { failure = error.diaryMessage(lang) }
        }
    }
}

private struct InvitationQR: View {
    let url: URL
    let lang: Language
    @State private var image: CGImage?
    @State private var loading = true

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable().interpolation(.none).scaledToFit()
                    .frame(maxWidth: 184, maxHeight: 184)
                    .padding(24).background(.white)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(lang("친구 초대 QR 코드", "友だち招待用のQRコード", "Invite QR code"))
                    .accessibilityIdentifier("sharing.qr")
            } else if loading {
                ProgressView().frame(height: 232)
            } else {
                Text(lang("QR 코드를 표시할 수 없어요. 아래 링크로 초대해 주세요.",
                          "QRコードを表示できません。下のリンクを共有してください。",
                          "Can’t display the QR code. Share the link below instead."))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .task(id: url) {
            defer { loading = false }
            let generator = CIFilter.qrCodeGenerator()
            generator.message = Data(url.absoluteString.utf8)
            generator.correctionLevel = "M"
            guard let output = generator.outputImage else { return }
            let pixels = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            image = CIContext().createCGImage(pixels, from: pixels.extent)
        }
    }
}

/// Before acceptance only the sender's display name and the new title are visible.
struct DiaryInvitationCards: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let uid: String
    @ObservedObject var feed: DiaryActivityFeed
    let open: (UUID) -> Void
    var identifier = "inbox"
    @State private var busy: UUID?
    @State private var failure: String?
    var edits = DiaryFormEdits()
    @State private var nickname = ""

    private var name: String? {
        if let name = store.sharingName { return name }
        return store.appleAccount == nil ? DiaryProfile.validName(nickname) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(lang("일기 초대", "日記への招待", "Diary invitation"), systemImage: "envelope.fill")
                .font(.subheadline.bold()).foregroundStyle(Theme.teal)
            if store.sharingName == nil && store.appleAccount == nil {
                TextField(lang("내 이름 · 12자 이내", "自分の名前・12文字以内", "Name · Up to 12 characters"), text: edits.track($nickname, .inboxNameInput))
                    .textFieldStyle(.roundedBorder)
            }
            if let name {
                Text(lang("수락하면 ‘\(name)’ 이름으로 참여해요.", "承諾すると「\(name)」として参加します。", "You’ll join as “\(name)” if you accept."))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            ForEach(feed.items) { item in
                if let invitation = item.invitation {
                    Divider()
                    HStack {
                        if feed.isUnread(item) {
                            Circle().fill(Theme.coral).frame(width: 7, height: 7)
                                .accessibilityLabel(lang("읽지 않음", "未読", "Unread"))
                        }
                        Text(invitation.title).font(.headline)
                        Spacer(minLength: 4)
                        Text(item.age(lang))
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    Text(lang("\(invitation.sender)님의 초대", "\(invitation.sender)さんからの招待", "Invitation from \(invitation.sender)"))
                        .font(.subheadline)
                    HStack(spacing: 15) {
                        Button(lang("거절", "辞退", "Decline")) { respond(invitation, name: nil) }
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                            .frame(minWidth: 54, minHeight: 44)
                            .accessibilityIdentifier("\(identifier).decline.\(invitation.id)")
                        Spacer()
                        if busy == invitation.id { ProgressView() }
                        Button(lang("수락하고 열기", "参加して開く", "Join and open")) {
                            if let name { respond(invitation, name: name) }
                        }
                        .buttonStyle(ActionPill(tint: Theme.teal)).disabled(name == nil)
                        .accessibilityIdentifier("\(identifier).accept.\(invitation.id)")
                    }
                }
            }
        }
        .disabled(busy != nil)
        .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
        .privacySensitive()
        .alert(lang("초대를 처리하지 못했어요", "招待に応答できませんでした", "Couldn’t respond to the invitation"),
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {
                DiaryAnalytics.shared.action(.inboxDismissError)
            }
        } message: { Text(failure ?? "") }
    }

    private func respond(_ invitation: DiaryInvitation, name: String?) {
        guard busy == nil else { return }
        DiaryAnalytics.shared.action(name == nil ? .inboxDecline : .inboxAccept)
        busy = invitation.id
        Task { @MainActor in
            defer { busy = nil }
            do {
                try await store.respond(to: invitation, uid: uid, acceptingAs: name)
                guard uid == store.activityUID else { return }
                feed.responded(to: invitation, as: uid)
                if let name {
                    if store.appleAccount == nil {
                        UserDefaults.diaryPreferences.set(name, forKey: "diary.sharing.nickname")
                    }
                    open(invitation.id)
                } else {
                    DiaryAnalytics.shared.action(.inboxDeclineSuccess)
                }
            } catch {
                DiaryAnalytics.shared.action(.inboxRespondFailed)
                failure = error.diaryMessage(lang)
            }
        }
    }
}
