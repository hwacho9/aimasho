import SwiftUI

struct LibraryView: View {
    let lang: Language
    let books: [DiaryBook]
    let activeID: UUID?
    let open: (UUID) -> Void
    let create: (String, Date, [Int]) -> Void
    let delete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var friend = 0
    @State private var creating = false
    @State private var removal: DiaryBook?

    private var visibleBooks: [DiaryBook] {
        books.filter { friend == 0 || $0.people.contains(friend) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !books.isEmpty { filters }
                if visibleBooks.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visibleBooks) { book in
                                row(book)
                                Divider()
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                LibraryAction(label: lang("새 사진 일기", "新しい写真日記"), icon: "plus") {
                    creating = true
                }
                .accessibilityIdentifier("library.new")
            }
            .background(Theme.paper)
            .navigationTitle(lang("우리의 사진첩", "みんなのアルバム"))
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
            }
            .navigationDestination(isPresented: $creating) {
                NewDiaryView(lang: lang, friend: friend, create: create)
            }
            .alert(lang("일기를 삭제할까요?", "日記を削除しますか？"), isPresented: Binding(
                get: { removal != nil },
                set: { if !$0 { removal = nil } }
            ), presenting: removal) { book in
                Button(lang("삭제", "削除"), role: .destructive) { delete(book.id) }
                Button(lang("취소", "キャンセル"), role: .cancel) {}
            } message: { book in
                Text(lang(
                    "‘\(book.title)’의 사진과 메모가 이 앱에서 사라져요. 원본 사진은 기기에 남아요.",
                    "「\(book.japanese ?? book.title)」の写真とメモをアプリから削除します。端末の元の写真は残ります。"
                ))
            }
        }
        .tint(Theme.teal)
        .environment(\.locale, lang.locale)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { id in
                    Button { friend = id } label: {
                        HStack(spacing: 5) {
                            if id > 0 {
                                AvatarView(person: id, size: 24).accessibilityHidden(true)
                            }
                            Text(id == 0 ? lang("전체", "すべて") : lang.name(id))
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .foregroundStyle(friend == id ? Color.white : Theme.ink)
                        .background(friend == id ? Theme.teal : Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Theme.ink.opacity(0.1)))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(friend == id ? .isSelected : [])
                    .accessibilityIdentifier("library.filter.\(id)")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                books.isEmpty
                    ? lang("첫 일기를 남겨보세요", "最初の日記をつけよう")
                    : lang("함께 쓴 일기가 없어요", "一緒に書いた日記はまだありません"),
                systemImage: "photo.on.rectangle.angled"
            )
        } description: {
            Text(lang("제목과 함께한 친구를 골라 시작해요.", "タイトルと友だちを選んで始めましょう。"))
        } actions: {
            if friend != 0 {
                Button(lang("전체 보기", "すべて見る")) { friend = 0 }
            }
        }
    }

    private func row(_ book: DiaryBook) -> some View {
        HStack(spacing: 0) {
            Button { open(book.id) } label: {
                HStack(spacing: 15) {
                    LibraryCover(source: (book.picks.first ?? book.photos.first)?.source)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lang(book.title, book.japanese ?? book.title))
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text("\(stamp(book.date)) · \(book.photos.count)\(lang("장", "枚"))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.muted)
                        HStack(spacing: 8) {
                            HStack(spacing: -4) {
                                ForEach(book.people, id: \.self) { person in
                                    AvatarView(person: person, size: 21)
                                        .overlay(Circle().stroke(Theme.paper, lineWidth: 1))
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(book.people.map { lang.name($0) }.joined(separator: ", "))
                            if book.isSample {
                                Text(lang("예시", "サンプル"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.teal)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Theme.teal.opacity(0.09), in: Capsule())
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if book.id == activeID {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.teal)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(book.id == activeID ? .isSelected : [])
            .accessibilityIdentifier("library.book.\(book.id)")

            Menu {
                Button(role: .destructive) { removal = book } label: {
                    Label(lang("일기 삭제", "日記を削除"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(lang("\(book.title) 더보기", "「\(book.japanese ?? book.title)」のメニュー"))
        }
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(lang.locale))
    }
}

private struct LibraryCover: View {
    let source: String?

    var body: some View {
        Color.clear
            .frame(width: 74, height: 61)
            .overlay {
                if let source, let image = PhotoFiles.image(source) {
                    image.resizable().scaledToFill()
                } else {
                    Theme.teal.opacity(0.08)
                    Image(systemName: "camera").foregroundStyle(Theme.teal)
                }
            }
            .clipped()
            .padding(4)
            .padding(.bottom, 4)
            .background(.white)
            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            .rotationEffect(.degrees(-3))
            .accessibilityHidden(true)
    }
}

private struct NewDiaryView: View {
    let lang: Language
    let create: (String, Date, [Int]) -> Void
    @State private var title = ""
    @State private var date = Date()
    @State private var people: Set<Int>

    init(lang: Language, friend: Int, create: @escaping (String, Date, [Int]) -> Void) {
        self.lang = lang
        self.create = create
        _people = State(initialValue: friend == 0 ? [0, 1, 2] : [0, friend])
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(lang("일기 제목", "日記のタイトル")).font(.headline)
                    TextField(lang("예) 방과 후 동네 산책", "例）放課後のさんぽ"), text: $title)
                        .textFieldStyle(.plain)
                        .padding(14)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.ink.opacity(0.12)))
                        .onChange(of: title) { _, value in
                            if value.count > 40 { title = String(value.prefix(40)) }
                        }
                        .accessibilityLabel(lang("일기 제목", "日記のタイトル"))
                        .accessibilityIdentifier("library.title")
                }
                DatePicker(lang("함께한 날", "会った日"), selection: $date, displayedComponents: .date)
                    .font(.headline)
                    .datePickerStyle(.compact)
                VStack(alignment: .leading, spacing: 12) {
                    Text(lang("누구랑 만났나요?", "誰と会った？")).font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                        ForEach(0..<4, id: \.self) { person in
                            memberButton(person)
                        }
                    }
                    Text(lang("나를 포함해 2~4명이 함께 써요.", "自分を含めて2〜4人で書けます。"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            LibraryAction(label: lang("일기 만들기", "日記を作る"), icon: "book.closed") {
                create(cleanTitle, date, people.sorted())
            }
            .disabled(cleanTitle.isEmpty || people.count < 2)
            .accessibilityIdentifier("library.create")
        }
        .background(Theme.paper)
        .navigationTitle(lang("새 사진 일기", "新しい写真日記"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func memberButton(_ id: Int) -> some View {
        let selected = people.contains(id)
        return Button {
            if selected { people.remove(id) } else { people.insert(id) }
        } label: {
            HStack(spacing: 8) {
                AvatarView(person: id, size: 30).accessibilityHidden(true)
                Text(lang.name(id)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.teal)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 12)
            .background(selected ? Theme.teal.opacity(0.09) : Color.white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(selected ? Theme.teal : Theme.ink.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .disabled(id == 0)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.member.\(id)")
    }
}

private struct LibraryAction: View {
    let label: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(ActionPill())
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.paper)
    }
}
