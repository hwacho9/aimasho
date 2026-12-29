import SwiftUI
import UniformTypeIdentifiers

struct NoteSheet: View {
    let lang: Language
    let book: DiaryBook
    let notes: [DiaryNote]
    var initialNote: UUID?
    var canAdd = true
    let save: (DiaryNote) -> Void
    let remove: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sampleAuthor = 0
    var edits = DiaryFormEdits()
    @State private var words = ""
    @State private var editingID: UUID?
    @FocusState private var writing: Bool

    // Only the sample diary lets the reader choose a fictional author.
    private var author: Int {
        if book.isSample { return sampleAuthor }
        return notes.first(where: { $0.id == editingID })?.person ?? 0
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if book.isSample && book.people.count > 1 { sampleAuthors }
                    TextField(lang("이때 어떤 일이 있었어?", "このとき何があった？", "What happened here?"), text: edits.track($words, .noteInput), axis: .vertical)
                        .focused($writing)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain).padding()
                        .background(.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .onChange(of: words) { _, value in words = String(value.prefix(56)) }
                        .accessibilityIdentifier("note.body")
                    HStack {
                        Text(lang("사진 없이도 남길 수 있어요", "写真がなくても書けます", "You can add a note without a photo."))
                        Spacer()
                        Text("\(words.count) / 56").monospacedDigit()
                    }.font(.footnote).foregroundStyle(Theme.muted)
                    Button {
                        DiaryAnalytics.shared.action(editingID == nil ? .noteSubmit : .noteUpdateSubmit)
                        save(DiaryNote(id: editingID ?? UUID(), person: author, body: words.trimmingCharacters(in: .whitespacesAndNewlines)))
                    } label: {
                        Text(editingID == nil ? lang("한마디 붙이기", "書き込む", "Add note") : lang("수정 저장", "変更を保存", "Save changes"))
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill()).disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (editingID == nil && !canAdd))
                        .accessibilityIdentifier("note.submit")
                    ForEach(notes.reversed()) { note in
                        let name = book.participantName(note.person, lang: lang)
                        Divider()
                        HStack {
                            AvatarView(person: note.person, size: 25, name: name)
                            Text(name).bold()
                            Text(note.body).frame(maxWidth: .infinity, alignment: .leading)
                            if book.sharing == nil || note.person == 0 {
                                Button {
                                    DiaryAnalytics.shared.action(.noteSelectEdit)
                                    editingID = note.id
                                    sampleAuthor = note.person
                                    words = note.body
                                    writing = true
                                } label: {
                                    Image(systemName: "pencil").frame(width: 35, height: 35)
                                }.buttonStyle(.plain).accessibilityLabel(lang("한마디 수정", "ひと言を編集", "Edit note"))
                                Button(role: .destructive) {
                                    DiaryAnalytics.shared.action(.noteDeleteTap)
                                    if editingID == note.id { editingID = nil; words = "" }
                                    remove(note.id)
                                } label: {
                                    Image(systemName: "trash").frame(width: 35, height: 35)
                                }.buttonStyle(.plain).accessibilityLabel(lang("한마디 삭제", "ひと言を削除", "Delete note"))
                            }
                        }.font(.subheadline)
                    }
                }.padding(20)
            }
            .background(Theme.paper)
            .navigationTitle(lang("이때의 한마디", "このときのひと言", "Notes"))
            .onAppear {
                guard let note = notes.first(where: { $0.id == initialNote }),
                      book.sharing == nil || note.person == 0 else { return }
                sampleAuthor = note.person
                editingID = note.id
                words = note.body
                writing = true
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(.noteClose)
                        dismiss()
                    }
                }
            }
        }.diarySheet()
        .diaryScreen(.noteEditor)
    }

    private var sampleAuthors: some View {
        HStack {
            ForEach(book.people, id: \.self) { id in
                let name = book.participantName(id, lang: lang)
                Button {
                    if sampleAuthor != id { DiaryAnalytics.shared.action(.noteSampleAuthor) }
                    sampleAuthor = id
                } label: {
                    VStack(spacing: 6) {
                        AvatarView(person: id, size: 32, name: name)
                        Text(name).font(.caption.bold()).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(9)
                    .background(author == id ? Theme.linen : .white, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(author == id ? Theme.teal : .clear))
                }
                .buttonStyle(.plain).accessibilityAddTraits(author == id ? .isSelected : [])
            }
        }
    }
}

