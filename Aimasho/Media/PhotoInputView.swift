import CoreLocation
import MapKit
import PhotosUI
import SwiftUI

/// A photo's date and wall clock are independent of the device's current time zone.
struct PhotoTimestampPicker: View {
    let lang: Language
    @Binding var day: Date
    @Binding var minute: Int
    let identifier: String
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            DatePicker(lang("촬영 날짜", "撮影日", "Date taken"), selection: Binding(
                get: { day },
                set: {
                    let value = DiaryTimeline.day(of: $0, in: .gmt)
                    guard value != day else { return }
                    onEdit()
                    day = value
                }
            ), displayedComponents: .date)
            .accessibilityIdentifier(identifier + ".day")
            DatePicker(lang("촬영 시각", "撮影時刻", "Time taken"), selection: Binding(
                get: { Date(timeIntervalSinceReferenceDate: Double(minute * 60)) },
                set: {
                    let value = (Int($0.timeIntervalSinceReferenceDate / 60) % 1440 + 1440) % 1440
                    guard value != minute else { return }
                    onEdit()
                    minute = value
                }
            ), displayedComponents: .hourAndMinute)
            .accessibilityIdentifier(identifier + ".clock")
        }
        .labelsHidden()
        .datePickerStyle(.compact)
        .environment(\.locale, lang.locale)
        .environment(\.timeZone, .gmt)
    }
}

private struct Choice: Identifiable, Sendable {
    enum Origin: Sendable {
        case sample(String)
        case imported(PreparedPhoto)
    }

    let id = UUID()
    let origin: Origin
    var minute: Int
    var day: Date
    var crop = PhotoCrop()
    var cropped: PreparedPhoto?
    // nil is untouched. An explicitly cleared name stays empty on a later batch lookup.
    var place: String?
    var placeName: String {
        get { place ?? "" }
        set { place = newValue }
    }

    var pendingHint: PhotoPlaceHint? {
        guard place == nil, case .imported(let original) = origin else { return nil }
        return original.placeHint
    }

    var needsTime: Bool {
        if case .imported(let photo) = origin { return photo.minute == nil || photo.captureDay == nil }
        return false
    }

    var image: Image? {
        if let cropped { return Image(decorative: cropped.thumbnail, scale: 1) }
        switch origin {
        case .sample(let name): return PhotoFiles.image(name)
        case .imported(let photo): return Image(decorative: photo.thumbnail, scale: 1)
        }
    }

    func original() throws -> PreparedPhoto {
        switch origin {
        case .imported(let photo): return photo
        case .sample(let name):
            guard let url = Resources.url(name, "jpg") else { throw CocoaError(.fileNoSuchFile) }
            return try PhotoFiles.prepare(Data(contentsOf: url))
        }
    }
}

struct PhotoInputView: View {
    private struct CropSelection: Identifiable {
        let id: UUID
        let source: PreparedPhoto
        let crop: PhotoCrop
    }

