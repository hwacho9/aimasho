import SwiftUI

struct NoteSheet: View {
    let lang: Language
    let people: [Int]
    let notes: [DiaryNote]
    let save: (DiaryNote) -> Void
    let remove: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var author = 0
    @State private var words = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
                    TextField(lang("이때 어떤 일이 있었어?", "このとき何があった？"), text: $words, axis: .vertical)
                        .lineLimit(3...6).textFieldStyle(.plain).padding()
                        .background(.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .onChange(of: words) { _, value in words = String(value.prefix(56)) }
                        .accessibilityIdentifier("note.body")
                    HStack {
                        Text(lang("사진 없이도 남길 수 있어요", "写真がなくても書けます"))
                        Spacer()
                        Text("\(words.count) / 56").monospacedDigit()
                    }.font(.footnote).foregroundStyle(Theme.muted)
                    Button {
                        save(DiaryNote(person: author, body: words.trimmingCharacters(in: .whitespacesAndNewlines)))
                    } label: {
                        Text(lang("한마디 붙이기", "書き込む")).frame(maxWidth: .infinity)
                    }.buttonStyle(ActionPill()).disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("note.submit")
                    ForEach(notes.reversed()) { note in
                        Divider()
                        HStack {
                            AvatarView(person: note.person, size: 25)
                            Text(lang.name(note.person)).bold()
                            Text(note.body).frame(maxWidth: .infinity, alignment: .leading)
                            Button(role: .destructive) { remove(note.id) } label: {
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
}

struct DetailSheet: View {
    let lang: Language
    let photo: DiaryPhoto
    let pick: () -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                (PhotoFiles.image(photo.source) ?? Image(systemName: "photo"))
                    .resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    AvatarView(person: photo.person, size: 29)
                    Text(lang.name(photo.person)).bold()
                    Text(photo.time).monospacedDigit().foregroundStyle(Theme.muted)
                    Spacer()
                    Button(role: .destructive) { removing = true } label: {
                        Image(systemName: "trash").frame(width: 40, height: 40)
                    }.accessibilityLabel(lang("사진 삭제", "写真を削除"))
                }
                Spacer()
                Button(action: pick) {
                    Label(photo.isPick ? lang("리캡에서 보기", "振り返りを見る") : lang("대표 사진으로 선택", "代表写真にする"),
                          systemImage: "star.fill").frame(maxWidth: .infinity)
                }.buttonStyle(ActionPill(tint: Theme.teal))
            }
            .padding(20).background(Theme.paper)
            .navigationTitle(lang("사진 보기", "写真を見る"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(lang("닫기", "閉じる")) { dismiss() } } }
            .confirmationDialog(lang("일기에서 지울까요?", "日記から削除しますか？"), isPresented: $removing, titleVisibility: .visible) {
                Button(lang("삭제", "削除"), role: .destructive, action: remove)
                Button(lang("취소", "キャンセル"), role: .cancel) { }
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
                footer: { Text(lang("친구 이름은 모든 일기와 약속에 적용돼요.", "すべての日記と予定に反映されます。")) }
                Section(lang("함께 쓰는 방법", "日記の使い方")) {
                    Text(lang("시간을 누르거나 사진을 옆으로 밀어보세요. 장면 제목을 누르면 이름을 바꿀 수 있어요.", "時刻を押すか写真を横にスワイプ。見出しを押すとタイトルを変更できます。"))
                    Text(lang("별표는 친구마다 한 장이에요. 두 명 이상이 사진을 남기면 리캡을 만들 수 있어요.", "星は一人一枚。2人分の写真がそろうと振り返りカードを作れます。"))
                    Text(lang("제목 옆 저장 버튼은 지금 보는 사진과 스티커, 마지막 한마디를 담아요.", "見出しの隣の保存ボタンで写真とシール、最後のひと言を残せます。"))
                }
                Section(lang("기기 내 저장", "この端末に保存")) {
                    Text(lang("이 앱은 한 기기에서 친구별로 기록해요. 초대 전송과 다른 기기 동기화는 지원하지 않아요. 기기에서 앱을 삭제하면 일기도 지워져요.", "この端末でメンバーを切り替えて記録します。招待の送信や他の端末との同期には未対応です。アプリを削除すると日記も消えます。"))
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