private struct DiaryJPEG: Transferable {
    let source: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { try PhotoFiles.storedJPEG($0.source) }
            .suggestedFileName("\(Brand.name)-photo.jpg")
    }
}

extension View {
    func photoDeleteConfirmation(lang: Language, shared: Bool, isPresented: Binding<Bool>,
                                 remove: @escaping () -> Void) -> some View {
        alert(lang("일기에서 이 사진을 삭제할까요?", "日記からこの写真を削除しますか？", "Delete this photo from the diary?"), isPresented: isPresented) {
            Button(lang("삭제", "削除", "Delete"), role: .destructive) {
                DiaryAnalytics.shared.action(.photoDeleteConfirm)
                remove()
            }
            .accessibilityIdentifier("photo.delete.confirm")
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                DiaryAnalytics.shared.action(.photoDeleteCancel)
            }
            .accessibilityIdentifier("photo.delete.cancel")
        } message: {
            Text(shared
                 ? lang("모든 참여자의 일기에서 삭제돼요. 기기의 사진 앱에 저장된 사진은 그대로 남아요.",
                        "参加者全員の日記から削除されます。端末の写真アプリに保存した写真は残ります。",
                        "This removes the photo from everyone’s diary. Copies in Photos will stay there.")
                 : lang("사진 앱에 저장된 원본은 그대로 남아요. 일기에만 있는 사진은 복구할 수 없어요.",
                        "写真アプリの元の写真は残ります。日記にしかない写真は復元できません。",
                        "Originals in Photos will stay there. If this diary holds the only copy, you can’t recover it."))
        }
    }
}

struct DetailSheet: View {
    let lang: Language
    let book: DiaryBook
    let photo: DiaryPhoto
    private var editable: Bool { book.canEditPhoto(photo) }
    @Binding var place: String
    let pick: () -> Void
    let retime: (Int, Date) -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var proposedMinute: Int?
    @State private var proposedDay: Date?

    private var originalDay: Date { book.day(for: photo.hourKey) }
    private var day: Date { proposedDay ?? originalDay }
    private var minute: Int { proposedMinute ?? photo.minute }