    let lang: Language
    let people: [Int]
    let defaultMinute: Int
    let defaultDay: Date
    let destination: String
    var remainingSharedSlots: Int? = nil
    let onAdd: ([PhotoDraft]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var person: Int?
    @State private var selected: [Choice] = []
    @State private var editing: CropSelection?
    @State private var items: [PhotosPickerItem] = []
    @State private var processed = 0
    @State private var problem: String?
    @State private var saving = false
    @State private var lookupID: UUID?
    @State private var cancelRequest: (() -> Void)?
    @State private var unresolved = false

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
                    Text(lang("사진은 촬영 날짜와 시간대별로 모여요. 날짜나 시간을 눌러 수정할 수 있어요.",
                              "写真は撮影日と時間帯ごとにまとまります。日付や時刻をタップして変更できます。",
                              "Photos are grouped by day and hour. Tap a date or time to change it."))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    if let remainingSharedSlots {
                        Label(lang("참여자 모두에게 보여요 · \(remainingSharedSlots)장 더 추가 가능",
                                   "参加者全員に表示されます · あと\(remainingSharedSlots)枚",
                                   "Visible to all members · Room for \(lang.count(remainingSharedSlots, "photo"))"),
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
                    #if DEBUG
                    if remainingSharedSlots == nil && ProcessInfo.processInfo.arguments.contains("-uiTestDiary") { samples }
                    #endif
                }
                .padding(20)
                .frame(maxWidth: 560, alignment: .leading)
                .disabled(saving)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { submit }
            .background(Theme.paper)
            .navigationTitle(lang("사진 추가", "写真を追加", "Add photos"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル", "Cancel")) {
                        DiaryAnalytics.shared.action(.photoImportCancel)
                        dismiss()
                    }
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
        .diaryScreen(.photoImport)
        .sheet(item: $editing) { edit in
            PhotoCropEditor(lang: lang, mode: .diary, data: edit.source.jpeg, crop: edit.crop,
                            cancel: { editing = nil }) { crop in
                // Always reframe the original. No file is written until the whole batch is confirmed.
                let output = try await Task.detached(priority: .userInitiated) {
                    try PhotoFiles.cropped(edit.source, using: crop)
                }.value
                try Task.checkCancellation()
                if let index = selected.firstIndex(where: { $0.id == edit.id }) {
                    selected[index].crop = crop
                    selected[index].cropped = crop == PhotoCrop() ? nil : output
                }
                editing = nil
            }
        }
        .onChange(of: items) { _, batch in
            if !batch.isEmpty { DiaryAnalytics.shared.action(.photoPickerSelected) }
        }
        .task(id: items) {
            if !items.isEmpty { await load(items) }
        }
        .task(id: lookupID) {
            if let lookupID { await suggestPlaces(lookupID) }
        }
        .onDisappear { cancelLookup() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cancelLookup() }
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
                if !Task.isCancelled { DiaryAnalytics.shared.action(.photoImportSaveFailed) }
                problem = lang("기기 저장 공간을 확인한 뒤 다시 시도해 주세요.", "空き容量を確認して、もう一度お試しください。",
                               "Check your device storage and try again.")
            }
            saving = false
        }
    }

