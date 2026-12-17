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
    let initialPeople: [Int]
    let open: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var createdID: UUID?
    @State private var joining = false
    @State private var title = ""
    @State private var date = Date()
    @State private var nickname = UserDefaults.diaryPreferences.string(forKey: "diary.sharing.nickname") ?? ""
    @State private var link = ""
    @State private var recipients: [Int] = []
    @State private var busy = false
    @State private var failure: String?
    @State private var initialized = false
    @State private var checkedLink: String?
    @State private var summary: DiaryPreview?
    @State private var previewError: String?
    @State private var attempt = 0

    init(lang: Language, store: DiaryStore, bookID: UUID?, incoming: String?,
         initialPeople: [Int], open: @escaping (UUID) -> Void) {
        self.lang = lang
        self.store = store
        self.bookID = bookID
        self.incoming = incoming
        self.initialPeople = initialPeople
        self.open = open
        _joining = State(initialValue: incoming != nil)
        _link = State(initialValue: incoming ?? "")
    }

    private var book: DiaryBook? { store.archive.books.first { $0.id == (bookID ?? createdID) } }
    private var cleanName: String { CompanionDirectory.normalized(nickname) }
    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var token: String? { DiaryLink.token(from: link) }
    private var previewToken: String? {
        joining && book == nil && store.sharingAvailable ? token : nil
    }
    private var invitation: DiaryPreview? {
        checkedLink == previewToken ? summary : nil
    }
    private var canSubmit: Bool {
        store.sharingAvailable && !cleanName.isEmpty && cleanName.count <= CompanionDirectory.nameLimit &&
            (joining ? invitation != nil : (1...60).contains(cleanTitle.count))
    }

    private var contacts: [Int] {
        let used = Set(store.archive.books.filter { !$0.isSample }.flatMap(\.people))
        return CompanionDirectory.ids.filter {
            $0 > 3 || CompanionDirectory.nickname($0) != nil || used.contains($0) || initialPeople.contains($0)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.appleAccount?.needsLogin == true {
                        Label(lang("설정에서 Apple로 다시 로그인해 주세요.", "設定からAppleで再度サインインしてください。"),
                              systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.subheadline).foregroundStyle(Theme.teal)
                    } else if !store.sharingAvailable {
                        Label(lang("아직 공유 서버가 연결되지 않았어요. 개인 일기는 계속 쓸 수 있어요.",
                                   "共有サーバーが未設定です。個人の日記は引き続き使えます。"),
                              systemImage: "icloud.slash")
                            .font(.subheadline).foregroundStyle(Theme.teal)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("sharing.unavailable")
                    }
                    if let book {
                        InvitationPanel(lang: lang, store: store, book: book, recipients: recipients)
                            .id(book.id)
                    } else if bookID == nil && createdID == nil {
                        form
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
            .navigationTitle(book?.sharing?.isOwner == true ? lang("친구 초대", "友だちを招待") : lang("함께 쓰는 일기", "みんなの日記"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) {
                        if let createdID { open(createdID) } else { dismiss() }
                    }
                    .disabled(busy).accessibilityIdentifier("sharing.close")
                }
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            let known = Set(contacts)
            recipients = Array(CompanionGroup(initialPeople).people.filter(known.contains).prefix(7))
        }
        .onChange(of: incoming) { _, value in
            if let value, !busy { receive(value) }
        }
        .task(id: PreviewRequest(token: previewToken, attempt: attempt)) { await preview() }
        .interactiveDismissDisabled(busy || createdID != nil)
        .diarySheet()
    }

    private func receive(_ value: String) {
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
            previewError = error.diaryMessage(lang)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 4) {
                tab(false, lang("새로 만들기", "新しく作る"), "book.closed")
                tab(true, lang("초대받았어요", "招待を受ける"), "envelope")
            }
            .padding(4).background(Theme.linen, in: Capsule())

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(joining ? lang("친구의 초대 링크", "友だちの招待リンク") : lang("일기 제목", "日記のタイトル"))
                        .font(.headline)
                    Spacer()
                    StickerImage(kind: joining ? "heart" : "camera")
                        .frame(width: 49, height: 42).rotationEffect(.degrees(9)).accessibilityHidden(true)
                }
                if joining {
                    invitationDetail
                } else {
                    TextField(lang("예) 우리 셋의 바다 여행", "例）3人で行った海"), text: $title)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityLabel(lang("일기 제목", "日記のタイトル"))
                        .accessibilityIdentifier("sharing.title")
                    if cleanTitle.count > 60 {
                        Text(lang("제목은 60자 이내로 써 주세요.", "タイトルは60文字以内で入力してください。"))
                            .font(.footnote).foregroundStyle(Theme.coral)
                    }
                    Divider()
                    DatePicker(lang("기록할 날짜", "日付"), selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact).frame(minHeight: 44).accessibilityIdentifier("sharing.date")
                }
                if !joining || invitation != nil {
                    Divider()
                    Text(lang("친구에게 보일 내 이름", "友だちに表示する自分の名前")).font(.headline)
                    TextField(lang("별명 · 12자 이내", "ニックネーム・12文字以内"), text: $nickname)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("sharing.name")
                    if cleanName.count > CompanionDirectory.nameLimit {
                        Text(lang("별명은 12자 이내로 써 주세요.", "ニックネームは12文字以内で入力してください。"))
                            .font(.footnote).foregroundStyle(Theme.coral)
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

            if !joining && !contacts.isEmpty { checklist }

            Label(joining
                  ? lang("참여하면 내 별명과 이 일기에 올린 사진, 한마디가 멤버에게 보여요.",
                         "参加すると、ニックネームとこの日記に投稿した写真やひと言がメンバーに表示されます。")
                  : lang("새 일기에 올린 사진과 한마디만 친구와 나눠요. 개인 일기는 그대로 남아요.",
                         "新しい日記に載せた写真やひと言だけを共有します。個人の日記はそのまま残ります。"),
                  systemImage: "lock")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var invitationDetail: some View {
        if previewToken == nil {
            TextField(lang("링크 또는 코드 붙여넣기", "リンクかコードを貼り付け"), text: $link)
                .font(.system(.subheadline, design: .monospaced))
                .frame(minHeight: 44)
                .autocorrectionDisabled().privacySensitive()
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.URL)
                #endif
                .accessibilityIdentifier("sharing.link")
            if !link.isEmpty && token == nil {
                Text(lang("초대 링크나 코드 전체를 붙여넣어 주세요.", "招待リンクかコードをすべて貼り付けてください。"))
                    .font(.footnote).foregroundStyle(Theme.coral)
            }
        } else {
            if let invitation {
                Text(invitation.title)
                    .font(.system(.title2, design: .rounded).bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sharing.previewTitle")
                let count = invitation.memberCount
                Label(lang("지금 \(count)명이 함께 쓰고 있어요", "現在\(count)人が参加しています"),
                      systemImage: "person.2.fill")
                    .font(.subheadline).foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("sharing.previewCount")
            } else if let previewError {
                Text(previewError).foregroundStyle(Theme.coral).accessibilityIdentifier("sharing.previewError")
                Button(lang("다시 확인", "再確認")) { attempt += 1 }
                    .accessibilityIdentifier("sharing.previewRetry")
            } else {
                ProgressView(lang("초대장을 확인하고 있어요", "招待を確認しています"))
                    .frame(maxWidth: .infinity, minHeight: 70)
            }
            Button(lang("다른 링크 입력", "別のリンクを入力")) { link = "" }
                .font(.subheadline.bold()).frame(minHeight: 44)
                .accessibilityIdentifier("sharing.replaceLink")
        }
    }

    private func tab(_ isJoin: Bool, _ text: String, _ symbol: String) -> some View {
        let selected = joining == isJoin
        return Button {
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

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(lang("초대할 친구", "招待する友だち")).font(.headline)
                Spacer()
                Text("\(recipients.count) / 7").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.teal)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(contacts, id: \.self) { person in
                        let selected = recipients.contains(person)
                        Button {
                            if selected { recipients.removeAll { $0 == person } }
                            else if recipients.count < 7 { recipients.append(person) }
                        } label: {
                            HStack(spacing: 5) {
                                AvatarView(person: person)
                                Text(lang.name(person)).font(.subheadline.bold())
                                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal) }
                            }
                            .padding(.horizontal, 10).frame(minHeight: 48)
                            .background(selected ? Theme.linen : .white, in: Capsule())
                            .overlay(Capsule().stroke(selected ? Theme.teal : Theme.linen))
                        }
                        .buttonStyle(.plain).disabled(!selected && recipients.count == 7)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("sharing.friend.\(person)")
                    }
                }.padding(1)
            }
            .scrollIndicators(.hidden)
            Text(lang("선택은 나만 보는 메모예요. 다음 화면에서 한 명씩 링크를 보내세요.",
                      "選択は自分だけのメモです。次の画面で一人ずつリンクを送ります。"))
                .font(.footnote).foregroundStyle(Theme.muted)
        }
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
            } else if let book {
                Button { open(book.id) } label: {
                    Label(lang("일기 열기", "日記を開く"), systemImage: "book")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("sharing.open")
            } else {
                Button(action: submit) {
                    Label(joining ? lang("일기에 참여하기", "日記に参加") : lang("함께 쓰는 일기 만들기", "みんなの日記を作る"),
                          systemImage: joining ? "person.badge.plus" : "book.closed")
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
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                if joining, let token {
                    let id = try await store.joinShared(token: token, name: cleanName)
                    UserDefaults.diaryPreferences.set(cleanName, forKey: "diary.sharing.nickname")
                    open(id)
                } else if !joining {
                    createdID = try await store.createShared(title: cleanTitle, date: date, name: cleanName)
                    UserDefaults.diaryPreferences.set(cleanName, forKey: "diary.sharing.nickname")
                }
            } catch { failure = error.diaryMessage(lang) }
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

    struct Selection {
        let recipients: [Int]
        var tickets: [Int: DiaryInvite] = [:]
        var selected = 0

        var current: DiaryInvite? { tickets[selected] }
        var next: Int { (tickets.keys.max() ?? -1) + 1 }
    }

    private var cache: [Key: Selection] = [:]
    private var loading: [Key: Task<Selection, Error>] = [:]

    func clear() {
        loading.values.forEach { $0.cancel() }
        loading.removeAll()
        cache.removeAll()
    }

    func load(key: Key, recipients: [Int], slot: Int? = nil,
              preview: @escaping (String) async throws -> DiaryPreview,
              issue: @escaping () async throws -> DiaryInvite) async throws -> Selection {
        // Reopening a sheet during the first request must not issue another link.
        if let pending = loading[key] { return try await pending.value }
        let pending = Task { @MainActor in
            var selection = cache[key] ?? Selection(recipients: recipients)
            if let slot { selection.selected = slot }
            if let current = selection.current, current.expiresAt > Int(Date().timeIntervalSince1970) {
                do {
                    let info = try await preview(current.token)
                    guard info.id == key.id && info.joined else { throw DiaryServiceError.forbidden }
                    guard info.memberCount < 8 else { throw DiaryServiceError.limit }
                    if !info.redeemed && info.expiresAt > Int(Date().timeIntervalSince1970) {
                        return selection
                    }
                } catch DiaryServiceError.invalidInvite {
                    // A consumed invitation is no longer visible to the issuer on some servers.
                }
                let next = selection.next
                selection.tickets[selection.selected] = nil
                selection.selected = next
            }
            let ticket = try await issue()
            guard DiaryLink.token(from: ticket.token) == ticket.token,
                  ticket.expiresAt > Int(Date().timeIntervalSince1970) else {
                throw DiaryServiceError.invalidResponse
            }
            selection.tickets[selection.selected] = ticket
            return selection
        }
        loading[key] = pending
        defer { loading[key] = nil }
        let selection = try await pending.value
        cache[key] = selection
        return selection
    }
}

private struct InvitationPanel: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let book: DiaryBook
    let recipients: [Int]
    @Environment(\.scenePhase) private var phase
    @State private var selection: PendingInvites.Selection?
    @State private var requested: Int?
    @State private var refresh = 0
    @State private var failure: String?
    @State private var copied = false

    private var owner: Bool { book.sharing?.isOwner == true }
    private var full: Bool { book.people.count >= 8 }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 7) {
                Text(book.title).font(.system(.title2, design: .rounded).bold()).multilineTextAlignment(.center)
                Text(book.people.map(lang.name).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            if !owner {
                Text(lang("이 일기를 만든 친구만 초대 링크를 만들 수 있어요.", "招待リンクは日記を作った人だけが発行できます。"))
            } else if full {
                Text(lang("이 일기에 8명이 모두 모였어요.", "この日記には8人が参加しています。"))
            } else if store.sharingAvailable {
                if let failure {
                    Text(failure).foregroundStyle(Theme.coral).accessibilityIdentifier("sharing.inviteError")
                    Button(lang("다시 시도", "もう一度試す")) { refresh += 1 }
                        .buttonStyle(ActionPill(tint: Theme.teal))
                        .accessibilityIdentifier("sharing.inviteRetry")
                } else if let selection, let ticket = selection.current {
                    pass(ticket, label: recipient(selection.selected, in: selection))
                    Text(lang("각 링크는 24시간 동안 한 명만 쓸 수 있어요. 먼저 참여한 사람이 모든 사진을 볼 수 있으니 친구마다 다른 링크를 보내세요.",
                              "各リンクは24時間有効で、先着1名がすべての写真を見られます。友だちごとに別のリンクを送ってください。"))
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    alternatives(selection)
                } else {
                    ProgressView(lang("초대장을 준비하고 있어요", "招待を準備しています"))
                        .frame(maxWidth: .infinity, minHeight: 150)
                }
            }
        }
        .task(id: refresh) { await load() }
        .onChange(of: book.people) { _, _ in refresh += 1 }
        .onChange(of: phase) { _, new in if new == .active { refresh += 1 } }
        .task(id: selection?.current) {
            guard let ticket = selection?.current else { return }
            let seconds = TimeInterval(ticket.expiresAt) - Date().timeIntervalSince1970
            do {
                try await Task.sleep(for: .seconds(max(0, seconds)))
                refresh += 1
            } catch {}
        }
    }

    @ViewBuilder private func alternatives(_ selection: PendingInvites.Selection) -> some View {
        if selection.tickets.count < 7 {
            let next = selection.next
            let label = selection.recipients.indices.contains(next)
                ? lang("\(recipient(next, in: selection))에게 보낼 초대장 만들기", "\(recipient(next, in: selection))への招待状を作る")
                : lang("다른 친구의 초대장 만들기", "次の友だちの招待状を作る")
            Button {
                requested = next
                refresh += 1
            } label: {
                Label(label, systemImage: "person.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(Theme.teal)
                    .background(Theme.linen, in: Capsule())
            }
            .font(.subheadline.bold()).buttonStyle(.plain)
            .accessibilityIdentifier("sharing.next")
        }
        if selection.tickets.count > 1 {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(selection.tickets.keys.sorted(), id: \.self) { slot in
                        Button {
                            requested = slot
                            refresh += 1
                        } label: {
                            Text(recipient(slot, in: selection)).font(.subheadline.bold()).padding(.horizontal, 14)
                                .frame(minHeight: 44).foregroundStyle(slot == selection.selected ? .white : Theme.teal)
                                .background(slot == selection.selected ? Theme.teal : Theme.linen, in: Capsule())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(slot == selection.selected ? .isSelected : [])
                        .accessibilityIdentifier("sharing.ticket.\(slot)")
                    }
                }
            }
        }
    }

    private func recipient(_ slot: Int, in selection: PendingInvites.Selection) -> String {
        selection.recipients.indices.contains(slot)
            ? lang.name(selection.recipients[slot]) : lang("초대장 \(slot + 1)", "招待状 \(slot + 1)")
    }

    private func pass(_ ticket: DiaryInvite, label: String) -> some View {
        let url = DiaryLink.url(token: ticket.token)
        let expiration = Date(timeIntervalSince1970: TimeInterval(ticket.expiresAt))
        return VStack(spacing: 5) {
            Text(label).font(.headline)
            InvitationQR(url: url, lang: lang).id(url)
            Label(expiration.formatted(.dateTime.month().day().hour().minute().locale(lang.locale))
                  + lang("까지 · 한 번만", "まで・1回限り"), systemImage: "clock")
                .font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                ShareLink(item: url) {
                    Label(lang("초대 링크 공유", "招待リンクを共有"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill()).accessibilityIdentifier("sharing.share")
                Button {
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
                .accessibilityLabel(copied ? lang("복사했어요", "コピーしました") : lang("링크 복사", "リンクをコピー"))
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

    private func load() async {
        copied = false
        failure = nil
        selection = nil
        guard let shared = book.sharing, owner, !full, store.sharingAvailable else { return }
        let id = book.id
        let key = PendingInvites.Key(id: id, owner: shared.userID)
        do {
            let value = try await PendingInvites.shared.load(
                key: key, recipients: recipients, slot: requested,
                preview: { try await store.previewShared(token: $0) },
                issue: { try await store.inviteShared(id: id) }
            )
            guard !Task.isCancelled else { return }
            requested = nil
            selection = value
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
                    .accessibilityLabel(lang("친구 초대 QR 코드", "友だち招待用のQRコード"))
                    .accessibilityIdentifier("sharing.qr")
            } else if loading {
                ProgressView().frame(height: 232)
            } else {
                Text(lang("QR 코드를 표시할 수 없어요. 아래 링크로 초대해 주세요.",
                          "QRコードを表示できません。下のリンクを共有してください。"))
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
