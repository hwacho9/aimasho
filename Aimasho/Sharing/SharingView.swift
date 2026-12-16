import SwiftUI
import CoreImage.CIFilterBuiltins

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

    private var book: DiaryBook? { store.archive.books.first { $0.id == (bookID ?? createdID) } }
    private var cleanName: String { CompanionDirectory.normalized(nickname) }
    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var token: String? { DiaryLink.token(from: link) }
    private var canSubmit: Bool {
        store.sharingAvailable && !cleanName.isEmpty && cleanName.count <= CompanionDirectory.nameLimit &&
            (joining ? token != nil : (1...60).contains(cleanTitle.count))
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
                    if !store.sharingAvailable {
                        Label(lang("아직 공유 서버가 연결되지 않았어요. 개인 일기는 계속 쓸 수 있어요.",
                                   "共有サーバーが未設定です。個人の日記は引き続き使えます。"),
                              systemImage: "icloud.slash")
                            .font(.subheadline).foregroundStyle(Theme.teal)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("sharing.unavailable")
                    }
                    if let book {
                        InvitationPanel(lang: lang, store: store, book: book, recipients: recipients,
                                        busy: $busy, failure: $failure)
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
            if let incoming { receive(incoming) }
        }
        .onChange(of: incoming) { _, value in
            if let value, !busy { receive(value) }
        }
        .interactiveDismissDisabled(busy || createdID != nil)
        .diarySheet()
    }

    private func receive(_ value: String) {
        joining = true
        link = value
        failure = nil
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

private struct InvitationPanel: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let book: DiaryBook
    let recipients: [Int]
    @Binding var busy: Bool
    @Binding var failure: String?
    @State private var tickets: [DiaryInvite] = []
    @State private var index = 0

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
            } else {
                if tickets.indices.contains(index) { pass(tickets[index]) }
                Text(lang("링크는 24시간 동안 한 명만 쓸 수 있어요. 먼저 참여한 사람이 모든 사진을 볼 수 있으니 친구마다 다른 링크를 보내세요.",
                          "各リンクは24時間有効で、先着1名がすべての写真を見られます。友だちごとに別のリンクを送ってください。"))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if tickets.count < 7 {
                    Button(action: issue) {
                        Label(issueTitle, systemImage: "qrcode")
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(Theme.teal)
                            .background(Theme.linen, in: Capsule())
                    }
                    .font(.subheadline.bold()).buttonStyle(.plain).disabled(!store.sharingAvailable)
                    .accessibilityIdentifier(tickets.isEmpty ? "sharing.invite" : "sharing.next")
                }
                if tickets.count > 1 {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(tickets.indices, id: \.self) { slot in
                                Button { index = slot } label: {
                                    Text(recipient(slot)).font(.subheadline.bold()).padding(.horizontal, 14)
                                        .frame(minHeight: 44).foregroundStyle(slot == index ? .white : Theme.teal)
                                        .background(slot == index ? Theme.teal : Theme.linen, in: Capsule())
                                }
                                .buttonStyle(.plain).accessibilityAddTraits(slot == index ? .isSelected : [])
                            }
                        }
                    }
                }
            }
        }
    }

    private func recipient(_ slot: Int) -> String {
        recipients.indices.contains(slot) ? lang.name(recipients[slot]) : lang("초대장 \(slot + 1)", "招待状 \(slot + 1)")
    }

    private var issueTitle: String {
        if recipients.indices.contains(tickets.count) {
            let name = recipient(tickets.count)
            return lang("\(name)에게 보낼 링크와 QR 만들기", "\(name)へのリンクとQRを作る")
        }
        return tickets.isEmpty ? lang("링크와 QR 만들기", "リンクとQRを作る")
                               : lang("다른 친구의 초대장 만들기", "次の友だちの招待状を作る")
    }

    private func pass(_ ticket: DiaryInvite) -> some View {
        let url = DiaryLink.url(token: ticket.token)
        let expiration = Date(timeIntervalSince1970: TimeInterval(ticket.expiresAt))
        return TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(spacing: 5) {
                Text(recipient(index)).font(.headline)
                if expiration > context.date {
                    InvitationQR(url: url, lang: lang).id(url)
                    Label(expiration.formatted(.dateTime.month().day().hour().minute().locale(lang.locale))
                          + lang("까지 · 한 번만", "まで・1回限り"), systemImage: "clock")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    ShareLink(item: url.absoluteString) {
                        Label(lang("초대 링크 공유", "招待リンクを共有"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ActionPill()).padding(.top, 9).accessibilityIdentifier("sharing.share")
                } else {
                    Text(lang("기한이 지난 초대장이에요.", "この招待状は期限切れです。"))
                }
            }
            .frame(maxWidth: .infinity).padding(17).privacySensitive()
            .background {
                RoundedRectangle(cornerRadius: 9).fill(.white)
                    .shadow(color: Theme.ink.opacity(0.09), radius: 5, y: 3)
            }
            .overlay(alignment: .top) { Tape(left: true).frame(width: 68, height: 16).offset(y: -7) }
        }
    }

    private func issue() {
        guard !busy else { return }
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let ticket = try await store.inviteShared(id: book.id)
                tickets.append(ticket)
                index = tickets.count - 1
            } catch { failure = error.diaryMessage(lang) }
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
