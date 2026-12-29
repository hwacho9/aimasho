import SwiftUI

extension View {
    func diaryDeleteConfirmation(lang: Language, removal: Binding<DiaryBook?>,
                                 delete: @escaping (UUID) -> Void) -> some View {
        let shared = removal.wrappedValue?.sharing != nil
        let question = shared ? lang("모두의 앨범을 삭제할까요?", "全員のアルバムを削除しますか？", "Delete this album for everyone?")
                              : lang("이 일기 한 권을 삭제할까요?", "この日記をまるごと削除しますか？", "Delete this entire diary?")
        return alert(question, isPresented: Binding(
            get: { removal.wrappedValue != nil }, set: { if !$0 { removal.wrappedValue = nil } }
        ), presenting: removal.wrappedValue) { book in
            Button(shared ? lang("모두에게서 삭제", "全員から削除", "Delete for everyone") : lang("일기 전체 삭제", "この日記を削除", "Delete entire diary"),
                   role: .destructive) {
                DiaryAnalytics.shared.action(.albumDeleteConfirm)
                delete(book.id)
            }
            .accessibilityIdentifier("diary.delete.confirm")
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                DiaryAnalytics.shared.action(.albumDeleteCancel)
            }
            .accessibilityIdentifier("diary.delete.cancel")
        } message: { book in
            Text(shared ? lang(
                "‘\(book.title)’의 사진과 한마디가 모든 참여자의 사진첩에서 사라지고 초대 링크도 만료돼요. 삭제하면 복구할 수 없어요.",
                "「\(book.title)」の写真とひと言が全員のアルバムから消え、招待リンクも無効になります。削除すると元に戻せません。",
                "Photos and notes in “\(book.title)” will be deleted for everyone. Invite links will stop working. You can’t undo this."
            ) : lang(
                "‘\(book.title)’의 모든 페이지가 삭제돼요. 일기에만 있는 사진과 한마디는 복구할 수 없어요. 사진 앱의 원본은 그대로 남아요.",
                "「\(book.title)」の全ページを削除します。日記にしかない写真やひと言は復元できません。写真アプリの元の写真は残ります。",
                "All pages in “\(book.title)” will be deleted. You can’t recover photos or notes stored only in this diary. Originals in Photos will stay there."
            ))
        }
    }
}

struct AlbumSettingsButton: View {
    let lang: Language
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape.fill").font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.ink).frame(width: 31, height: 31)
                .background(Theme.paper, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(4)
        .accessibilityLabel(lang("\(title) 앨범 설정", "「\(title)」のアルバム設定", "Album settings for \(title)"))
    }
}

extension DiaryBook {
    var cardAccessibilityTitle: String {
        [title, displayPlace].compactMap { $0 }.joined(separator: ", ")
    }

    func dateStamp(_ lang: Language) -> String {
        if lang == .en {
            return calendarDate().formatted(.dateTime.year().month(.abbreviated).day().locale(lang.locale))
        }
        return calendarDate().formatted(.verbatim("\(year: .defaultDigits).\(month: .twoDigits).\(day: .twoDigits)",
                                                   locale: lang.locale, timeZone: .current, calendar: .init(identifier: .gregorian)))
    }
}

struct DiaryPlaceCaption: View {
    let place: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "mappin.and.ellipse").accessibilityHidden(true)
            Text(verbatim: place).lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.teal)
    }
}

extension CompanionGroup {
    func title(_ lang: Language, friends: [Int: String]) -> String {
        people.compactMap { friends[$0] }.joined(separator: " · ")
    }
}

struct CompanionPins: DynamicProperty {
    @AppStorage("diary.pinnedCompanions", store: .diaryPreferences) private var saved = ""

    var ids: Set<String> { Set(saved.split(separator: ",").map(String.init)) }

    func toggle(_ group: CompanionGroup) {
        var next = ids
        if !next.insert(group.id).inserted { next.remove(group.id) }
        saved = next.sorted().joined(separator: ",")
    }
}

