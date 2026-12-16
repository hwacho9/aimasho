import SwiftUI

struct LibraryEditor: View {
    let lang: Language
    let book: DiaryBook?
    let create: (String, Date, [Int]) -> Void
    let edit: (UUID, String, Date, [Int]) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: Date
    @State private var people: Set<Int>
    @State private var adding = false
    @State private var nickname = ""
    @State private var invalidName = false
    @FocusState private var writingTitle: Bool

    init(lang: Language, book: DiaryBook?, day: Date?, group: CompanionGroup? = nil,
         create: @escaping (String, Date, [Int]) -> Void,
         edit: @escaping (UUID, String, Date, [Int]) -> Bool) {
        self.lang = lang
        self.book = book
        self.create = create
        self.edit = edit
        _people = State(initialValue: Set(book?.people ?? group?.people ?? []).union([0]))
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
                        .focused($writingTitle)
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
                companions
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
        .alert(lang("친구 이름", "友だちの名前"), isPresented: $adding) {
            TextField(lang("별명", "ニックネーム"), text: $nickname)
            Button(lang("취소", "キャンセル"), role: .cancel) {}
            Button(lang("추가", "追加")) {
                if let id = CompanionDirectory.add(nickname, lang: lang) {
                    people.insert(id)
                    invalidName = false
                } else {
                    invalidName = true
                }
            }
        } message: {
            Text(lang("12자 이내로 입력해 주세요. 같은 이름이 있으면 기존 친구를 선택해요.",
                      "12文字以内で入力してください。同じ名前があればその人を選びます。"))
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var companions: some View {
        let locked = book?.creditedPeople.subtracting([0]) ?? []
        let ids = Set(CompanionDirectory.ids).union(people).subtracting([0]).sorted()
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(lang("함께한 친구", "一緒にいた友だち")).font(.headline)
                Spacer()
                Button {
                    writingTitle = false
                    if !invalidName { nickname = "" }
                    adding = true
                } label: {
                    Label(lang("친구 추가", "友だちを追加"), systemImage: "plus")
                        .font(.subheadline.bold()).foregroundStyle(Theme.teal).frame(minHeight: 44)
                }
                .buttonStyle(.plain).accessibilityIdentifier("editor.addFriend")
            }
            if invalidName {
                Text(lang("내 이름과 다른 별명을 1~12자로 입력해 주세요.",
                          "自分以外の名前を1〜12文字で入力してください。"))
                    .font(.footnote).foregroundStyle(Theme.coral)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 89), spacing: 8)], spacing: 10) {
                ForEach(ids, id: \.self) { id in
                    let selected = people.contains(id)
                    Button {
                        writingTitle = false
                        if selected { people.remove(id) } else { people.insert(id) }
                    } label: {
                        VStack(spacing: 4) {
                            AvatarView(person: id, size: 34)
                                .overlay(alignment: .bottomTrailing) {
                                    if selected {
                                        Image(systemName: locked.contains(id) ? "lock.circle.fill" : "checkmark.circle.fill")
                                            .foregroundStyle(.white, Theme.teal).offset(x: 6, y: 3)
                                    }
                                }
                            Text(lang.name(id)).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .padding(8).frame(maxWidth: .infinity)
                        .background(selected ? Theme.linen : .white, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.teal : Theme.ink.opacity(0.1)))
                    }
                    .buttonStyle(.plain).disabled(locked.contains(id))
                    .accessibilityLabel(lang.name(id))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("editor.person.\(id)")
                }
            }
            Text(locked.isEmpty
                 ? lang("선택하면 홈에서 친구별로 일기를 모아 볼 수 있어요.", "選ぶとホームで友だち別に日記を見られます。")
                 : lang("사진이나 한마디를 남긴 친구는 해제할 수 없어요.", "写真やひと言を残した友だちは外せません。"))
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private func save() {
        guard !cleanTitle.isEmpty else { return }
        if let book {
            if edit(book.id, cleanTitle, date, people.sorted()) { dismiss() }
        } else {
            create(cleanTitle, date, people.sorted())
        }
    }
}
