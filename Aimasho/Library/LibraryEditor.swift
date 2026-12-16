import SwiftUI

struct LibraryEditor: View {
    let lang: Language
    let book: DiaryBook?
    let create: (String, Date, [Int]) -> Void
    let edit: (UUID, String, Date) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: Date
    @State private var people: Set<Int> = [0]

    init(lang: Language, book: DiaryBook?, day: Date?,
         create: @escaping (String, Date, [Int]) -> Void,
         edit: @escaping (UUID, String, Date) -> Bool) {
        self.lang = lang
        self.book = book
        self.create = create
        self.edit = edit
        _title = State(initialValue: book?.title ?? "")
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(lang("일기 제목", "日記のタイトル")).font(.headline)
                        Spacer()
                        StickerImage(kind: "cherry").frame(width: 48, height: 44)
                            .rotationEffect(.degrees(9)).accessibilityHidden(true)
                    }
                    TextField(lang("예) 비 오는 날의 카페", "例）雨の日のカフェ"), text: $title)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .textFieldStyle(.plain)
                        .frame(minHeight: 44)
                        .accessibilityLabel(lang("일기 제목", "日記のタイトル"))
                        .accessibilityIdentifier("library.title")
                        .submitLabel(.done)
                    Divider()
                    DatePicker(lang("기록할 날짜", "日付"), selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("library.date")
                }
                .padding(20)
                .background {
                    RoundedRectangle(cornerRadius: 8).fill(.white)
                        .shadow(color: Theme.ink.opacity(0.08), radius: 5, y: 3)
                }
                .overlay(alignment: .top) {
                    Tape(left: false).frame(width: 68, height: 16).offset(y: -7)
                }
                if book == nil { companions }
            }
            .frame(maxWidth: 510)
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: save) {
                Label(book == nil ? lang("일기 만들기", "日記を作成") : lang("저장", "保存"),
                      systemImage: book == nil ? "book.closed" : "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill()).disabled(cleanTitle.isEmpty)
            .accessibilityIdentifier(book == nil ? "library.create" : "library.save")
            .frame(maxWidth: 510).padding(.horizontal, 22).padding(.vertical, 12)
            .background(Theme.paper)
        }
        .background { ZStack { Theme.paper; PaperTexture().opacity(0.48) }.ignoresSafeArea() }
        .foregroundStyle(Theme.ink)
        .navigationTitle(book == nil ? lang("새 일기", "新しい日記") : lang("일기 수정", "日記を編集"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var companions: some View {
        DisclosureGroup {
            Text(lang("사진마다 함께한 사람을 표시할 수 있어요.",
                      "写真ごとに一緒にいた人を記録できます。"))
                .font(.subheadline).foregroundStyle(Theme.muted).padding(.vertical, 8)
            ForEach(1...3, id: \.self) { id in
                let selected = people.contains(id)
                Button {
                    if selected { people.remove(id) } else { people.insert(id) }
                } label: {
                    HStack {
                        AvatarView(person: id)
                        Text(lang.name(id))
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Theme.teal : Theme.muted)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lang.name(id))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        } label: {
            Label(lang("함께한 사람 (선택)", "一緒にいた人（任意）"), systemImage: "person.2")
                .font(.subheadline.bold()).frame(minHeight: 44)
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Theme.linen.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
    }

    private func save() {
        guard !cleanTitle.isEmpty else { return }
        if let book {
            if edit(book.id, cleanTitle, date) { dismiss() }
        } else {
            create(cleanTitle, date, people.sorted())
        }
    }
}