    private var authors: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lang("누가 찍었나요?", "誰が撮った写真？", "Who took the photos?"))
                .font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(people, id: \.self) { id in
                        let active = id == author
                        Button {
                            if !active { DiaryAnalytics.shared.action(.photoImportAuthorChanged) }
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
                    Text(lang("불러오는 중", "読み込み中", "Loading") + "  \(processed) / \(items.count)")
                } else {
                    Label(lang("내 사진 보관함에서 선택", "写真ライブラリから選ぶ", "Choose from photo library"), systemImage: "photo.on.rectangle.angled")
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
        .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.photoPickerOpen) })
        .disabled(reading || lookupID != nil)
    }

    private var samples: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lang("예시 사진", "サンプル写真", "Sample photos")).font(.headline)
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
                            selected.append(Choice(origin: .sample(sample.name), minute: sample.minute, day: defaultDay))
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
                    .accessibilityLabel(lang("예시 사진 ", "サンプル写真 ", "Sample photo at ") + time)
                    .accessibilityAddTraits(index != nil ? .isSelected : [])
                    .accessibilityIdentifier("photo.sample.\(sample.name)")
                }
            }
            .disabled(reading || lookupID != nil)
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(lang("선택한 사진", "選択した写真", "Selected photos")).font(.headline)
            if lookupID != nil || selected.contains(where: { $0.pendingHint != nil }) {
                placeSuggestions
            }
            if remainingSharedSlots != nil && selected.contains(where: { !$0.placeName.isEmpty }) {
                Text(lang("저장한 장소 이름은 참여자 모두에게 보여요.",
                          "保存した場所の名前はメンバー全員に表示されます。",
                          "Everyone in this diary can see the place names you save."))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            ForEach($selected) { $photo in
                HStack(spacing: 6) {
                    Button {
                        do {
                            editing = CropSelection(id: photo.id, source: try photo.original(), crop: photo.crop)
                        } catch {
                            DiaryAnalytics.shared.action(.photoCropLoadFailed)
                            problem = lang("사진을 불러오지 못했어요.", "写真を読み込めませんでした。", "Couldn’t load the photo.")
                        }
                    } label: {
                        HStack(spacing: 8) {
                            photo.image?.resizable().scaledToFit().frame(width: 48, height: 48)
                            Label(lang("자르기", "トリミング", "Crop"), systemImage: "crop")
                                .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(Theme.teal)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("photo.crop")
                    .accessibilityValue(photo.cropped == nil ? lang("원본", "オリジナル", "Original") : lang("편집됨", "編集済み", "Edited"))
                    Spacer(minLength: 0)
                    Button {
                        DiaryAnalytics.shared.action(.photoImportDeselect)
                        let id = photo.id
                        selected.removeAll { $0.id == id }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.muted)
                            .frame(width: 42, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang("선택 해제", "選択を解除", "Deselect"))
                }
                PhotoTimestampPicker(lang: lang, day: $photo.day, minute: $photo.minute, identifier: "photo.import") {
                    DiaryAnalytics.shared.action(.photoImportTimeChanged)
                }
                .tint(photo.needsTime ? Theme.coral : Theme.teal)
                DiaryPlaceField(lang: lang, place: $photo.placeName, shared: remainingSharedSlots != nil)
                    .font(.subheadline).padding(.leading, 4)
                    .accessibilityIdentifier("photo.place")
                Divider()
            }
            .disabled(lookupID != nil)
            if selected.contains(where: \.needsTime) {
                Text(lang(
                    "촬영 정보가 없는 사진에 기본값을 넣었어요. 날짜와 시간을 확인해 주세요.",
                    "撮影情報のない写真には仮の日時を入れました。日付と時刻をご確認ください。",
                    "Some photos had missing timestamps. Check their suggested dates and times."
                ))
                .font(.caption)
                .foregroundStyle(Theme.muted)
            }
        }
    }

    private var placeSuggestions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if lookupID != nil {
                    DiaryAnalytics.shared.action(.photoPlaceStop)
                    cancelLookup()
                } else {
                    DiaryAnalytics.shared.action(.photoPlaceLookup)
                    unresolved = false
                    lookupID = UUID()
                }
            } label: {
                HStack {
                    if lookupID == nil {
                        Label(lang("사진 위치로 장소 채우기", "写真の位置から場所を入力", "Fill places from photos"),
                              systemImage: "mappin.and.ellipse")
                    } else {
                        ProgressView().controlSize(.small)
                        Text(lang("장소 찾기 중단", "場所の検索を中止", "Stop finding places"))
                    }
                }
                .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(reading)
            .accessibilityIdentifier(lookupID == nil ? "photo.place.lookup" : "photo.place.stop")
            Text(lang("사진의 대략적인 위치를 Apple 지도에 보내 도시를 찾아요. 추가하기 전에 이름을 수정하거나 지울 수 있어요.",
                      "写真のおおよその位置をAppleマップに送って市区町村を調べます。追加前に名前を変更・削除できます。",
                      "Send approximate photo locations to Apple Maps to find cities. You can edit or remove names before adding photos."))
                .font(.footnote).foregroundStyle(Theme.muted)
            if unresolved {
                Text(lang("찾지 못한 장소는 직접 입력할 수 있어요.",
                          "見つからなかった場所は手入力できます。",
                          "You can enter missing places by hand."))
                    .font(.footnote.bold()).foregroundStyle(Theme.teal)
            }
        }
    }

    private var submit: some View {
        let ready = author != nil && !selected.isEmpty && !reading && !saving && lookupID == nil
            && selected.count <= (remainingSharedSlots ?? Int.max)
        return Button {
            DiaryAnalytics.shared.action(.photoImportSubmit)
            saving = true
        } label: {
            Text(selected.isEmpty ? lang("사진을 골라주세요", "写真を選んでください", "Choose photos")
                : lang("\(selected.count)장 추가하기", "\(selected.count)枚を追加",
                       "Add \(lang.count(selected.count, "photo"))"))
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

    private func load(_ batch: [PhotosPickerItem]) async {
        problem = nil
        unresolved = false
        processed = 0
        for item in batch {
            do {
                try Task.checkCancellation()
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try Task.checkCancellation()
                let photo = try await Task.detached(priority: .userInitiated) {
                    try PhotoFiles.prepare(data, includePlaceHint: true)
                }.value
                try Task.checkCancellation()
                selected.append(Choice(origin: .imported(photo), minute: photo.minute ?? defaultMinute,
                                       day: photo.captureDay ?? defaultDay))
            } catch {
                if Task.isCancelled { return }
                if problem == nil { DiaryAnalytics.shared.action(.photoImportReadFailed) }
                problem = lang("일부 사진을 읽지 못했어요. 다른 사진을 골라주세요.", "一部の写真を読み込めません。別の写真を選んでください。",
                               "Some photos couldn’t be loaded. Try different photos.")
            }
            processed += 1
        }
        items = []
    }

    private func cancelLookup() {
        lookupID = nil
        cancelRequest?()
        cancelRequest = nil
    }

    // Only the explicit lookup button starts a request. Reuse one result per rounded cell.
    @MainActor private func suggestPlaces(_ id: UUID) async {
        var visited = Set<PhotoPlaceHint>()
        for hint in selected.compactMap(\.pendingHint) where visited.insert(hint).inserted {
            guard !Task.isCancelled, lookupID == id else { return }
            do {
                let result = try await city(for: hint)
                guard !Task.isCancelled, lookupID == id else { return }
                guard let name = DiaryPlace.normalized(result), DiaryPlace.isValid(name) else { continue }
                for index in selected.indices where selected[index].pendingHint == hint {
                    selected[index].place = name
                }
            } catch {
                // Don't keep submitting a batch if Maps is offline or throttled.
                if (error as? MKError)?.code != .placemarkNotFound && (error as? CLError)?.code != .geocodeFoundNoResult {
                    break
                }
            }
        }
        guard !Task.isCancelled, lookupID == id else { return }
        unresolved = selected.contains { $0.pendingHint != nil }
        cancelRequest = nil
        lookupID = nil
    }

    @MainActor private func city(for hint: PhotoPlaceHint) async throws -> String? {
        let location = CLLocation(latitude: hint.latitude, longitude: hint.longitude)
        if #available(iOS 26, macOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            request.preferredLocale = lang.locale
            cancelRequest = { request.cancel() }
            let items = try await request.mapItems
            return items.first?.addressRepresentations?.cityName
        } else {
            let geocoder = CLGeocoder()
            cancelRequest = { geocoder.cancelGeocode() }
            let places = try await geocoder.reverseGeocodeLocation(location, preferredLocale: lang.locale)
            return places.first?.locality ?? places.first?.subAdministrativeArea
        }
    }

    private nonisolated static func store(_ choices: [Choice], person: Int) async throws -> [PhotoDraft] {
        var saved: [PhotoDraft] = []
        do {
            for choice in choices {
                try Task.checkCancellation()
                let source: String
                if let cropped = choice.cropped {
                    source = try PhotoFiles.write(cropped)
                } else {
                    switch choice.origin {
                    case .sample(let name): source = name
                    case .imported(let photo): source = try PhotoFiles.write(photo)
                    }
                }
                saved.append(PhotoDraft(source: source, minute: choice.minute, person: person,
                                        place: DiaryPlace.normalized(choice.place), day: choice.day))
            }
            return saved
        } catch {
            saved.forEach { PhotoFiles.remove($0.source) }
            throw error
        }
    }
}
