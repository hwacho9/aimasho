import PhotosUI
import SwiftUI

private struct Choice: Identifiable, Sendable {
    enum Origin: Sendable {
        case sample(String)
        case imported(PreparedPhoto)
    }

    let id = UUID()
    let origin: Origin
    var minute: Int

    var needsTime: Bool {
        if case .imported(let photo) = origin { return photo.minute == nil }
        return false
    }

    var image: Image? {
        switch origin {
        case .sample(let name): return PhotoFiles.image(name)
        case .imported(let photo): return Image(decorative: photo.thumbnail, scale: 1)
        }
    }
}

struct PhotoInputView: View {
    let lang: Language
    let people: [Int]
    let defaultMinute: Int
    let destination: String
    var remainingSharedSlots: Int? = nil
    let onAdd: ([PhotoDraft]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var person: Int?
    @State private var selected: [Choice] = []
    @State private var items: [PhotosPickerItem] = []
    @State private var processed = 0
    @State private var problem: String?
    @State private var saving = false

    private static let samples: [(name: String, minute: Int)] = [
        ("crossing", 618), ("window", 622), ("soda", 760), ("pudding", 762),
        ("friends", 932), ("wave", 934), ("shell", 938), ("shadows", 1036),
        ("beach", 1049), ("sunset", 1066), ("train", 1082)
    ]

    private var author: Int? { person ?? people.first }
    private var reading: Bool { !items.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(destination, systemImage: "book.closed")
                        .font(.headline).lineLimit(2)
                    Text(lang("선택한 사진은 이 일기에 촬영 시각 순으로 붙어요. 시간을 눌러 바꿀 수 있어요.",
                              "選んだ写真はこの日記に撮影時刻順で並びます。時刻はタップして変更できます。"))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    if let remainingSharedSlots {
                        Label(lang("참여자 모두에게 보여요 · \(remainingSharedSlots)장 더 추가 가능",
                                   "参加者全員に表示されます · あと\(remainingSharedSlots)枚"),
                              systemImage: "person.2.fill")
                            .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                    }
                    if people.count > 1 { authors }
                    picker
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(Theme.coral)
                    }
                    if !selected.isEmpty { selection }
                    if remainingSharedSlots == nil { samples }
                }
                .padding(20)
                .frame(maxWidth: 560, alignment: .leading)
                .disabled(saving)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { submit }
            .background(Theme.paper)
            .navigationTitle(lang("사진 추가", "写真を追加"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル")) { dismiss() }
                        .disabled(saving)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 480, minHeight: 520, idealHeight: 670)
        #endif
        .foregroundStyle(Theme.ink)
        .tint(Theme.teal)
        .environment(\.locale, lang.locale)
        .interactiveDismissDisabled(saving)
        .task(id: items) {
            if !items.isEmpty { await load(items) }
        }
        .task(id: saving) {
            guard saving, let author else { return }
            do {
                let drafts = try await Self.store(selected, person: author)
                guard !Task.isCancelled else {
                    drafts.forEach { PhotoFiles.remove($0.source) }
                    return
                }
                onAdd(drafts)
            } catch {
                problem = lang("기기 저장 공간을 확인한 뒤 다시 시도해 주세요.", "空き容量を確認して、もう一度お試しください。")
            }
            saving = false
        }
    }

