import SwiftUI
import UniformTypeIdentifiers

struct NoteSheet: View {
    let lang: Language
    let people: [Int]
    let notes: [DiaryNote]
    let save: (DiaryNote) -> Void
    let remove: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var author = 0
    @State private var words = ""
    @State private var editingID: UUID?
    @FocusState private var writing: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if people.count > 1 { authors }
                    TextField(lang("이때 어떤 일이 있었어?", "このとき何があった？"), text: $words, axis: .vertical)
                        .focused($writing)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain).padding()
                        .background(.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .onChange(of: words) { _, value in words = String(value.prefix(56)) }
                        .accessibilityIdentifier("note.body")
                    HStack {
                        Text(lang("사진 없이도 남길 수 있어요", "写真がなくても書けます"))
                        Spacer()
                        Text("\(words.count) / 56").monospacedDigit()
                    }.font(.footnote).foregroundStyle(Theme.muted)
                    Button {
                        save(DiaryNote(id: editingID ?? UUID(), person: author, body: words.trimmingCharacters(in: .whitespacesAndNewlines)))
                    } label: {
                        Text(editingID == nil ? lang("한마디 붙이기", "書き込む") : lang("수정 저장", "変更を保存"))
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill()).disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("note.submit")
                    ForEach(notes.reversed()) { note in
                        Divider()
                        HStack {
                            AvatarView(person: note.person, size: 25)
                            Text(lang.name(note.person)).bold()
                            Text(note.body).frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                editingID = note.id
                                author = note.person
                                words = note.body
                                writing = true
                            } label: {
                                Image(systemName: "pencil").frame(width: 35, height: 35)
                            }.buttonStyle(.plain).accessibilityLabel(lang("한마디 수정", "ひと言を編集"))
                            Button(role: .destructive) {
                                if editingID == note.id { editingID = nil; words = "" }
                                remove(note.id)
                            } label: {
                                Image(systemName: "trash").frame(width: 35, height: 35)
                            }.buttonStyle(.plain).accessibilityLabel(lang("한마디 삭제", "ひと言を削除"))
                        }.font(.subheadline)
                    }
                }.padding(20)
            }
            .background(Theme.paper)
            .navigationTitle(lang("이때의 한마디", "このときのひと言"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(lang("닫기", "閉じる")) { dismiss() } } }
        }.diarySheet()
    }

    private var authors: some View {
        HStack {
            ForEach(people, id: \.self) { id in
                Button { author = id } label: {
                    VStack(spacing: 6) {
                        AvatarView(person: id, size: 32)
                        Text(lang.name(id)).font(.caption.bold()).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).padding(9)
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
            .suggestedFileName("aimasho-photo.jpg")
    }
}

struct DetailSheet: View {
    let lang: Language
    let photo: DiaryPhoto
    let pick: () -> Void
    let retime: (Int) -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var proposedMinute: Int?

    private var clock: Binding<Date> {
        Binding(get: {
            Date(timeIntervalSinceReferenceDate: Double((proposedMinute ?? photo.minute) * 60))
        }, set: {
            proposedMinute = (Int($0.timeIntervalSinceReferenceDate / 60) % 1440 + 1440) % 1440
        })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                (PhotoFiles.image(photo.source) ?? Image(systemName: "photo"))
                    .resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    AvatarView(person: photo.person, size: 29)
                    Text(lang.name(photo.person)).bold()
                    DatePicker(lang("촬영 시각", "撮影時刻"), selection: clock, displayedComponents: .hourAndMinute)
                        .labelsHidden().environment(\.timeZone, .gmt)
                        .accessibilityIdentifier("photo.clock")
                    Spacer()
                    if photo.source.hasSuffix(".jpg"), let preview = PhotoFiles.preview(photo.source) {
                        ShareLink(item: DiaryJPEG(source: photo.source),
                                  preview: SharePreview("aimasho", image: preview)) {
                            Image(systemName: "square.and.arrow.up").frame(width: 42, height: 44)
                        }
                        .accessibilityLabel(lang("사진 한 장 내보내기", "写真を一枚書き出す"))
                        .accessibilityIdentifier("photo.share")
                    }
                    Button(role: .destructive) { removing = true } label: {
                        Image(systemName: "trash").frame(width: 40, height: 40)
                    }.accessibilityLabel(lang("사진 삭제", "写真を削除"))
                }
                Spacer()
                if let proposedMinute, proposedMinute != photo.minute {
                    Text(lang("사진만 새 시각으로 이동해요. 한마디와 스티커는 원래 페이지에 남아요.",
                              "写真だけ移動します。ひと言とシールは元のページに残ります。"))
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Button { retime(proposedMinute) } label: {
                        Label(lang("시각 변경", "時刻を変更"), systemImage: "clock").frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill(tint: Theme.teal))
                } else {
                    Button(action: pick) {
                        Label(photo.isPick ? lang("별표 떼기", "星を外す") : lang("별표 붙이기", "星をつける"),
                              systemImage: photo.isPick ? "star.slash" : "star.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill(tint: Theme.teal))
                }
            }
            .padding(20).background(Theme.paper)
            .navigationTitle(lang("사진 보기", "写真を見る"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(lang("닫기", "閉じる")) { dismiss() } } }
            .confirmationDialog(lang("일기에서 지울까요?", "日記から削除しますか？"), isPresented: $removing, titleVisibility: .visible) {
                Button(lang("삭제", "削除"), role: .destructive, action: remove)
                Button(lang("취소", "キャンセル"), role: .cancel) { }
            } message: {
                Text(lang("앱에서 찍은 사진은 다른 곳에 저장하지 않았다면 복구할 수 없어요.",
                          "アプリで撮った写真は、他に保存していない場合は復元できません。"))
            }
        }.diarySheet()
    }
}

struct SettingsSheet: View {
    @AppStorage("diary.person.1", store: .diaryPreferences) private var first = ""
    @AppStorage("diary.person.2", store: .diaryPreferences) private var second = ""
    @AppStorage("diary.person.3", store: .diaryPreferences) private var third = ""
    let lang: Language
    let toggle: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(lang("언어", "言語")) {
                    Button(lang("日本語로 전환", "한국어 に切り替える"), action: toggle)
                        .accessibilityIdentifier("settings.language")
                }
                Section {
                    nameField(1, $first, "유이", "ゆい")
                    nameField(2, $second, "린", "りん")
                    nameField(3, $third, "하나", "はな")
                } header: { Text(lang("친구 별명", "友だちの名前")) }
                footer: { Text(lang("일기에 표시할 이름을 이 기기에서만 바꿔요.", "この端末の日記に表示する名前を変更します。")) }
                Section(lang("일기 쓰는 방법", "日記の使い方")) {
                    #if os(iOS)
                    Text(lang("지금 찍기를 누르면 오늘 일기에 바로 붙어요. 오늘 일기가 여러 권이라면 열어 둔 일기에, 다른 날을 보고 있다면 가장 최근에 만든 오늘 일기에 저장해요.",
                              "「今撮る」で今日の日記に貼ります。今日の日記が複数あるときは開いているものを優先し、別の日を見ているときは今日の最新の一冊に保存します。"))
                    #endif
                    Text(lang("지난 기록은 사진첩에서 날짜를 골라 만들어요. 시간을 누르거나 사진을 옆으로 밀어보세요. 제목을 누르면 장면 이름을 바꿀 수 있어요.",
                              "過去の日記はアルバムで日付を選んで作ります。時刻を押すか写真を横にスワイプ。見出しを押すとタイトルを変更できます。"))
                    Text(lang("별은 몇 장이든 붙일 수 있어요. 리캡에서 사진을 네 장까지 고르고 제목과 한마디를 넣을지 정하세요.",
                              "星はいくつでも付けられます。振り返りで写真を4枚まで選び、タイトルやひと言を入れるか決められます。"))
                }
                Section(lang("기기 내 저장", "この端末に保存")) {
                    Text(lang("사진과 일기는 이 기기에만 저장돼요. 앱에서 찍은 사진은 사진 보관함에 자동으로 복사되지 않아요. 앱을 지우면 일기도 지워져요.",
                              "写真と日記はこの端末内に保存します。アプリ内で撮った写真は写真ライブラリに自動保存されません。アプリを削除すると日記も消えます。"))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(lang("일기 설정", "日記の設定"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(lang("완료", "完了")) { dismiss() } } }
        }.diarySheet()
    }

    private func nameField(_ id: Int, _ text: Binding<String>, _ ko: String, _ ja: String) -> some View {
        HStack {
            AvatarView(person: id, size: 30)
            TextField(lang(ko, ja), text: text)
                .onChange(of: text.wrappedValue) { _, name in
                    let trimmed = String(name.prefix(12))
                    if trimmed != name { text.wrappedValue = trimmed }
                }
        }
    }
}
