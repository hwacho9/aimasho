import SwiftUI

struct DiaryHome: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    @ObservedObject var feed: DiaryActivityFeed
    let activity: () -> Void
    private var archive: DiaryArchive { store.visibleArchive }
    let open: (UUID) -> Void
    let newBook: (Date) -> Void
    let capture: () -> Void
    let importToday: () -> Void
    let library: (CompanionGroup?) -> Void
    let settings: () -> Void
    let sharing: () -> Void
    let albumSettings: (DiaryBook) -> Void
    let delete: (UUID) -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.diaryAvatars) private var avatars
    @AppStorage("diary.contactsRevision", store: .diaryPreferences) private var contactsRevision = 0
    var pins = CompanionPins()
    @State private var now = Date()
    @State private var month = Date()
    @State private var outings: [DiaryBook] = []
    @State private var choosing = false
    @State private var removal: DiaryBook?
    private var account: String? { store.activityUID }

    var body: some View {
        let index = DiaryHomeIndex(archive: archive, now: now)
        content(index)
        .background { ZStack { Theme.paper; PaperTexture().opacity(0.23) }.ignoresSafeArea() }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .diaryScreen(.home)
        .onAppear(perform: refreshDay)
        .task(id: phase == .active ? account : nil) { await refreshInvitations() }
        .onChange(of: phase) { _, value in if value == .active { refreshDay() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshDay() }
        .confirmationDialog(lang("어느 일기를 열까요?", "どの日記を開きますか？", "Which diary would you like to open?"),
                            isPresented: $choosing, titleVisibility: .visible) {
            ForEach(Array(outings.enumerated()), id: \.element.id) { index, book in
                Button(outingTitle(book, at: index)) {
                    DiaryAnalytics.shared.action(.homeCalendarOpen)
                    open(book.id)
                }
            }
            if let day = outings.first?.calendarDate() {
                Button(lang("이날의 새 일기", "この日の日記を追加", "New diary for this day")) {
                    DiaryAnalytics.shared.action(.homeCalendarNew)
                    newBook(day)
                }
            }
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                DiaryAnalytics.shared.action(.homeCalendarCancel)
            }
        }
        .diaryDeleteConfirmation(lang: lang, removal: $removal, delete: delete)
    }

    private func content(_ index: DiaryHomeIndex) -> some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 790
            let margin: CGFloat = wide ? 30 : (proxy.size.width < 360 ? 15 : 20)
            let width = min(wide ? 1000 : 530, max(1, proxy.size.width - margin * 2))
            let column = wide ? (width - 32) / 2 : width
            VStack(spacing: 0) {
                header(width: width).frame(width: width)
                ScrollView {
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                                      : AnyLayout(VStackLayout(spacing: 23))
                    layout {
                        mainColumn(index, width: column)
                        VStack(spacing: 24) {
                            calendar
                            if let book = index.memory {
                                memory(book)
                            }
                        }
                        .frame(width: column)
                    }
                    .frame(width: width)
                    .padding(.top, 10).padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func mainColumn(_ index: DiaryHomeIndex, width: CGFloat) -> some View {
        let friends = archive.joinedFriends
        let visibleIDs = Set(friends.keys)
        let shelves = CompanionShelf.shelves(books: archive.books, pinned: pins.ids, knownPeople: visibleIDs)
            .filter { visibleIDs.isSuperset(of: $0.group.people) }
        return VStack(spacing: 22) {
            invitationCards
            TodayCard(lang: lang, now: now, book: index.today, width: width,
                      capture: capture, importToday: importToday, open: open)
            if !shelves.isEmpty {
                shortcuts(shelves, friends: friends)
            }
            shelf(index, width: width)
        }
        .frame(width: width)
    }

    @ViewBuilder private var invitationCards: some View {
        if let uid = account, uid == feed.uid, feed.items.contains(where: { $0.kind == .inviteReceived }) {
            DiaryInvitationCards(lang: lang, store: store, uid: uid, feed: feed, open: open)
                .id(uid)
        }
    }

    private func refreshInvitations() async {
        guard phase == .active, let uid = account else { return }
        var poll = 0
        while !Task.isCancelled {
            // Checking all the related albums costs more than an inbox lookup.
            // Refresh history on arrival, then once per two minutes on the home screen.
            await feed.refresh(store: store, includeHistory: poll.isMultiple(of: 4))
            poll += 1
            guard !Task.isCancelled, account == uid, phase == .active else { return }
            await store.refreshPendingInvites(uid: uid)
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    private func outingTitle(_ book: DiaryBook, at index: Int) -> String {
        let clock = book.photos.first?.time ?? String(format: "%02d:%02d", book.startMinute / 60, book.startMinute % 60)
        return "\(index + 1). \(book.title)  ·  \(clock)"
    }

    private func refreshDay() {
        let date = Date()
        let calendar = Calendar.current
        if calendar.isDate(month, equalTo: now, toGranularity: .month) { month = date }
        now = date
    }

    private func header(width: CGFloat) -> some View {
        let count = account == feed.uid ? feed.unreadCount : 0
        return HStack(spacing: width < 355 ? 0 : 4) {
            Brand().layoutPriority(1)
            Spacer(minLength: 2)
            Button {
                DiaryAnalytics.shared.action(.homeActivity)
                activity()
            } label: {
                Image(systemName: count > 0 ? "bell.fill" : "bell")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.teal)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text(String(count)).font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.white).padding(.horizontal, 4)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(Theme.coral, in: Capsule())
                                .overlay(Capsule().stroke(Theme.paper, lineWidth: 1.5))
                                .offset(y: 2)
                        }
                    }
            }
            .accessibilityLabel(lang("알림", "お知らせ", "Notifications"))
            .accessibilityValue(lang("읽지 않은 알림 \(count)개", "未読\(count)件", "\(count) unread"))
            .accessibilityIdentifier("home.activity")
            Button {
                DiaryAnalytics.shared.action(.homeSharing)
                sharing()
            } label: {
                Image(systemName: "person.2.badge.plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.teal)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(lang("친구 초대 또는 링크로 참여", "友だちを招待・リンクで参加", "Invite friends or join by link"))
            .accessibilityIdentifier("home.sharing")
            Button {
                DiaryAnalytics.shared.action(.homeNewDiary)
                newBook(.now)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.pencil").font(.system(size: 20, weight: .semibold))
                    if width >= 355 {
                        Text(lang("새 일기", "新しい日記", "New diary"))
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                }
                .foregroundStyle(Theme.teal).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(lang("새 일기", "新しい日記", "New diary"))
            .accessibilityIdentifier("home.new")
            Button {
                DiaryAnalytics.shared.action(.homeSettings)
                settings()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    if let avatar = avatars[0] {
                        DiaryAvatarImage(avatar: avatar, size: 34)
                        Image(systemName: "gearshape.fill").font(.system(size: 11, weight: .bold))
                            .padding(2).background(Theme.paper, in: Circle()).offset(x: 3, y: 2)
                    } else {
                        Image(systemName: "gearshape").font(.system(size: 20, weight: .medium))
                    }
                }.frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(lang("설정", "設定", "Settings")).accessibilityIdentifier("home.settings")
        }
        .frame(minHeight: 57)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(.title3, design: .rounded).weight(.heavy))
            .tracking(-0.55)
            .accessibilityAddTraits(.isHeader)
            .background(alignment: .bottom) {
                Rectangle().fill(Theme.gold.opacity(0.32)).frame(height: 8)
                    .rotationEffect(.degrees(-2))
            }
    }

    private func shortcuts(_ shelves: [CompanionShelf], friends: [Int: String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            heading(lang("친구별 사진첩", "友だち別アルバム", "Albums by friend"))
            ScrollView(.horizontal) {
                LazyHStack(spacing: 9) {
                    ForEach(shelves) { shelf in
                        let pinned = pins.ids.contains(shelf.id)
                        let name = shelf.group.title(lang, friends: friends)
                        let count = lang("일기 \(shelf.books.count)권", "日記 \(shelf.books.count)冊",
                                         lang.count(shelf.books.count, "diary", "diaries"))
                        Button {
                            DiaryAnalytics.shared.action(.homeGroupOpen)
                            library(shelf.group)
                        } label: {
                            VStack(spacing: 4) {
                                CompanionFaces(group: shelf.group, friends: friends)
                                Text(name).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                                Text(count).font(.caption2.weight(.medium)).foregroundStyle(Theme.muted)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .frame(minWidth: shelf.group.people.count > 1 ? 108 : 88, maxWidth: 156)
                            .background(pinned ? Theme.linen : .white, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.teal.opacity(pinned ? 0.36 : 0.12)))
                            .overlay(alignment: .topTrailing) {
                                if pinned {
                                    Image(systemName: "pin.fill").font(.caption2.bold())
                                        .foregroundStyle(Theme.coral).rotationEffect(.degrees(20)).padding(7)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .accessibilityLabel(name)
                        .accessibilityValue(pinned ? lang("고정됨, ", "固定済み、", "Pinned, ") + count : count)
                        .accessibilityIdentifier("home.group." + shelf.id)
                        .contextMenu {
                            Button {
                                DiaryAnalytics.shared.action(pinned ? .homeGroupUnpin : .homeGroupPin)
                                pins.toggle(shelf.group)
                            } label: {
                                Label(pinned ? lang("고정 해제", "固定を解除", "Unpin") : lang("홈에 고정", "ホームに固定", "Pin to Home"),
                                      systemImage: pinned ? "pin.slash" : "pin")
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            .id("\(contactsRevision):\(shelves.first?.id ?? "")")
        }
    }

    private func shelf(_ index: DiaryHomeIndex, width: CGFloat) -> some View {
        let demo = index.recent.isEmpty && !index.examples.isEmpty
        let books = demo ? index.examples : index.recent
        let single = books.count == 1
        let multiple = books.count > 2
        let gap: CGFloat = 14
        let cardWidth = single ? width : (width - gap) / (multiple ? 2.18 : 2)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading(demo ? lang("예시 일기", "サンプル日記", "Sample diaries") : lang("최근 일기", "最近の日記", "Recent diaries"))
                Spacer()
                Button {
                    DiaryAnalytics.shared.action(.homeLibrary)
                    library(nil)
                } label: {
                    HStack(spacing: 4) {
                        Text(lang("사진첩 전체", "アルバム一覧", "All albums"))
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .font(.subheadline.bold()).foregroundStyle(Theme.teal).frame(minHeight: 44)
                }
                .accessibilityIdentifier("home.library")
            }
            if books.isEmpty {
                Button {
                    DiaryAnalytics.shared.action(.homeFirstDiary)
                    newBook(.now)
                } label: {
                    HStack(spacing: 14) {
                        StickerImage(kind: "flower").frame(width: 52, height: 52).rotationEffect(.degrees(-12))
                        Text(lang("첫 번째 일기 만들기", "最初の日記を作る", "Create your first diary")).font(.headline)
                        Spacer()
                        Image(systemName: "plus")
                    }
                    .padding(18).frame(maxWidth: .infinity)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.teal.opacity(0.3),
                                                                           style: StrokeStyle(dash: [5, 4])))
                }
                .accessibilityIdentifier("home.first")
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(Array(books.enumerated()), id: \.element.id) { i, item in
                            let book = item.localized(lang)
                            Button {
                                DiaryAnalytics.shared.action(demo ? .homeSampleOpen : .homeRecentOpen)
                                open(book.id)
                            } label: {
                                HomePrint(lang: lang, book: book, width: cardWidth, single: single, left: i.isMultiple(of: 2))
                            }
                            .accessibilityLabel(book.cardAccessibilityTitle + ", " + book.calendarDate().formatted(.dateTime.year().month().day().locale(lang.locale)))
                            .accessibilityValue(lang("사진 \(book.photos.count)장", "写真\(book.photos.count)枚",
                                                     lang.count(book.photos.count, "photo")))
                            .accessibilityIdentifier((demo ? "home.sample." : "home.recent.") + String(i))
                            .contextMenu {
                                if !demo {
                                    Button {
                                        DiaryAnalytics.shared.action(.homeAlbumSettings)
                                        albumSettings(book)
                                    } label: {
                                        Label(lang("앨범 설정", "アルバム設定", "Album settings"), systemImage: "gearshape")
                                    }
                                }
                                if !demo && book.sharing == nil {
                                    Button(role: .destructive) {
                                        DiaryAnalytics.shared.action(.homeAlbumDelete)
                                        removal = book
                                    } label: {
                                        Label(lang("일기 전체 삭제", "この日記をまるごと削除", "Delete entire diary"), systemImage: "trash")
                                    }
                                    .accessibilityIdentifier("home.delete")
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if !demo {
                                    AlbumSettingsButton(lang: lang, title: book.title) {
                                        DiaryAnalytics.shared.action(.homeAlbumSettings)
                                        albumSettings(book)
                                    }
                                    .accessibilityIdentifier("home.albumSettings.\(i)")
                                }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 11)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled(!multiple)
                .scrollDisabled(!multiple)
                .id(books.first?.id)
            }
        }
    }

    private var calendar: some View {
        let index = LibraryIndex(books: archive.books, month: month)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                heading(lang("사진 달력", "写真カレンダー", "Photo calendar"))
                Spacer()
                if !index.books.isEmpty {
                    Text(lang("일기 \(index.books.count)권", "日記 \(index.books.count)冊",
                              lang.count(index.books.count, "diary", "diaries")))
                        .font(.subheadline.bold()).foregroundStyle(Theme.muted)
                }
            }
            LibraryCalendar(lang: lang, index: index, month: $month, selected: .constant(nil)) { day, books in
                switch books.count {
                case 0:
                    DiaryAnalytics.shared.action(.homeCalendarNew)
                    newBook(day)
                case 1:
                    DiaryAnalytics.shared.action(.homeCalendarOpen)
                    open(books[0].id)
                default:
                    DiaryAnalytics.shared.action(.homeCalendarChoose)
                    outings = books
                    choosing = true
                }
            }
        }
    }

    private func memory(_ book: DiaryBook) -> some View {
        let stamp = book.calendarDate().formatted(.dateTime.year().month().day().weekday().locale(lang.locale))
        return VStack(alignment: .leading, spacing: 14) {
            heading(lang("지난 추억", "思い出をたどる", "Memories"))
            Button {
                DiaryAnalytics.shared.action(.homeMemoryOpen)
                open(book.id)
            } label: {
                HStack(spacing: 16) {
                    LibraryThumbnail(source: book.photos.last?.source)
                        .frame(width: 88, height: 86)
                        .padding(5).background(.white)
                        .shadow(color: Theme.ink.opacity(0.15), radius: 3, y: 3)
                        .rotationEffect(.degrees(-5))
                        .overlay(alignment: .top) { Tape(left: true).frame(width: 44, height: 13).offset(y: -5) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(stamp).font(.caption.bold()).foregroundStyle(Theme.teal)
                        Text(book.title).font(.headline).lineLimit(2)
                        if let line = book.scenes.keys.sorted().compactMap({ book.scenes[$0]?.notes.first?.body }).first {
                            Text(line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.subheadline.bold())
                }
                .padding(18)
                .background { ZStack { book.paperStyle.desk; PaperTexture(grid: true) } }
                .clipShape(RoundedRectangle(cornerRadius: 15))
            }
            .accessibilityIdentifier("home.memory")
        }
    }
}

struct CompanionFaces: View {
    let group: CompanionGroup
    let friends: [Int: String]

    var body: some View {
        HStack(spacing: -9) {
            ForEach(group.people.prefix(3), id: \.self) { id in
                AvatarView(person: id, size: 34, name: friends[id])
                    .overlay(Circle().stroke(.white, lineWidth: 2))
            }
            if group.people.count > 3 {
                Text("+\(group.people.count - 3)").font(.caption2.bold())
                    .frame(width: 32, height: 32).background(Theme.linen, in: Circle())
            }
        }
        .accessibilityHidden(true)
    }
}

private struct TodayCard: View {
    let lang: Language
    let now: Date
    let book: DiaryBook?
    let width: CGFloat
    let capture: () -> Void
    let importToday: () -> Void
    let open: (UUID) -> Void

    var body: some View {
        let compact = width < 335
        let inset: CGFloat = compact ? 14 : 20
        let photoWidth = min(144, width * 0.32)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(.dateTime.month(lang == .en ? .abbreviated : .defaultDigits)
                    .day().weekday(.wide).locale(lang.locale)))
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.teal).lineLimit(1).minimumScaleFactor(0.75)
                Text(book?.title ?? lang("오늘의 한 컷", "今日の一枚", "Today’s photo"))
                    .font(.system(size: compact ? 23 : 28, weight: .heavy, design: .rounded))
                    .tracking(-0.7).lineLimit(2).minimumScaleFactor(0.8)
                    .accessibilityIdentifier("home.todayTitle")
                HStack(spacing: compact ? 5 : 9) {
                    Button {
                        DiaryAnalytics.shared.action(.homeCapture)
                        capture()
                    } label: {
                        CaptureLabel(lang: lang).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .buttonStyle(ActionPill()).accessibilityIdentifier("home.capture")
                    .accessibilityHint(lang("오늘 일기에 바로 추가", "今日の日記に追加", "Add to today’s diary"))
                    #if os(iOS)
                    Button {
                        DiaryAnalytics.shared.action(.homeImport)
                        importToday()
                    } label: {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.teal).frame(width: 44, height: 44)
                            .background(.white, in: Circle())
                    }
                    .accessibilityLabel(lang("오늘 일기에 사진 추가", "今日の日記に写真を追加", "Add a photo to today’s diary"))
                    .accessibilityIdentifier("home.import")
                    #endif
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let book {
                Button {
                    DiaryAnalytics.shared.action(.homeTodayOpen)
                    open(book.id)
                } label: { collage(size: photoWidth) }
                    .accessibilityLabel(lang("오늘 일기 열기", "今日の日記を開く", "Open today’s diary") + ", " + book.title)
                    .accessibilityIdentifier("home.today")
            } else {
                Button {
                    DiaryAnalytics.shared.action(.homeFirstPhoto)
                    capture()
                } label: { collage(size: photoWidth) }
                    .accessibilityLabel(lang("오늘의 첫 사진 추가", "今日の最初の写真を追加", "Add today’s first photo"))
                    .accessibilityIdentifier("home.firstPhoto")
            }
        }
        .padding(.horizontal, inset).padding(.vertical, compact ? 17 : 21)
        .frame(width: width, alignment: .leading)
        .background {
            ZStack {
                Color(red: 0.88, green: 0.94, blue: 0.92)
                PaperTexture(grid: true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.teal.opacity(0.11)))
    }

    private func collage(size: CGFloat) -> some View {
        let source = book?.photos.last?.source
        return ZStack {
            Rectangle().fill(.white.opacity(0.85))
                .frame(width: size * 0.9, height: size)
                .rotationEffect(.degrees(-8)).offset(x: -6, y: 2)
            LibraryThumbnail(source: book == nil ? "window" : source)
                .frame(width: size * 0.88, height: size * 0.80)
                .padding(5).padding(.bottom, 12).background(.white)
                .shadow(color: Theme.ink.opacity(0.18), radius: 3, y: 4)
                .overlay(alignment: .top) {
                    Tape(left: false).frame(width: size * 0.51, height: 15).offset(y: -7)
                }
                .rotationEffect(.degrees(9))
            StickerImage(kind: source == nil ? "camera" : "sun")
                .frame(width: size * 0.53, height: size * 0.53)
                .rotationEffect(.degrees(-13)).offset(x: -size * 0.39, y: size * 0.30)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
    }
}

private struct HomePrint: View {
    let lang: Language
    let book: DiaryBook
    let width: CGFloat
    let single: Bool
    let left: Bool

    private var covers: [String] {
        guard let cover = book.libraryCover else { return [] }
        guard single else { return [cover] }
        let rest = book.photos.filter { $0.source != cover }
        if rest.count > 1 { return [cover, rest[(rest.count - 1) / 2].source, rest[rest.count - 1].source] }
        return [cover] + rest.map(\.source)
    }

    var body: some View {
        let height = min(148, max(100, width * (single ? 0.36 : 0.75)))
        let picks = covers
        let stamp = book.dateStamp(lang)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                if picks.isEmpty {
                    LibraryThumbnail(source: nil)
                } else {
                    ForEach(picks.indices, id: \.self) { i in
                        LibraryThumbnail(source: picks[i])
                    }
                }
            }
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if book.sharing != nil {
                    Label(lang("공유", "共有", "Shared"), systemImage: "person.2.fill")
                        .font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Theme.teal, in: Capsule()).padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let sticker = book.scenes.keys.sorted().lazy.compactMap({ book.scenes[$0]?.stickers.first }).first {
                    StickerImage(kind: sticker.kind).frame(width: 39, height: 39)
                        .rotationEffect(.degrees(11)).offset(x: 4, y: 4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.system(.subheadline, design: .rounded).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.83)
                if let place = book.displayPlace {
                    DiaryPlaceCaption(place: place)
                }
                HStack(spacing: 3) {
                    Text(verbatim: stamp).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    Spacer(minLength: 0)
                    Image(systemName: "photo").font(.system(size: 10))
                    Text("\(book.photos.count)").font(.caption2.bold())
                }
                .lineLimit(1).minimumScaleFactor(0.68).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 4).padding(.top, 10).padding(.bottom, 5)
        }
        .padding(7).frame(width: width)
        .background(book.paperID == nil ? .white : book.paperStyle.page, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.ink.opacity(0.07)))
        .shadow(color: Theme.ink.opacity(0.12), radius: 4, y: 3)
        .overlay(alignment: .top) {
            Tape(left: left).frame(width: 58, height: 14).offset(y: -6)
                .environment(\.diaryPaper, book.paperStyle)
        }
        .contentShape(Rectangle())
    }
}
