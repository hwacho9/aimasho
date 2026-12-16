import SwiftUI

extension CompanionGroup {
    func title(_ lang: Language) -> String {
        people.map(lang.name).joined(separator: " · ")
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
    let books: [DiaryBook]
    let activeID: UUID?
    @Binding var group: CompanionGroup?
    let open: (UUID) -> Void
    let create: (String, Date, [Int]) -> Void
    let delete: (UUID) -> Void
    let capture: () -> Void
    let edit: (UUID, String, Date, [Int]) -> Bool
    let shareWithGroup: (CompanionGroup) -> Void

    var pins = CompanionPins()
    @Environment(\.dismiss) private var dismiss
    @State private var calendarVisible = false
    @State private var month = Date()
    @State private var day: Date?
    @State private var query = ""
    @State private var showingEditor = false
    @State private var editing: DiaryBook?
    @State private var removal: DiaryBook?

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
                            shelf(index.samples, title: lang("예시 일기", "サンプル日記"))
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(maxWidth: 680).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) { actions }
            }
            .background { ZStack { Theme.paper; PaperTexture().opacity(0.48) }.ignoresSafeArea() }
            .foregroundStyle(Theme.ink)
            .navigationTitle(lang("사진첩", "アルバム"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label(lang("닫기", "閉じる"), systemImage: "xmark")
                    }
                    .accessibilityIdentifier("library.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if !calendarVisible {
                            month = index.books.first { $0.id == activeID }?.calendarDate()
                                ?? index.books.first?.calendarDate() ?? .now
                        }
                        day = nil
                        calendarVisible.toggle()
                    } label: {
                        Label(calendarVisible ? lang("전체 일기", "すべての日記") : lang("달력", "カレンダー"),
                              systemImage: calendarVisible ? "square.grid.2x2" : "calendar")
                    }
                    .accessibilityIdentifier("library.calendar")
                }
            }
            .navigationDestination(isPresented: $showingEditor) {
                LibraryEditor(lang: lang, book: editing, day: day, group: group, create: create) { id, title, newDate, people in
                    guard edit(id, title, newDate, people) else { return false }
                    if calendarVisible {
                        month = newDate
                        day = newDate
                    }
                    query = ""
                    return true
                }
            }
            .alert(lang("일기를 삭제할까요?", "日記を削除しますか？"), isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal) { book in
                Button(lang("삭제", "削除"), role: .destructive) { delete(book.id) }
                Button(lang("취소", "キャンセル"), role: .cancel) {}
            } message: { book in
                Text(lang(
                    "‘\(book.title)’의 사진과 메모를 복구할 수 없어요. 앱에서만 찍은 사진은 먼저 저장해 주세요.",
                    "「\(book.title)」の写真とメモは復元できません。アプリで撮った写真は先に保存してください。"
                ))
            }
        }
        .tint(Theme.teal)
        .environment(\.locale, lang.locale)
    }

    private func groupBar(_ group: CompanionGroup) -> some View {
        let pinned = pins.ids.contains(group.id)
        return HStack(spacing: 12) {
            CompanionFaces(group: group)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.title(lang)).font(.headline).lineLimit(2)
                Text(group.people.count == 1
                     ? lang("같이 보낸 모든 날", "一緒に過ごした日")
                     : lang("이 멤버로 만난 날", "このメンバーで過ごした日"))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button { pins.toggle(group) } label: {
                VStack(spacing: 3) {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.body.bold())
                    Text(pinned ? lang("고정 해제", "解除") : lang("홈 고정", "固定")).font(.caption2.bold())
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
        group = value
        day = nil
        query = ""
        if calendarVisible {
            month = LibraryIndex(books: books, group: value).books.first?.calendarDate() ?? .now
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField(lang("제목, 장면, 한마디 검색", "タイトル・シーン・ひと言を検索"), text: $query)
                    .textFieldStyle(.plain).accessibilityIdentifier("library.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                            .frame(width: 36, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang("검색어 지우기", "検索をクリア"))
                }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(minHeight: 44)
            .background(Theme.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            Menu {
                Button(lang("전체 사진첩", "すべての日記")) { choose(nil) }
                    .accessibilityIdentifier("library.filter.0")
                Section(lang("친구", "友だち")) {
                    ForEach(CompanionDirectory.ids, id: \.self) { id in
                        filterButton(CompanionGroup([id]))
                    }
                }
                let groups = CompanionShelf.shelves(books: books, pinned: pins.ids,
                                                    knownPeople: Set(CompanionDirectory.ids))
                    .filter { $0.group.people.count > 1 }
                if !groups.isEmpty {
                    Section(lang("모임", "グループ")) {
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
            .accessibilityLabel(lang("함께한 사람", "一緒にいた人"))
            .accessibilityValue(group?.title(lang) ?? lang("전체", "すべて"))
            .accessibilityIdentifier("library.people")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.paper)
    }

    private func filterButton(_ value: CompanionGroup) -> some View {
        Button { choose(value) } label: {
            if group == value { Label(value.title(lang), systemImage: "checkmark") }
            else { Text(value.title(lang)) }
        }
        .accessibilityIdentifier("library.filter.\(value.id)")
    }

    private var shelfTitle: String {
        if let day { return day.formatted(.dateTime.month().day().weekday().locale(lang.locale)) }
        if calendarVisible { return month.formatted(.dateTime.year().month(.wide).locale(lang.locale)) }
        return filtering ? lang("검색 결과", "検索結果") : lang("내 일기", "わたしの日記")
    }

    private func shelf(_ items: [DiaryBook], title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Text("\(items.count)").font(.subheadline.monospacedDigit().bold()).foregroundStyle(Theme.muted)
                Spacer()
                if day != nil {
                    Button(lang("한 달 전체", "月全体")) { day = nil }
                        .buttonStyle(.plain).foregroundStyle(Theme.teal).font(.subheadline.bold())
                }
            }
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 18) {
                ForEach(items) { book in
                    LibraryBookCard(lang: lang, book: book, active: activeID == book.id) {
                        open(book.id)
                    } edit: {
                        editing = book
                        showingEditor = true
                    } delete: {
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
                Text(lang("일기를 찾지 못했어요", "日記が見つかりません")).font(.headline)
                Button(lang("검색어 지우기", "検索をクリア")) { query = "" }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
            } else if let day {
                let label = day.formatted(.dateTime.month().day().locale(lang.locale))
                Text(lang("\(label)에 남긴 일기가 없어요", "\(label)の日記はまだありません"))
                    .font(.headline)
                Button(lang("이 날짜로 새 일기", "この日の日記を書く"), action: startBook)
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
            } else {
                Text(calendarVisible ? lang("이달은 아직 빈 페이지예요", "この月の日記はまだありません")
                     : lang("첫 페이지를 채워 볼까요?", "最初のページを飾ろう"))
                    .font(.headline)
                Text(lang("새 일기에서 날짜를 고르면 지난날도 기록할 수 있어요.",
                          "新しい日記で日付を選ぶと、過去の一日も残せます。"))
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 14)
    }

    private func startBook() {
        editing = nil
        showingEditor = true
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(action: startBook) {
                Label(group == nil ? lang("새 일기", "新しい日記") : lang("이 멤버로 새 일기", "このメンバーで新しい日記"),
                      systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill(tint: Theme.teal))
            .accessibilityIdentifier("library.new")
            if let group {
                Button { shareWithGroup(group) } label: {
                    Label(lang("공동 일기", "みんなの日記"), systemImage: "person.2.badge.plus")
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .buttonStyle(ActionPill())
                .accessibilityIdentifier("library.sharing")
            }
            #if os(iOS)
            if group == nil {
                Button(action: capture) {
                    Label(lang("오늘 찍기", "今日を撮る"), systemImage: "camera.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill())
                .accessibilityIdentifier("library.capture")
            }
            #endif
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
            .accessibilityLabel("\(book.title), \(stamp), " + lang("사진 \(book.photos.count)장", "写真\(book.photos.count)枚"))
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("library.book.\(book.id)")

            if book.sharing != nil {
                Image(systemName: "person.2.fill").font(.footnote.bold())
                    .foregroundStyle(.white).frame(width: 32, height: 32)
                    .background(Theme.teal, in: Circle()).padding(8)
                    .accessibilityLabel(lang("함께 쓰는 일기", "みんなの日記")).allowsHitTesting(false)
            } else {
                Menu {
                    if !book.isSample {
                        Button(action: edit) {
                            Label(lang("제목·날짜·친구 수정", "タイトル・日付・友だちを編集"), systemImage: "pencil")
                        }.accessibilityIdentifier("library.edit")
                    }
                    Button(role: .destructive, action: delete) {
                        Label(lang("일기 삭제", "日記を削除"), systemImage: "trash")
                    }.accessibilityIdentifier("library.delete")
                } label: {
                    Image(systemName: "ellipsis").font(.footnote.bold())
                        .foregroundStyle(Theme.ink).frame(width: 30, height: 30)
                        .background(Theme.paper, in: Circle()).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(4)
                .accessibilityLabel(lang("\(book.title) 더보기", "「\(book.title)」のメニュー"))
            }
        }
        .padding(.top, 5)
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
