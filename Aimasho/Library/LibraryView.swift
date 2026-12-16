import SwiftUI

struct LibraryView: View {
    let lang: Language
    let books: [DiaryBook]
    let activeID: UUID?
    let open: (UUID) -> Void
    let create: (String, Date, [Int]) -> Void
    let delete: (UUID) -> Void
    let capture: () -> Void
    let edit: (UUID, String, Date) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var calendarVisible = false
    @State private var month = Date()
    @State private var day: Date?
    @State private var friend = 0
    @State private var query = ""
    @State private var showingEditor = false
    @State private var editing: DiaryBook?
    @State private var removal: DiaryBook?

    private var filtering: Bool {
        friend != 0 || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let index = LibraryIndex(books: books, month: calendarVisible ? month : nil,
                                 day: day, query: query, friend: friend)
        NavigationStack {
            VStack(spacing: 0) {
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
                            month = books.first { $0.id == activeID && !$0.isSample }?.calendarDate() ?? .now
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
                LibraryEditor(lang: lang, book: editing, day: day, create: create) { id, title, newDate in
                    guard edit(id, title, newDate) else { return false }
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
                ForEach(0..<4, id: \.self) { id in
                    Button { friend = id } label: {
                        let name = id == 0 ? lang("모든 사람", "すべて") : lang.name(id)
                        if friend == id { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                    .accessibilityIdentifier("library.filter.\(id)")
                }
            } label: {
                HStack(spacing: 4) {
                    if friend == 0 { Image(systemName: "person.2") }
                    else { Text(lang.name(friend)).lineLimit(1).frame(maxWidth: 72) }
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .padding(.horizontal, 11).frame(minHeight: 44)
                .foregroundStyle(Theme.teal)
                .background(Theme.linen, in: RoundedRectangle(cornerRadius: 14))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(lang("함께한 사람", "一緒にいた人"))
            .accessibilityValue(friend == 0 ? lang("전체", "すべて") : lang.name(friend))
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.paper)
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
                Button(lang("필터 지우기", "絞り込みを解除")) { query = ""; friend = 0 }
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
                Label(lang("새 일기", "新しい日記"), systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill(tint: Theme.teal))
            .accessibilityIdentifier("library.new")
            #if os(iOS)
            Button(action: capture) {
                Label(lang("오늘 찍기", "今日を撮る"), systemImage: "camera.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill())
            .accessibilityIdentifier("library.capture")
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

            Menu {
                if !book.isSample {
                    Button(action: edit) {
                        Label(lang("제목과 날짜 수정", "タイトルと日付を編集"), systemImage: "pencil")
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