struct LibraryView: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    let books: [DiaryBook]
    let activeID: UUID?
    @Binding var group: CompanionGroup?
    let open: (UUID) -> Void
    let create: (String, Date, [Int], String?) -> Void
    let delete: (UUID) -> Void
    let capture: () -> Void
    let shared: (UUID, Int) -> Void
    private var friends: [Int: String] { store.visibleArchive.joinedFriends }

    var pins = CompanionPins()
    @Environment(\.dismiss) private var dismiss
    @State private var calendarVisible = false
    @State private var month = Date()
    @State private var day: Date?
    @State private var query = ""
    @State private var showingEditor = false
    @State private var editing: DiaryBook?
    @State private var removal: DiaryBook?
    @State private var creatingShared = false
    @State private var invitationError: String?
    @State private var draftID = UUID()
    @State private var missingName = false
    @State private var created: UUID?

    private var filtering: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let index = LibraryIndex(books: books, month: calendarVisible ? month : nil,
                                 day: day, query: query, group: group)
        NavigationStack {
            VStack(spacing: 0) {
                if let group { groupBar(group) }
                filters
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if calendarVisible {
                            LibraryCalendar(lang: lang, index: index, month: $month, selected: $day)
                        }
                        if index.books.isEmpty {
                            if index.samples.isEmpty || !filtering {
                                emptyState
                            }
                        } else {
                            shelf(index.books, title: shelfTitle)
                        }
                        if !index.samples.isEmpty {
                            shelf(index.samples, title: lang("예시 일기", "サンプル日記", "Sample diaries"))
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(maxWidth: 680).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        if let group {
                            Text(inviteHint(group))
                                .font(.footnote).foregroundStyle(Theme.teal)
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 16).padding(.top, 8)
                        }
                        actions
                    }.background(Theme.paper)
                }
            }
            .background { ZStack { Theme.paper; PaperTexture().opacity(0.48) }.ignoresSafeArea() }
            .foregroundStyle(Theme.ink)
            .diaryScreen(calendarVisible ? .calendar : .library)
            .navigationTitle(lang("사진첩", "アルバム", "Album"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        DiaryAnalytics.shared.action(.libraryClose)
                        dismiss()
                    } label: {
                        Label(lang("닫기", "閉じる", "Close"), systemImage: "xmark")
                    }
                    .accessibilityIdentifier("library.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        DiaryAnalytics.shared.action(calendarVisible ? .libraryShowGrid : .libraryShowCalendar)
                        if !calendarVisible {
                            month = index.books.first { $0.id == activeID }?.calendarDate()
                                ?? index.books.first?.calendarDate() ?? .now
                        }
                        day = nil
                        calendarVisible.toggle()
                    } label: {
                        Label(calendarVisible ? lang("전체 일기", "すべての日記", "All diaries") : lang("달력", "カレンダー", "Calendar"),
                              systemImage: calendarVisible ? "square.grid.2x2" : "calendar")
                    }
                    .accessibilityIdentifier("library.calendar")
                }
            }
            .navigationDestination(isPresented: $showingEditor) {
                LibraryEditor(lang: lang, store: store, openShared: open, book: editing, day: day, create: create, saved: { newDate in
                    if calendarVisible {
                        month = newDate
                        day = newDate
                    }
                    query = ""
                })
            }
            .diaryDeleteConfirmation(lang: lang, removal: $removal, delete: delete)
        }
        .tint(Theme.teal)
        .environment(\.locale, lang.locale)
        .disabled(creatingShared)
        .interactiveDismissDisabled(creatingShared)
        .onChange(of: group) { draftID = UUID() }
        .onChange(of: day) { draftID = UUID() }
        .alert(lang("초대를 보내지 못했어요", "招待を送れませんでした", "Couldn’t send the invitation"),
               isPresented: Binding(get: { invitationError != nil }, set: { if !$0 { invitationError = nil } })) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: { Text(invitationError ?? "") }
        .sheet(isPresented: $missingName, onDismiss: {
            if let created {
                let count = store.book(created)?.sharing?.pendingPeople.count ?? 0
                if count > 0 { shared(created, count) } else { open(created) }
            }
        }) {
            SharingView(lang: lang, store: store, bookID: nil, incoming: nil,
                        initialTitle: defaultTitle, initialDate: day ?? .now, people: group?.people ?? []) { id in
                created = id
                missingName = false
            }
        }
    }

    private func groupBar(_ group: CompanionGroup) -> some View {
        let pinned = pins.ids.contains(group.id)
        return HStack(spacing: 12) {
            CompanionFaces(group: group, friends: friends)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.title(lang, friends: friends)).font(.headline).lineLimit(2)
                Text(group.people.count == 1
                     ? lang("같이 보낸 모든 날", "一緒に過ごした日", "Days together")
                     : lang("이 멤버로 만난 날", "このメンバーで過ごした日", "Days with this group"))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button {
                DiaryAnalytics.shared.action(pinned ? .libraryUnpin : .libraryPin)
                pins.toggle(group)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.body.bold())
                    Text(pinned ? lang("고정 해제", "解除", "Unpin") : lang("홈 고정", "固定", "Pin to Home")).font(.caption2.bold())
                }
                .fixedSize().frame(minWidth: 50, minHeight: 44)
                .foregroundStyle(pinned ? Theme.coral : Theme.teal)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(pinned ? "library.unpin" : "library.pin")
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Theme.linen.opacity(0.6))
    }

    private func choose(_ value: CompanionGroup?) {
        if let value {
            DiaryAnalytics.shared.action(value.people.count == 1 ? .libraryFilterFriend : .libraryFilterGroup)
        } else {
            DiaryAnalytics.shared.action(.libraryFilterAll)
        }
        group = value
        day = nil
        query = ""
        if calendarVisible {
            month = LibraryIndex(books: books, group: value).books.first?.calendarDate() ?? .now
        }
    }

    private func clearSearch() {
        DiaryAnalytics.shared.action(.libraryClearSearch)
        query = ""
    }

    private var filters: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField(lang("제목, 장소, 장면, 한마디 검색", "タイトル・場所・シーン・ひと言", "Titles, places, scenes, notes"), text: $query)
                    .textFieldStyle(.plain).accessibilityIdentifier("library.search")
                    // The library filters live. Count entry into search once, never individual edits.
                    .onChange(of: filtering) { _, active in
                        if active { DiaryAnalytics.shared.action(.librarySearch) }
                    }
                if !query.isEmpty {
                    Button(action: clearSearch) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                            .frame(width: 36, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang("검색어 지우기", "検索をクリア", "Clear search"))
                }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(minHeight: 44)
            .background(Theme.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            Menu {
                Button(lang("전체 사진첩", "すべての日記", "All albums")) { choose(nil) }
                    .accessibilityIdentifier("library.filter.0")
                Section(lang("친구", "友だち", "Friends")) {
                    ForEach(friends.keys.sorted(), id: \.self) { id in
                        filterButton(CompanionGroup([id]))
                    }
                }
                let groups = CompanionShelf.shelves(books: books, pinned: pins.ids,
                                                    knownPeople: Set(friends.keys))
                    .filter { $0.group.people.count > 1 && Set(friends.keys).isSuperset(of: $0.group.people) }
                if !groups.isEmpty {
                    Section(lang("모임", "グループ", "Groups")) {
                        ForEach(groups) { filterButton($0.group) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: group == nil ? "person.2" : "person.2.fill")
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .padding(.horizontal, 11).frame(minHeight: 44)
                .foregroundStyle(Theme.teal)
                .background(Theme.linen, in: RoundedRectangle(cornerRadius: 14))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(lang("함께한 사람", "一緒にいた人", "Filter by people"))
            .accessibilityValue(group?.title(lang, friends: friends) ?? lang("전체", "すべて", "All"))
            .accessibilityIdentifier("library.people")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.paper)
    }

    private func filterButton(_ value: CompanionGroup) -> some View {
        Button { choose(value) } label: {
            if group == value { Label(value.title(lang, friends: friends), systemImage: "checkmark") }
            else { Text(value.title(lang, friends: friends)) }
        }
        .accessibilityIdentifier("library.filter.\(value.id)")
    }

    private var shelfTitle: String {
        if let day { return day.formatted(.dateTime.month().day().weekday().locale(lang.locale)) }
        if calendarVisible { return month.formatted(.dateTime.year().month(.wide).locale(lang.locale)) }
        return filtering ? lang("검색 결과", "検索結果", "Search results") : lang("내 일기", "わたしの日記", "My diaries")
    }

    private func shelf(_ items: [DiaryBook], title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Text("\(items.count)").font(.subheadline.monospacedDigit().bold()).foregroundStyle(Theme.muted)
                Spacer()
                if day != nil {
                    Button(lang("한 달 전체", "月全体", "Full month")) {
                        DiaryAnalytics.shared.action(.libraryFullMonth)
                        day = nil
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal).font(.subheadline.bold())
                }
            }
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 18) {
                ForEach(items) { book in
                    LibraryBookCard(lang: lang, book: book, active: activeID == book.id) {
                        DiaryAnalytics.shared.action(.libraryOpenDiary)
                        open(book.id)
                    } edit: {
                        DiaryAnalytics.shared.action(.libraryAlbumSettings)
                        editing = book
                        showingEditor = true
                    } delete: {
                        DiaryAnalytics.shared.action(.libraryAlbumDelete)
                        removal = book
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            StickerImage(kind: filtering ? "flower" : "camera")
                .frame(width: 60, height: 60).rotationEffect(.degrees(-8))
                .accessibilityHidden(true)
            if filtering {
                Text(lang("일기를 찾지 못했어요", "日記が見つかりません", "No diaries found")).font(.headline)
                Button(lang("검색어 지우기", "検索をクリア", "Clear search"), action: clearSearch)
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
            } else if let day {
                let label = day.formatted(.dateTime.month().day().locale(lang.locale))
                Text(lang("\(label)에 남긴 일기가 없어요", "\(label)の日記はまだありません", "No diaries for \(label)"))
                    .font(.headline)
                if group == nil {
                    Button(lang("이 날짜로 새 일기", "この日の日記を書く", "New diary for this day"), action: startBook)
                        .buttonStyle(.plain).foregroundStyle(Theme.teal)
                }
            } else {
                Text(calendarVisible ? lang("이달은 아직 빈 페이지예요", "この月の日記はまだありません", "No diaries this month")
                     : lang("첫 페이지를 채워 볼까요?", "最初のページを飾ろう", "Ready for your first page?"))
                    .font(.headline)
                Text(lang("새 일기에서 날짜를 고르면 지난날도 기록할 수 있어요.",
                          "新しい日記で日付を選ぶと、過去の一日も残せます。",
                          "Choose a date when you start a diary to write about a past day."))
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 14)
    }

    private func startBook() {
        DiaryAnalytics.shared.action(.libraryNewDiary)
        editing = nil
        showingEditor = true
    }

    private var defaultTitle: String {
        let stamp = (day ?? .now).formatted(.dateTime.month().day().locale(lang.locale))
        return lang("\(stamp) 일기", "\(stamp)の日記", "Diary · \(stamp)")
    }

    private func inviteHint(_ group: CompanionGroup) -> String {
        let count = group.people.count
        if count > 7 {
            return lang("한 일기에 친구를 7명까지 초대할 수 있어요.", "1冊の日記に招待できる友だちは7人までです。",
                        "You can invite up to 7 friends per diary.")
        }
        if count == 1, let id = group.people.first, let name = friends[id] {
            return lang("새 일기를 만들면 \(name)님에게 바로 초대를 보내요.",
                        "日記を作ると、\(name)さんにすぐ招待が届きます。",
                        "\(name) will get an invitation as soon as you create the diary.")
        }
        return lang("새 일기를 만들면 이 모임의 친구 \(count)명에게 바로 초대를 보내요.",
                    "日記を作ると、このグループの友だち\(count)人にすぐ招待が届きます。",
                    "All \(count) friends in this group will get an invitation when you create the diary.")
    }

    private func invite(_ group: CompanionGroup) {
        guard !creatingShared else { return }
        DiaryAnalytics.shared.action(.libraryInviteGroup)
        guard !store.requiresConsent, let name = store.sharingName else {
            DiaryAnalytics.shared.action(.libraryInviteNeedsName)
            missingName = true
            return
        }
        creatingShared = true
        Task { @MainActor in
            do {
                let id = try await store.createShared(title: defaultTitle, date: day ?? .now, name: name,
                                                      people: group.people, id: draftID)
                shared(id, group.people.count)
            } catch {
                DiaryAnalytics.shared.action(.libraryInviteFailed)
                invitationError = error.diaryMessage(lang)
                creatingShared = false
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let group {
                Button { invite(group) } label: {
                    if creatingShared {
                        ProgressView().tint(.white).frame(maxWidth: .infinity)
                    } else {
                        Label(lang("새 일기 만들고 초대", "日記を作って招待", "Create diary & invite"), systemImage: "person.badge.plus")
                            .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(ActionPill())
                .disabled(!(1...7).contains(group.people.count))
                .accessibilityHint(inviteHint(group))
                .accessibilityIdentifier("library.sharing")
            } else {
                Button(action: startBook) {
                    Label(lang("새 일기", "新しい日記", "New diary"), systemImage: "plus")
                        .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill(tint: Theme.teal))
                .accessibilityIdentifier("library.new")
                #if os(iOS)
                Button {
                    DiaryAnalytics.shared.action(.libraryCapture)
                    capture()
                } label: {
                    Label(lang("오늘 찍기", "今日を撮る", "Take photo"), systemImage: "camera.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill())
                .accessibilityIdentifier("library.capture")
                #endif
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.paper)
    }
}

private struct LibraryBookCard: View {
    let lang: Language
    let book: DiaryBook
    let active: Bool
    let open: () -> Void
    let edit: () -> Void
    let delete: () -> Void

    private var stamp: String {
        book.calendarDate().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(lang.locale))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 7) {
                    LibraryThumbnail(source: book.libraryCover)
                        .aspectRatio(1.23, contentMode: .fit)
                        .overlay(alignment: .topLeading) {
                            if let shared = book.sharing {
                                Label("\(shared.base.members.count)", systemImage: "person.2.fill")
                                    .font(.caption.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 7).frame(height: 26)
                                    .background(Theme.teal, in: Capsule()).padding(5)
                                    .accessibilityHidden(true)
                            }
                        }
                        .overlay(alignment: .bottomLeading) { count }
                        .overlay(alignment: .bottomTrailing) {
                            if let sticker = book.scenes.keys.sorted().lazy.compactMap({ book.scenes[$0]?.stickers.first }).first {
                                StickerImage(kind: sticker.kind).frame(width: 38, height: 38)
                                    .rotationEffect(.degrees(9)).offset(x: 4, y: 6)
                                    .accessibilityHidden(true)
                            }
                        }
                    Text(book.title)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .lineLimit(2).multilineTextAlignment(.leading).padding(.horizontal, 3)
                    if let place = book.displayPlace {
                        DiaryPlaceCaption(place: place).padding(.horizontal, 3)
                    }
                    Text(stamp).font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 3)
                }
                .padding(7).padding(.bottom, 4)
                .background {
                    RoundedRectangle(cornerRadius: 5).fill(book.paperStyle.page)
                        .shadow(color: Theme.ink.opacity(0.12), radius: 3, y: 2)
                }
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? book.paperStyle.binding : Theme.ink.opacity(0.11),
                                                                 lineWidth: active ? 1.5 : 0.7))
                .overlay(alignment: .top) {
                    Tape(left: !active)
                        .environment(\.diaryPaper, book.paperStyle)
                        .frame(width: 58, height: 14).offset(y: -6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(cardLabel)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("library.book.\(book.id)")

            .contextMenu {
                if !book.isSample {
                    Button(action: edit) {
                        Label(lang("앨범 설정", "アルバム設定", "Album settings"), systemImage: "gearshape")
                    }.accessibilityIdentifier("library.edit")
                }
                if book.sharing == nil {
                    Button(role: .destructive, action: delete) {
                        Label(lang("일기 전체 삭제", "この日記をまるごと削除", "Delete entire diary"), systemImage: "trash")
                    }.accessibilityIdentifier("library.delete")
                }
            }
            if !book.isSample {
                AlbumSettingsButton(lang: lang, title: book.title, action: edit)
                    .accessibilityIdentifier("library.albumSettings.\(book.id)")
            }
        }
        .padding(.top, 5)
    }

    private var cardLabel: String {
        let photos = lang("사진 \(book.photos.count)장", "写真\(book.photos.count)枚", lang.count(book.photos.count, "photo"))
        let summary = "\(book.cardAccessibilityTitle), \(stamp), \(photos)"
        guard let members = book.sharing?.base.members.count else { return summary }
        return summary + ", " + lang("참여자 \(members)명", "参加者\(members)人", lang.count(members, "member"))
    }

    private var count: some View {
        HStack(spacing: 4) {
            Image(systemName: active ? "book.fill" : "photo")
            Text("\(book.photos.count)")
        }
        .font(.caption.weight(.bold)).foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.black.opacity(0.55), in: Capsule()).padding(6)
    }
}
