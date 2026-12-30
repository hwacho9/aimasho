import SwiftUI

struct LibraryEditor: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let openShared: (UUID) -> Void
    let book: DiaryBook?
    let fromDiary: Bool
    let create: (String, Date, [Int], String?) -> Void
    let cancel: (() -> Void)?
    let saved: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    var edits = DiaryFormEdits()
    @State private var title: String
    @State private var date: Date
    @State private var place: String
    @State private var people: Set<Int>
    @State private var inviting = false
    @State private var sharedID: UUID?
    @State private var removal: DiaryBook?
    @State private var busy = false
    @State private var failure: String?
    @FocusState private var writingTitle: Bool

    init(lang: Language, store: DiaryStore, openShared: @escaping (UUID) -> Void, book: DiaryBook?, day: Date?,
         fromDiary: Bool = false, create: @escaping (String, Date, [Int], String?) -> Void,
         cancel: (() -> Void)? = nil, saved: @escaping (Date) -> Void = { _ in }) {
        self.lang = lang
        self.store = store
        self.openShared = openShared
        self.book = book
        self.fromDiary = fromDiary
        self.create = create
        self.cancel = cancel
        self.saved = saved
        let joined = store.visibleArchive.joinedFriends.keys
        _people = State(initialValue: Set(book?.people ?? []).intersection(joined))
        _title = State(initialValue: book?.title ?? "")
        _place = State(initialValue: book?.place ?? "")
        // A calendar tile is midnight. Keep a useful fallback time for photos without EXIF.
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let selectedDate = day.flatMap {
            calendar.date(bySettingHour: calendar.component(.hour, from: now),
                          minute: calendar.component(.minute, from: now), second: 0, of: $0)
        }
        _date = State(initialValue: book?.calendarDate() ?? selectedDate ?? day ?? now)
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var editable: Bool { book?.sharing?.isOwner != false }
    private var tooLong: Bool { book?.sharing != nil && (cleanTitle.count > 60 || cleanTitle.utf8.count > 512) }
    private var nameLabel: String {
        book == nil ? lang("일기 제목", "日記のタイトル", "Diary title") : lang("앨범 이름", "アルバム名", "Album name")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(nameLabel).font(.headline)
                        Spacer()
                        StickerImage(kind: "cherry").frame(width: 48, height: 44)
                            .rotationEffect(.degrees(9)).accessibilityHidden(true)
                    }
                    TextField(lang("예) 비 오는 날의 카페", "例）雨の日のカフェ", "A rainy day at the café"), text: edits.track($title, .albumTitleInput))
                        .focused($writingTitle)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .textFieldStyle(.plain)
                        .frame(minHeight: 44)
                        .accessibilityLabel(nameLabel)
                        .accessibilityIdentifier("library.title")
                        .submitLabel(.done)
                    if tooLong {
                        Text(lang("이름은 60자 이내로 줄여 주세요.", "名前は60文字以内にしてください。", "Use 60 characters or fewer."))
                            .font(.footnote).foregroundStyle(Theme.coral)
                    }
                    Divider()
                    DatePicker(book == nil ? lang("기록할 날짜", "日付", "Diary date") : lang("앨범 날짜", "アルバムの日付", "Album date"),
                               selection: edits.track($date, .albumDateInput), displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("library.date")
                    if editable || !place.isEmpty {
                        Divider()
                        DiaryPlaceField(lang: lang, place: $place, shared: book?.sharing != nil, editable: editable)
                            .accessibilityIdentifier("library.place")
                    }
                }
                .disabled(!editable)
                .padding(20)
                .background {
                    RoundedRectangle(cornerRadius: 8).fill(.white)
                        .shadow(color: Theme.ink.opacity(0.08), radius: 5, y: 3)
                }
                .overlay(alignment: .top) {
                    Tape(left: false).frame(width: 68, height: 16).offset(y: -7)
                }
                if let shared = book?.sharing {
                    Label(shared.isOwner
                          ? lang("이름, 날짜, 장소를 바꾸면 모든 참여자에게 적용돼요.", "名前・日付・場所の変更は参加者全員に反映されます。",
                                 "Changes to the name, date, or place apply to everyone.")
                          : lang("앨범을 만든 사람만 이름, 날짜, 장소를 바꾸거나 앨범을 삭제할 수 있어요.",
                                 "名前・日付・場所の変更とアルバムの削除は作成者だけができます。",
                                 "Only the creator can edit the name, date, or place, or delete this album."),
                          systemImage: shared.isOwner ? "person.2" : "lock")
                        .font(.subheadline).foregroundStyle(Theme.teal)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("album.permission")
                }
                companions
                if let book, editable {
                    Divider()
                    Button(role: .destructive) {
                        DiaryAnalytics.shared.action(.albumDeleteRequest)
                        writingTitle = false
                        removal = book
                    } label: {
                        Label(lang("앨범 삭제", "アルバムを削除", "Delete album"), systemImage: "trash")
                            .font(.body.weight(.semibold)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("album.delete")
                }
            }
            .disabled(busy)
            .frame(maxWidth: 510)
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if editable {
                Button(action: save) {
                    HStack {
                        if busy { ProgressView().tint(.white) }
                        Label(book == nil ? lang("일기 만들기", "日記を作成", "Create diary") : lang("저장", "保存", "Save"),
                              systemImage: book == nil ? "book.closed" : "checkmark")
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill()).disabled(cleanTitle.isEmpty || tooLong || !DiaryPlace.isValid(place) || busy)
                .accessibilityIdentifier(book == nil ? "library.create" : "library.save")
                .frame(maxWidth: 510).padding(.horizontal, 22).padding(.vertical, 12)
                .background(Theme.paper)
            }
        }
        .background { ZStack { Theme.paper; PaperTexture().opacity(0.48) }.ignoresSafeArea() }
        .foregroundStyle(Theme.ink)
        .diaryScreen(book == nil ? .newDiary : .albumSettings)
        .navigationTitle(book == nil ? lang("새 일기", "新しい日記", "New diary")
                         : fromDiary ? lang.diarySettingsTitle : lang("앨범 설정", "アルバム設定", "Album settings"))
        .interactiveDismissDisabled(busy)
        .toolbar {
            if let cancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editable ? lang("취소", "キャンセル", "Cancel") : lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(book == nil ? .newDiaryCancel : .albumCancel)
                        cancel()
                    }
                    .disabled(busy)
                    .accessibilityIdentifier(book == nil ? "home.cancelNew" : "album.cancel")
                }
            }
        }
        .diaryDeleteConfirmation(lang: lang, removal: $removal) { id in
            guard let book, book.id == id, editable, !busy else { return }
            if book.sharing != nil {
                changeShared(book, deleting: true)
            } else {
                let deleted = store.deletePrivateAlbum(id)
                DiaryAnalytics.shared.action(deleted ? .albumDeleteSuccess : .albumDeleteFailed)
            }
        }
        .alert(lang("앨범을 변경하지 못했어요", "アルバムを変更できませんでした", "Couldn’t update the album"),
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: { Text(failure ?? "") }
        .onChange(of: book.map { store.book($0.id) == nil }) { _, gone in
            // Local and remote deletions leave through the same navigation path.
            if gone == true { dismiss() }
        }
        .sheet(isPresented: $inviting, onDismiss: {
            if let sharedID {
                self.sharedID = nil
                openShared(sharedID)
            } else if let book, book.sharing == nil, store.book(book.id)?.sharing != nil {
                // This editor's original local snapshot is no longer valid for editing.
                dismiss()
            }
        }) {
            SharingView(lang: lang, store: store, bookID: book?.id, incoming: nil,
                        initialTitle: cleanTitle, initialDate: date, initialPlace: place, fromDraft: book == nil) { id in
                sharedID = id
                inviting = false
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        #endif
    }

    private var hasUnsavedChanges: Bool {
        guard let book else { return false }
        if cleanTitle != book.title || DiaryPlace.normalized(place) != book.place ||
            !Calendar.current.isDate(date, inSameDayAs: book.calendarDate()) { return true }
        return book.sharing == nil && people != Set(book.people).intersection(store.visibleArchive.joinedFriends.keys)
    }

    private var companions: some View {
        let friends = store.visibleArchive.joinedFriends
        let canInvite = book?.sharing?.isOwner != false
        let inviteTitle = friends.isEmpty
            ? lang("링크로 친구 초대", "リンクで友だちを招待", "Invite friends by link")
            : lang("친구 목록이나 링크로 초대", "友だちリストやリンクから招待", "Invite from friends or by link")
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                DiaryAnalytics.shared.action(friends.isEmpty ? .albumInviteLink : .albumInviteFriends)
                writingTitle = false
                inviting = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: canInvite ? "person.badge.plus" : "person.2")
                        .font(.title3.bold()).frame(width: 40, height: 40).background(.white, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(canInvite ? inviteTitle : lang("참여자", "メンバー", "Members")).font(.headline)
                        if hasUnsavedChanges {
                            Text(lang("변경 사항을 먼저 저장해 주세요.", "変更を先に保存してください。", "Save your changes first."))
                                .font(.footnote)
                        } else if book == nil {
                            Text(lang("지금 초대하거나 나중에 일기에서 초대할 수 있어요.",
                                      "今でも、日記を作った後でも招待できます。",
                                      "Invite now or later from your diary."))
                                .font(.footnote).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.subheadline.bold())
                }
                .padding(16).foregroundStyle(Theme.teal)
                .background(Theme.linen, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain).disabled(hasUnsavedChanges)
            .accessibilityIdentifier("editor.inviteFriend")
            if let book, let shared = store.book(book.id)?.sharing, shared.base.members.count > 1 {
                NavigationLink {
                    DiaryModerationView(store: store, lang: lang, bookID: book.id)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "shield").frame(width: 40)
                        Text(lang("참여자 신고 및 차단", "メンバーの通報とブロック", "Report or block a member"))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.subheadline.bold())
                    }
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.teal)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(minHeight: 48)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("album.moderation")
            }
            if let book, book.sharing == nil, !friends.isEmpty {
                DisclosureGroup(lang("사진첩 분류", "アルバムの整理", "Organize by friend")) {
                    Text(lang("사진첩에만 표시되고 초대는 전송되지 않아요.",
                              "アルバムの分類にだけ使います。招待は送信されません。",
                              "Tags organize your albums without sending invitations."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                    tags(friends: friends, locked: book.creditedPeople.subtracting([0]))
                }
            }
        }
    }

    private func tags(friends: [Int: String], locked: Set<Int>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 89), spacing: 8)], spacing: 10) {
            ForEach(friends.sorted { $0.key < $1.key }, id: \.key) { id, name in
                let selected = people.contains(id)
                Button {
                    DiaryAnalytics.shared.action(selected ? .albumUntagFriend : .albumTagFriend)
                    writingTitle = false
                    if selected { people.remove(id) } else { people.insert(id) }
                } label: {
                    VStack(spacing: 4) {
                        AvatarView(person: id, size: 34, name: name)
                            .overlay(alignment: .bottomTrailing) {
                                if selected {
                                    Image(systemName: locked.contains(id) ? "lock.circle.fill" : "checkmark.circle.fill")
                                        .foregroundStyle(.white, Theme.teal).offset(x: 6, y: 3)
                                }
                            }
                        Text(name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(8).frame(maxWidth: .infinity)
                    .background(selected ? Theme.linen : .white, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.teal : Theme.ink.opacity(0.1)))
                }
                .buttonStyle(.plain).disabled(locked.contains(id))
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("editor.person.\(id)")
            }
        }
    }

    private func save() {
        guard editable, !busy, !cleanTitle.isEmpty, !tooLong, DiaryPlace.isValid(place) else { return }
        DiaryAnalytics.shared.action(book == nil ? .newDiaryCreate : .albumSave)
        if let book, book.sharing != nil { changeShared(book, deleting: false); return }
        // Only accepted accounts can be tagged. Keep old authors' credits intact.
        var members = people.intersection(store.visibleArchive.joinedFriends.keys)
        members.insert(0)
        if let book {
            members.formUnion(book.creditedPeople)
            // A title or date change must not remove a tag hidden after sign-out.
            members.formUnion(Set(book.people).subtracting(store.visibleArchive.joinedFriends.keys))
            if store.editPrivateAlbum(book.id, title: cleanTitle, date: date, people: members.sorted(), place: place) {
                finishSave(book)
            } else {
                DiaryAnalytics.shared.action(.albumSaveFailed)
                if !store.savingFailed { failure = DiaryServiceError.invalidRequest.diaryMessage(lang) }
            }
        } else {
            create(cleanTitle, date, members.sorted(), DiaryPlace.normalized(place))
        }
    }

    private func finishSave(_ original: DiaryBook) {
        DiaryAnalytics.shared.action(.albumSaveSuccess)
        if cleanTitle != original.title { DiaryAnalytics.shared.action(.albumTitleEdited) }
        if !Calendar.current.isDate(date, inSameDayAs: original.calendarDate()) {
            DiaryAnalytics.shared.action(.albumDateEdited)
        }
        saved(date)
        dismiss()
    }

    private func changeShared(_ book: DiaryBook, deleting: Bool) {
        writingTitle = false
        busy = true
        Task {
            defer { busy = false }
            do {
                if deleting {
                    try await store.deleteSharedAlbum(book)
                    DiaryAnalytics.shared.action(.albumDeleteSuccess)
                } else {
                    let changedPlace = DiaryPlace.normalized(place) != book.place
                    try await store.updateSharedAlbum(book, title: cleanTitle, date: date, place: changedPlace ? place : nil)
                    finishSave(book)
                }
            } catch DiaryServiceError.conflict {
                DiaryAnalytics.shared.action(deleting ? .albumDeleteFailed : .albumSaveFailed)
                failure = lang("앨범에 변경 내용이 있어요. 동기화 후 설정을 다시 열어 주세요.",
                               "アルバムに変更があります。同期後にもう一度設定を開いてください。",
                               "This album has changed. Reopen settings after it syncs.")
            } catch {
                DiaryAnalytics.shared.action(deleting ? .albumDeleteFailed : .albumSaveFailed)
                if !store.savingFailed { failure = error.diaryMessage(lang) }
            }
        }
    }
}