    private var timestamp: some View {
        PhotoTimestampPicker(lang: lang, day: Binding(get: { day }, set: { proposedDay = $0 }),
                             minute: Binding(get: { minute }, set: { proposedMinute = $0 }),
                             identifier: "photo") {
            // A single spin can produce many intermediate DatePicker updates.
            if proposedDay == nil && proposedMinute == nil { DiaryAnalytics.shared.action(.photoTimeEdit) }
        }
        .tint(Theme.teal)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                (PhotoFiles.image(photo.source) ?? Image(systemName: "photo"))
                    .resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    let name = book.participantName(photo.person, lang: lang)
                    AvatarView(person: photo.person, size: 29, name: name)
                    Text(name).bold().lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    if photo.source.hasSuffix(".jpg"), let preview = PhotoFiles.preview(photo.source) {
                        ShareLink(item: DiaryJPEG(source: photo.source),
                                  preview: SharePreview(Text(verbatim: Brand.name), image: preview)) {
                            Image(systemName: "square.and.arrow.up").frame(width: 42, height: 44)
                        }
                        .accessibilityLabel(lang("사진 한 장 내보내기", "写真を一枚書き出す", "Export photo"))
                        .accessibilityIdentifier("photo.share")
                        .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.photoShareTap) })
                    }
                }
                if editable {
                    timestamp
                } else {
                    Text(verbatim: book.pageDayStamp(at: photo.hourKey, lang: lang) + "  " + photo.time)
                        .monospacedDigit()
                }
                if editable || !place.isEmpty {
                    DiaryPlaceField(lang: lang, place: $place, shared: book.sharing != nil, editable: editable,
                                    title: lang("사진 장소", "写真の場所", "Photo location"))
                        .accessibilityIdentifier("detail.place")
                }
                if editable && (day != originalDay || minute != photo.minute) {
                    Text(lang("사진만 옮겨요. 한마디와 스티커는 원래 페이지에 남아요.",
                              "写真だけ移動します。ひと言とシールは元のページに残ります。",
                              "Only the photo moves. Notes and stickers stay on the original page."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Button {
                        DiaryAnalytics.shared.action(.photoRetimeSubmit)
                        retime(minute, day)
                    } label: {
                        Label(lang("날짜와 시간 변경", "日時を変更", "Change date and time"), systemImage: "calendar.badge.clock")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill(tint: Theme.teal))
                    .accessibilityIdentifier("photo.retime")
                } else {
                    Button {
                        DiaryAnalytics.shared.action(.photoStarTap)
                        pick()
                    } label: {
                        Label(photo.isPick ? lang("별표 떼기", "星を外す", "Remove star") : lang("별표 붙이기", "星をつける", "Add star"),
                              systemImage: photo.isPick ? "star.slash" : "star.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill(tint: Theme.teal))
                }
                if editable {
                    Button(role: .destructive) {
                        DiaryAnalytics.shared.action(.photoDetailDeleteTap)
                        removing = true
                    } label: {
                        Label(lang("사진 삭제", "写真を削除", "Delete photo"), systemImage: "trash")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.coral.opacity(0.08), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(red: 0.72, green: 0.17, blue: 0.12))
                    .accessibilityIdentifier("photo.delete")
                    .photoDeleteConfirmation(lang: lang, shared: book.sharing != nil,
                                             isPresented: $removing, remove: remove)
                } else {
                    Text(lang("사진을 올린 사람만 날짜, 시간, 장소를 바꾸거나 사진을 삭제할 수 있어요.",
                              "日時や場所を変更したり写真を削除したりできるのは投稿した人だけです。",
                              "Only the person who added this photo can edit its date, time or location, or delete it."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(20).background(Theme.paper)
            .navigationTitle(lang("사진 보기", "写真を見る", "Photo"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(.photoDetailClose)
                        dismiss()
                    }
                    .accessibilityIdentifier("detail.close")
                }
            }
        }.diarySheet()
        .diaryScreen(.photoDetail)
    }
}

struct SettingsSheet: View {
    @State private var hasSavedAccount = false
    @State private var reviewingAccount = false
    @ObservedObject var store: DiaryStore
    @AppStorage("diary.sharing.nickname", store: .diaryPreferences) private var myName = ""
    @State private var editingName = false
    var edits = DiaryFormEdits()
    let lang: Language
    let selectLanguage: (Language) -> Void
    let invite: () -> Void
    let openAlbum: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                #if os(iOS)
                AppleAccountSection(store: store, lang: lang, showConsent: { reviewingAccount = true })
                #endif
                Section {
                    LanguagePicker(lang: lang, select: selectLanguage)
                        .accessibilityIdentifier("settings.language")
                }
                Section {
                    #if os(iOS)
                    if let account = store.appleAccount {
                        Button {
                            DiaryAnalytics.shared.action(.settingsEditProfile)
                            editingName = true
                        } label: {
                            HStack {
                                AvatarView(person: 0, size: 42)
                                Text(store.profileName ?? lang("이름 설정", "名前を設定", "Set your name"))
                                Spacer()
                                Image(systemName: "pencil")
                            }
                        }
                        .accessibilityIdentifier("settings.editName")
                        .disabled(store.requiresConsent || account.needsLogin || store.accountBusy)
                        .sheet(isPresented: $editingName) {
                            DiaryProfileEditor(store: store, lang: lang, uid: account.uid, editing: true,
                                               done: { editingName = false }, cancel: { editingName = false })
                        }
                    } else { guestProfile }
                    #else
                    guestProfile
                    #endif
                } header: {
                    Text(lang("내 프로필", "自分のプロフィール", "My profile"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lang("친구를 초대하거나 초대에 응할 때 이 이름을 사용해요. 아이콘은 이미 참여한 일기에도 표시돼요.",
                                  "この名前はこれから作成・参加する日記で使います。アイコンは今までの日記にも表示されます。",
                                  "Your name is used in diaries you create or join from now on. Your picture also updates in existing shared diaries."))
                        if store.avatarPending {
                            Label(lang("아이콘을 기기에 저장했어요. 동기화 대기 중입니다.", "アイコンは端末に保存され、同期待ちです。",
                                       "Profile picture saved on this device. Waiting to sync."),
                                  systemImage: "icloud.and.arrow.up")
                                .accessibilityIdentifier("settings.avatarPending")
                        }
                    }
                }
                let friends = store.visibleArchive.joinedFriends
                Section {
                    let title = lang("친구 목록", "友達一覧", "Friends")
                    let count = lang("\(friends.count)명", "\(friends.count)人", "\(friends.count)")
                    NavigationLink {
                        FriendsList(store: store, lang: lang, invite: invite, openAlbum: openAlbum)
                            .navigationTitle(title)
                    } label: {
                        HStack {
                            Label(title, systemImage: "person.2")
                            Spacer()
                            CompanionFaces(group: CompanionGroup(Array(friends.keys.sorted().prefix(3))), friends: friends)
                            Text(count).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .accessibilityLabel(title)
                    .accessibilityValue(count)
                    .accessibilityIdentifier("settings.friends")
                    .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.settingsFriendsTap) })
                    Button {
                        DiaryAnalytics.shared.action(.settingsInvite)
                        invite()
                    } label: {
                        Label(lang("친구 초대", "友だちを招待", "Invite friends"), systemImage: "person.badge.plus")
                    }
                    .accessibilityIdentifier("settings.inviteFriend")
                }
                #if os(iOS)
                DiaryNotificationSettings(store: store, lang: lang)
                #endif
                Section(lang("개인정보 및 안전", "プライバシーと安全", "Privacy and safety")) {
                    #if os(iOS)
                    if DiaryAnalytics.shared.isAvailable { DiaryPrivacyButton(lang: lang) }
                    #endif
                    DiaryConsentSettings(store: store, lang: lang)
                    DiaryModerationSettings(store: store, lang: lang)
                        .disabled(store.requiresConsent && store.avatarOwnerID != nil)
                }
                DiaryLegalSettings(lang: lang)
                DiaryDeletionSettings(store: store, lang: lang, saved: hasSavedAccount)
            }
            .diarySettingsForm()
            .diaryScreen(.settings)
            #if os(iOS)
            .appleConsentSheet($reviewingAccount, store: store, lang: lang)
            #endif
            .task(id: store.appleAccount) {
                // A guest who only previewed an invitation has no shared books.
                guard let client = store.accountService else { return }
                hasSavedAccount = (try? await client.hasSavedAccount()) ?? false
            }
            .navigationTitle(lang("일기 설정", "日記の設定", "Diary settings"))
            .onChange(of: store.appleAccount) { _, _ in editingName = false }
            .interactiveDismissDisabled(store.accountBusy && !store.restoringBooks)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(lang("완료", "完了", "Done")) {
                    DiaryAnalytics.shared.action(.settingsDone)
                    dismiss()
                }
                .disabled(store.accountBusy && !store.restoringBooks)
                .accessibilityIdentifier("settings.done")
            } }
        }.diarySheet()
    }

    @ViewBuilder private var guestProfile: some View {
        Button {
            DiaryAnalytics.shared.action(.settingsEditAvatar)
            editingName = true
        } label: {
            HStack {
                AvatarView(person: 0, size: 42)
                Text(lang("내 아이콘 변경", "アイコンを変更", "Change profile picture"))
                Spacer()
                Image(systemName: "pencil")
            }
        }.accessibilityIdentifier("settings.editAvatar")
        .sheet(isPresented: $editingName) {
            GuestAvatarEditor(lang: lang, store: store)
        }
        TextField(lang("내 이름 · 12자 이내", "自分の名前・12文字以内", "Your name · Up to 12 characters"),
                  text: edits.track($myName, .settingsEditGuestName))
            .onChange(of: myName) { _, value in
                if value.count > CompanionDirectory.nameLimit {
                    myName = String(value.prefix(CompanionDirectory.nameLimit))
                }
            }
            .accessibilityIdentifier("settings.myName")
    }
}

