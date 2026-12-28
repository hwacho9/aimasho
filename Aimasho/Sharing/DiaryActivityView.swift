import SwiftUI

extension DiaryActivityItem {
    var date: Date { Date(timeIntervalSince1970: TimeInterval(createdAt)) }

    func age(_ lang: Language) -> String {
        if date.timeIntervalSinceNow > -60 { return lang("방금", "たった今", "Just now") }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(lang.locale))
    }

    var isReaction: Bool {
        switch kind {
        case .note, .sticker, .both: return true
        default: return false
        }
    }

    var symbol: String {
        switch kind {
        case .inviteReceived: return "envelope.fill"
        case .inviteSent: return "paperplane.fill"
        case .accepted, .joined: return "person.fill.checkmark"
        case .declined: return "envelope.open.fill"
        case .photo: return "photo.fill"
        case .note: return "bubble.left.fill"
        case .sticker: return "face.smiling"
        case .both: return "heart.fill"
        }
    }

    func message(_ lang: Language) -> String {
        switch kind {
        case .inviteReceived:
            return lang("\(person)님이 초대했어요", "\(person)さんに招待されました", "\(person) invited you")
        case .inviteSent:
            return lang("\(person)님에게 초대를 보냈어요", "\(person)さんを招待しました", "You invited \(person)")
        case .accepted:
            return lang("\(person)님이 초대를 수락했어요", "\(person)さんが招待を承諾しました", "\(person) accepted your invitation")
        case .declined:
            return lang("\(person)님이 초대를 거절했어요", "\(person)さんが招待を辞退しました", "\(person) declined your invitation")
        case .joined:
            return lang("\(person)님이 링크로 참여했어요", "\(person)さんがリンクから参加しました", "\(person) joined via your link")
        case .photo:
            let count = photoCount ?? 1
            return lang("\(person)님이 ‘\(title)’에 사진 \(count)장을 추가했어요",
                        "\(person)さんが「\(title)」に写真を\(count)枚追加しました",
                        "\(person) added \(lang.count(count, "photo")) to “\(title)”")
        case .note:
            return lang("\(person)님이 한마디를 남겼어요", "\(person)さんがひと言を残しました", "\(person) left a comment")
        case .sticker:
            return lang("\(person)님이 스티커를 붙였어요", "\(person)さんがシールを貼りました", "\(person) added a sticker")
        case .both:
            return lang("\(person)님이 한마디와 스티커를 남겼어요", "\(person)さんがひと言とシールを残しました", "\(person) left a comment and a sticker")
        }
    }
}

struct DiaryActivityView: View {
    let lang: Language
    @ObservedObject var store: DiaryStore
    @ObservedObject var feed: DiaryActivityFeed
    let close: () -> Void
    let open: (UUID, Int?, Int?) -> Void

    private enum Filter: String, CaseIterable { case all, invites, photos, reactions }
    private enum SectionDay: CaseIterable { case today, yesterday, earlier }
    @State private var filter: Filter = .all
    @State private var opening: DiaryActivityItem?
    @State private var errorText: String?
    @Environment(\.scenePhase) private var phase

    private var owner: String? {
        guard store.activityUID == feed.uid else { return nil }
        return feed.uid
    }