    private var authors: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lang("누가 찍었나요?", "誰が撮った写真？"))
                .font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(people, id: \.self) { id in
                        let active = id == author
                        Button {
                            person = id
                        } label: {
                            HStack(spacing: 5) {
                                AvatarView(person: id, size: 25)
                                Text(lang.name(id))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(active ? Theme.teal : Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(active ? Theme.teal.opacity(0.1) : .white, in: Capsule())
                            .overlay(Capsule().stroke(active ? Theme.teal : Theme.ink.opacity(0.1)))
                            .padding(1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("photo.author.\(id)")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var picker: some View {
        PhotosPicker(
            selection: $items, selectionBehavior: .ordered,
            matching: .images, preferredItemEncoding: .current
        ) {
            HStack {
                if reading {
                    ProgressView().controlSize(.small)
                    Text(lang("불러오는 중", "読み込み中") + "  \(processed) / \(items.count)")
                } else {
                    Label(lang("내 사진 보관함에서 선택", "写真ライブラリから選ぶ"), systemImage: "photo.on.rectangle.angled")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.white, in: Capsule())
            .overlay(Capsule().stroke(Theme.teal.opacity(0.45)))
            .foregroundStyle(Theme.teal)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("photo.picker")
        .disabled(reading)
    }

    private var samples: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lang("예시 사진", "サンプル写真")).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                ForEach(Self.samples, id: \.name) { sample in
                    let index = selected.firstIndex {
                        if case .sample(let name) = $0.origin { return name == sample.name }
                        return false
                    }
                    let time = String(format: "%02d:%02d", sample.minute / 60, sample.minute % 60)
                    Button {
                        if let index {
                            selected.remove(at: index)
                        } else {
                            selected.append(Choice(origin: .sample(sample.name), minute: sample.minute))
                        }
                    } label: {
                        tile(PhotoFiles.preview(sample.name))
                            .overlay(alignment: .bottomLeading) {
                                Text(time)
                                    .font(.caption2.monospacedDigit().bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 3)
                                    .background(.black.opacity(0.57), in: RoundedRectangle(cornerRadius: 5))
                                    .padding(5)
                            }
                            .overlay {
                                if let index {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(Theme.coral, lineWidth: 3)
                                    Text("\(index + 1)")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .frame(minWidth: 23, minHeight: 23)
                                        .background(Theme.coral, in: Circle())
                                        .padding(4)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang("예시 사진 ", "サンプル写真 ") + time)
                    .accessibilityAddTraits(index != nil ? .isSelected : [])
                    .accessibilityIdentifier("photo.sample.\(sample.name)")
                }
            }
            .disabled(reading)
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(lang("선택한 사진", "選択した写真")).font(.headline)
            ForEach($selected) { $photo in
                HStack(spacing: 6) {
                    tile(photo.image).frame(width: 48, height: 48)
                    Text(photo.needsTime ? lang("시각 확인", "時刻の確認") : lang("촬영 시각", "撮影時刻"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(photo.needsTime ? Theme.teal : Theme.muted)
                    Spacer(minLength: 0)
                    DatePicker(
                        lang("촬영 시각", "撮影時刻"),
                        selection: timeBinding($photo.minute), displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .environment(\.timeZone, .gmt)
                    Button {
                        let id = photo.id
                        selected.removeAll { $0.id == id }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.muted)
                            .frame(width: 42, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang("선택 해제", "選択を解除"))
                }
            }
            if selected.contains(where: \.needsTime) {
                Text(lang(
                    "촬영 시각이 없어서 현재 페이지 시각을 넣었어요. 시간을 눌러 조정하세요.",
                    "撮影時刻が不明のため、今のページの時刻を入れました。タップして調整できます。"
                ))
                .font(.caption)
                .foregroundStyle(Theme.muted)
            }
        }
    }

    private var submit: some View {
        let ready = author != nil && !selected.isEmpty && !reading && !saving && selected.count <= (remainingSharedSlots ?? Int.max)
        return Button {
            saving = true
        } label: {
            Text(selected.isEmpty ? lang("사진을 골라주세요", "写真を選んでください")
                : lang("\(selected.count)장 추가하기", "\(selected.count)枚を追加"))
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(ready ? Theme.coral : Theme.muted.opacity(0.5), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityIdentifier("photo.add")
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func tile(_ image: Image?) -> some View {
        Color.secondary.opacity(0.1)
            .aspectRatio(1, contentMode: .fit)
            .overlay { image?.resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // Treat time as minutes from midnight on a fixed UTC day, independent of DST.
    private func timeBinding(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Date(timeIntervalSinceReferenceDate: TimeInterval(minute.wrappedValue * 60)) },
            set: { minute.wrappedValue = (Int($0.timeIntervalSinceReferenceDate / 60) % 1440 + 1440) % 1440 }
        )
    }

    private func load(_ batch: [PhotosPickerItem]) async {
        problem = nil
        processed = 0
        for item in batch {
            do {
                try Task.checkCancellation()
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try Task.checkCancellation()
                let photo = try await Task.detached(priority: .userInitiated) {
                    try PhotoFiles.prepare(data)
                }.value
                try Task.checkCancellation()
                selected.append(Choice(origin: .imported(photo), minute: photo.minute ?? defaultMinute))
            } catch {
                if Task.isCancelled { return }
                problem = lang("일부 사진을 읽지 못했어요. 다른 사진을 골라주세요.", "一部の写真を読み込めません。別の写真を選んでください。")
            }
            processed += 1
        }
        items = []
    }

    private nonisolated static func store(_ choices: [Choice], person: Int) async throws -> [PhotoDraft] {
        var saved: [PhotoDraft] = []
        do {
            for choice in choices {
                try Task.checkCancellation()
                let source: String
                switch choice.origin {
                case .sample(let name): source = name
                case .imported(let photo): source = try PhotoFiles.write(photo)
                }
                saved.append(PhotoDraft(source: source, minute: choice.minute, person: person))
            }
            return saved
        } catch {
            saved.forEach { PhotoFiles.remove($0.source) }
            throw error
        }
    }
}