private struct FriendsList: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    let invite: () -> Void
    let openAlbum: (Int) -> Void

    var body: some View {
        let archive = store.visibleArchive
        let friends = archive.joinedFriends
        Group {
            if friends.isEmpty {
                VStack(spacing: 14) {
                    StickerImage(kind: "heart").frame(width: 64, height: 64).accessibilityHidden(true)
                    Text(lang("아직 친구가 없어요", "まだ友だちがいません", "No friends yet"))
                        .font(.title3.bold()).accessibilityIdentifier("friends.empty")
                    Text(lang("초대 링크로 같은 일기에 참여하면\n여기에 친구가 표시돼요.",
                              "招待リンクから同じ日記に参加すると、\nここに友だちが表示されます。",
                              "Friends appear here when you join the same diary using an invite link."))
                        .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    inviteButton.buttonStyle(ActionPill(tint: Theme.teal)).padding(.top, 6)
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let shelves = CompanionShelf.shelves(books: archive.books, pinned: [])
                List {
                    ForEach(shelves) { shelf in
                        if shelf.group.people.count == 1, let id = shelf.group.people.first, let name = friends[id] {
                            friendRow(id: id, name: name, books: shelf.books)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .toolbar { ToolbarItem(placement: .primaryAction) { inviteButton } }
            }
        }
        .background(Theme.paper)
        .diaryScreen(.friends)
    }

    private var inviteButton: some View {
        Button {
            DiaryAnalytics.shared.action(.friendsInvite)
            invite()
        } label: {
            Label(lang("친구 초대", "友だちを招待", "Invite friends"), systemImage: "person.badge.plus")
        }.accessibilityIdentifier("friends.invite")
    }

    private func friendRow(id: Int, name: String, books: [DiaryBook]) -> some View {
        let count = lang("일기 \(books.count)권", "日記 \(books.count)冊",
                         lang.count(books.count, "diary", "diaries"))
        let title = books.first { $0.sharing != nil }?.title
        return Button {
            DiaryAnalytics.shared.action(.friendsOpenAlbum)
            openAlbum(id)
        } label: {
            HStack(spacing: 12) {
                AvatarView(person: id, size: 46, name: name)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline).foregroundStyle(Theme.ink)
                    if let title { Text(title).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Text(count).font(.subheadline).foregroundStyle(Theme.teal)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityLabel(name)
        .accessibilityValue([title, count].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(lang("이 친구의 사진첩 열기", "この友だちのアルバムを開く", "Open this friend’s album"))
        .accessibilityIdentifier("settings.member.\(id)")
    }
}

private struct GuestAvatarEditor: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    @State private var draft: DiaryAvatar?
    @State private var initialAvatar: DiaryAvatar?
    @State private var loading = false
    @Environment(\.dismiss) private var dismiss
    private let uid: String?

    init(lang: Language, store: DiaryStore) {
        self.lang = lang
        self.store = store
        uid = store.avatarOwnerID
        _draft = State(initialValue: store.avatars[0])
        _initialAvatar = State(initialValue: store.avatars[0])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DiaryAvatarPicker(lang: lang, selection: $draft, loading: $loading)
                    .frame(maxWidth: 460).padding(22)
            }
            .background(Theme.paper)
            .navigationTitle(lang("내 아이콘", "自分のアイコン", "Profile picture"))
            .onChange(of: store.avatars[0]) { _, latest in
                guard !loading, draft == initialAvatar else { return }
                initialAvatar = latest
                draft = latest
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル", "Cancel")) {
                        DiaryAnalytics.shared.action(.guestAvatarCancel)
                        dismiss()
                    }.accessibilityIdentifier("avatar.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(lang("저장", "保存", "Save")) {
                        DiaryAnalytics.shared.action(.guestAvatarSave)
                        if draft != initialAvatar { store.chooseAvatar(draft, uid: uid) }
                        dismiss()
                    }.disabled(loading).accessibilityIdentifier("avatar.save")
                }
            }
        }.diarySheet()
        .diaryScreen(.guestAvatar)
    }
}