    private var items: [DiaryActivityItem] {
        guard owner != nil else { return [] }
        return feed.items.filter {
            switch filter {
            case .all: return true
            case .invites: return !$0.isReaction && $0.kind != .photo
            case .photos: return $0.kind == .photo
            case .reactions: return $0.isReaction
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            filters
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if feed.failed && owner != nil { retry }
                    if items.isEmpty {
                        if feed.loading { ProgressView().frame(maxWidth: .infinity).padding(.top, 70) }
                        else if !feed.failed || owner == nil { empty }
                    } else {
                        if let uid = owner, items.contains(where: { $0.kind == .inviteReceived }) {
                            DiaryInvitationCards(lang: lang, store: store, uid: uid, feed: feed,
                                                 open: { open($0, nil, nil) }, identifier: "activity.inbox")
                                .id(uid)
                                .padding(.horizontal, 18).padding(.top, 16)
                        }
                        history
                    }
                }
                .padding(.bottom, 24)
            }
            .refreshable { await refresh() }
            .disabled(opening != nil)
        }
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .privacySensitive()
        .diaryScreen(.activity)
        .task(id: phase == .active ? store.activityUID : nil) {
            guard phase == .active, store.activityUID != nil else { return }
            await feed.refresh(store: store)
        }
        .task(id: opening?.id) {
            if let opening { await show(opening) }
        }
        .alert(lang("일기를 열지 못했어요", "日記を開けませんでした", "Couldn’t open diary"),
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                DiaryAnalytics.shared.action(.activityClose)
                close()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(lang("닫기", "閉じる", "Close"))
            .accessibilityIdentifier("activity.close")
            Text(lang("알림", "お知らせ", "Notifications"))
                .font(.system(.title2, design: .rounded).weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 2)
            if owner != nil && feed.unreadCount > 0 {
                Button(lang("모두 읽음", "すべて既読にする", "Mark all read")) {
                    DiaryAnalytics.shared.action(.activityMarkAllRead)
                    feed.markAllRead()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.teal)
                .frame(minHeight: 44)
                .accessibilityIdentifier("activity.markAllRead")
            }
        }
        .padding(.leading, 6).padding(.trailing, 20).padding(.top, 18)
    }

    private var filters: some View {
        HStack(spacing: 6) {
            ForEach(Filter.allCases, id: \.self) { choice in
                let selected = filter == choice
                Button {
                    switch choice {
                    case .all: DiaryAnalytics.shared.action(.activityAll)
                    case .invites: DiaryAnalytics.shared.action(.activityInvites)
                    case .photos: DiaryAnalytics.shared.action(.activityPhotos)
                    case .reactions: DiaryAnalytics.shared.action(.activityReactions)
                    }
                    filter = choice
                } label: {
                    Text(filterName(choice))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(selected ? .white : Theme.teal)
                        .background(selected ? Theme.teal : Theme.linen, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("activity." + choice.rawValue)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
    }

    private func filterName(_ choice: Filter) -> String {
        switch choice {
        case .all: return lang("전체", "すべて", "All")
        case .invites: return lang("초대", "招待", "Invites")
        case .photos: return lang("사진", "写真", "Photos")
        case .reactions: return lang("반응", "リアクション", "Reactions")
        }
    }

    private var history: some View {
        let groups = Dictionary(grouping: items.filter { $0.kind != .inviteReceived }) { item -> SectionDay in
            if Calendar.current.isDateInToday(item.date) { return .today }
            if Calendar.current.isDateInYesterday(item.date) { return .yesterday }
            return .earlier
        }
        return ForEach(SectionDay.allCases, id: \.self) { day in
            if let events = groups[day] {
                Text(dayTitle(day)).font(.headline).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 6)
                ForEach(events) { item in
                    row(item)
                }
            }
        }
    }

    private func dayTitle(_ day: SectionDay) -> String {
        switch day {
        case .today: return lang("오늘", "今日", "Today")
        case .yesterday: return lang("어제", "昨日", "Yesterday")
        case .earlier: return lang("이전", "それ以前", "Earlier")
        }
    }

    private func row(_ item: DiaryActivityItem) -> some View {
        let book = store.visibleArchive.books.first { $0.id == item.diaryID && $0.sharing?.userID == owner }
        let person = item.personUID.flatMap { book?.sharing?.people[$0] }
        let preview = item.kind == .photo ? book?.photos.first(where: { $0.id == item.photoID })?.source : book?.libraryCover
        let unread = feed.isUnread(item)
        return Button {
            DiaryAnalytics.shared.action(.activityOpen)
            opening = item
        } label: {
            HStack(spacing: 14) {
                avatar(item, person: person)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.message(lang))
                        .font(.subheadline.weight(unread ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        if item.kind != .photo {
                            Text(item.title).lineLimit(1)
                            Text("·")
                        }
                        Text(item.age(lang)).fixedSize()
                    }
                    .font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if unread { Circle().fill(Theme.coral).frame(width: 7, height: 7) }
                if opening?.id == item.id {
                    ProgressView().frame(width: 44, height: 44)
                } else if let cover = preview {
                    LibraryThumbnail(source: cover, compact: true)
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.muted.opacity(0.65))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(unread ? Theme.linen.opacity(0.45) : .clear)
            .contentShape(Rectangle())
        }
        .accessibilityValue(unread ? lang("읽지 않음", "未読", "Unread") : "")
        .accessibilityIdentifier("activity.row." + item.kind.rawValue)
    }

    private func avatar(_ item: DiaryActivityItem, person: Int?) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if let person {
                AvatarView(person: person, size: 44, name: item.person)
            } else {
                Text(String(item.person.prefix(1)).uppercased())
                    .font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(Theme.teal)
                    .frame(width: 44, height: 44).background(Theme.linen, in: Circle())
            }
            Image(systemName: item.symbol).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white).frame(width: 20, height: 20)
                .background(item.isReaction ? Theme.coral : Theme.teal, in: Circle())
                .overlay(Circle().stroke(Theme.paper, lineWidth: 2)).offset(x: 3, y: 2)
        }
        .accessibilityHidden(true)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: filter == .invites ? "envelope" : filter == .reactions ? "heart" : filter == .photos ? "photo" : "bell")
                .font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.teal)
                .frame(width: 76, height: 76).background(Theme.linen, in: Circle())
            Text(lang("아직 알림이 없어요", "まだお知らせはありません", "No notifications yet")).font(.headline)
            Text(emptyHint).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .accessibilityIdentifier("activity.empty")
        }
        .padding(.horizontal, 32).padding(.top, 74).frame(maxWidth: .infinity)
    }

    private var emptyHint: String {
        switch filter {
        case .all:
            return lang("친구와 주고받은 초대와 새 사진, 한마디, 스티커가 여기에 모여요.",
                        "招待や友だちが追加した写真、ひと言、シールがここに届きます。",
                        "Invitations, photos, comments and stickers from your diaries will appear here.")
        case .photos:
            return lang("친구가 어느 일기에 사진을 추가했는지 확인할 수 있어요.",
                        "友だちがどの日記に写真を追加したか確認できます。",
                        "See who added photos to each diary.")
        case .invites:
            return lang("주고받은 초대와 친구의 참여 소식을 확인할 수 있어요.",
                        "送った招待や届いた招待、友だちの参加を確認できます。",
                        "See sent and received invites and find out who joined.")
        case .reactions:
            return lang("친구가 남긴 한마디와 스티커가 여기에 표시돼요.",
                        "友だちが残したひと言やシールがここに表示されます。",
                        "Comments and stickers from friends will appear here.")
        }
    }

    private var retry: some View {
        HStack {
            Text(lang("새 알림을 불러오지 못했어요.", "新しいお知らせを取得できませんでした。", "Couldn’t refresh notifications."))
            Spacer()
            Button(lang("다시 시도", "再試行", "Retry")) { Task { await refresh() } }
                .foregroundStyle(Theme.teal).fontWeight(.bold).frame(minHeight: 44)
                .accessibilityIdentifier("activity.retry")
        }
        .font(.subheadline).padding(.horizontal, 20)
    }

    private func refresh() async {
        DiaryAnalytics.shared.action(.activityRefresh)
        await feed.refresh(store: store)
    }

    private func show(_ item: DiaryActivityItem) async {
        defer { opening = nil }
        guard let uid = owner, item.kind != .inviteReceived else { return }
        do {
            // Read with the caller's credentials. No ticket is redeemed from the feed.
            try await store.openShared(id: item.diaryID, activityUID: uid)
            guard !Task.isCancelled, uid == owner, let book = store.book(item.diaryID),
                  book.sharing?.userID == uid else { return }
            var target = item
            if item.kind == .photo {
                // A photo can be retimed, reordered or removed while this sheet is open.
                if let photo = item.photoID, book.spread(for: photo) == nil {
                    await feed.refresh(store: store)
                    guard !Task.isCancelled, uid == owner else { return }
                    if let updated = feed.items.first(where: { $0.id == item.id }) { target = updated }
                }
                guard let photo = target.photoID, let position = store.book(item.diaryID)?.spread(for: photo) else {
                    errorText = lang("삭제된 사진이에요.", "この写真は削除されました。", "This photo was deleted.")
                    return
                }
                feed.markRead(target)
                open(item.diaryID, position.hour, position.pair)
                return
            }
            feed.markRead(item)
            open(item.diaryID, item.hourKey, item.page)
        } catch {
            guard !Task.isCancelled, uid == owner else { return }
            DiaryAnalytics.shared.action(.activityOpenFailed)
            errorText = error.diaryMessage(lang)
            await feed.refresh(store: store)
        }
    }
}
