import MapKit
import SwiftUI

struct DiaryPlaceField: View {
    let lang: Language
    @Binding var place: String
    let shared: Bool
    var editable = true
    var title: String? = nil
    @State private var editing = false

    var body: some View {
        Button {
            DiaryAnalytics.shared.action(.placeOpen)
            editing = true
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.teal)
                if place.isEmpty {
                    Text(lang("장소 추가", "場所を追加", "Add a place")).foregroundStyle(Theme.teal)
                    Spacer(minLength: 4)
                    Text(lang("선택", "任意", "Optional")).font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    Text(place).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                }
                if editable {
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.muted)
                }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? lang("장소", "場所", "Place"))
        .accessibilityValue(place.isEmpty ? lang("선택 사항", "任意", "Optional") : place)
        .disabled(!editable)
        .sheet(isPresented: $editing) {
            DiaryPlaceEditor(lang: lang, shared: shared, place: $place, title: title)
                .diarySheet()
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #endif
        }
    }
}

struct DiaryPlaceEditor: View {
    let lang: Language
    let shared: Bool
    let title: String
    let photoPlaces: [String]
    @Binding var place: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    var edits = DiaryFormEdits()
    @State private var draft: String
    @State private var search: MKLocalSearch?
    @State private var results: [MKMapItem]?
    @State private var failed = false

    init(lang: Language, shared: Bool, place: Binding<String>, title: String? = nil, photoPlaces: [String] = []) {
        self.lang = lang
        self.shared = shared
        self.title = title ?? lang("장소", "場所", "Place")
        self.photoPlaces = photoPlaces
        _place = place
        _draft = State(initialValue: place.wrappedValue)
    }

    private var name: String? { DiaryPlace.normalized(draft) }
    private var valid: Bool { DiaryPlace.isValid(draft) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.teal)
                        TextField(lang("장소 이름", "場所の名前", "Place name"), text: edits.track($draft, .placeInput))
                            .textFieldStyle(.plain)
                            .focused($typing)
                            .submitLabel(.done)
                            .accessibilityIdentifier("place.name")
                        if !draft.isEmpty {
                            Button {
                                DiaryAnalytics.shared.action(.placeClear)
                                draft = ""
                                typing = true
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                                    .frame(width: 36, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(lang("입력 지우기", "入力を消去", "Clear text"))
                            .accessibilityIdentifier("place.clear")
                        }
                    }
                    .frame(minHeight: 54).padding(.horizontal, 14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    if !valid {
                        Text(lang("장소 이름은 한 줄로 80자 이내로 입력해 주세요.",
                                  "場所の名前は1行で80文字以内にしてください。",
                                  "Use a single line of up to 80 characters."))
                            .font(.footnote).foregroundStyle(Theme.coral)
                    } else if shared {
                        Text(lang("저장한 장소 이름은 일기 참여자에게 보여요.",
                                  "保存した場所の名前は日記のメンバーに表示されます。",
                                  "Members of this diary can see the place name you save."))
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    if !photoPlaces.isEmpty && results == nil && search == nil {
                        Text(lang("이 페이지의 사진에서 선택", "このページの写真から選ぶ", "Choose from photos on this page"))
                            .font(.footnote.bold()).foregroundStyle(Theme.muted)
                        ForEach(photoPlaces.indices, id: \.self) { index in
                            let name = photoPlaces[index]
                            Button {
                                DiaryAnalytics.shared.action(.placeUsePhoto)
                                draft = name
                                typing = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "photo")
                                    Text(verbatim: name).multilineTextAlignment(.leading)
                                    Spacer()
                                    if name == draft { Image(systemName: "checkmark") }
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).foregroundStyle(Theme.teal)
                            .accessibilityIdentifier("place.photo.\(index)")
                        }
                    }
                    Button(action: findPlaces) {
                        HStack {
                            Label(lang("Apple 지도에서 검색", "Appleマップで検索", "Search Apple Maps"),
                                  systemImage: "magnifyingglass")
                            Spacer()
                            if search != nil { ProgressView().controlSize(.small) }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
                    .disabled(!valid || name == nil || search != nil)
                    .accessibilityIdentifier("place.search")
                    if failed || results?.isEmpty == true {
                        Text(failed
                             ? lang("지도에 연결할 수 없어요. 입력한 이름으로 저장할 수 있어요.",
                                    "マップに接続できません。入力した名前で保存できます。",
                                    "Maps isn’t available. You can still save the name you typed.")
                             : lang("검색 결과가 없어요. 입력한 이름으로 저장할 수 있어요.",
                                    "検索結果がありません。入力した名前で保存できます。",
                                    "No places found. You can still save the name you typed."))
                            .foregroundStyle(Theme.muted).font(.subheadline)
                            .accessibilityIdentifier("place.searchStatus")
                    }
                    if let results {
                        ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                            if let title = DiaryPlace.normalized(item.name) {
                                Divider()
                                Button {
                                    DiaryAnalytics.shared.action(.placeSelectResult)
                                    resetSearch()
                                    draft = title
                                    typing = !DiaryPlace.isValid(title)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(title).font(.body.weight(.medium))
                                        if let address = address(of: item), address != title {
                                            Text(address).font(.footnote).foregroundStyle(Theme.muted)
                                        }
                                    }
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("place.result.\(index)")
                            }
                        }
                    }
                    if !place.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            DiaryAnalytics.shared.action(.placeRemove)
                            place = ""
                            dismiss()
                        } label: {
                            Label(lang("장소 삭제", "場所を削除", "Remove place"), systemImage: "minus.circle")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("place.remove")
                    }
                }
                .padding(20).frame(maxWidth: 540)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル", "Cancel")) {
                        DiaryAnalytics.shared.action(.placeCancel)
                        dismiss()
                    }
                    .accessibilityIdentifier("place.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(lang("완료", "完了", "Done")) {
                        guard let name, valid else { return }
                        DiaryAnalytics.shared.action(.placeApply)
                        place = name
                        dismiss()
                    }
                    .disabled(!valid || name == nil)
                    .accessibilityIdentifier("place.done")
                }
            }
        }
        .diaryScreen(.placeEditor)
        .onAppear { typing = place.isEmpty && photoPlaces.isEmpty }
        .onChange(of: draft) { _, _ in resetSearch() }
        .onDisappear { resetSearch() }
    }

    private func address(of item: MKMapItem) -> String? {
        if #available(iOS 26, macOS 26, *) {
            return item.address?.fullAddress
        }
        return item.placemark.title
    }

    private func resetSearch() {
        search?.cancel()
        search = nil
        results = nil
        failed = false
    }

    // Typing and saving work offline. Only this explicit action sends a query to Maps.
    private func findPlaces() {
        guard let name, valid else { return }
        DiaryAnalytics.shared.action(.placeSearch)
        typing = false
        resetSearch()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = name
        let lookup = MKLocalSearch(request: request)
        search = lookup
        Task { @MainActor in
            do {
                let response = try await lookup.start()
                guard search === lookup else { return }
                results = response.mapItems.filter { DiaryPlace.normalized($0.name) != nil }
            } catch {
                guard search === lookup else { return }
                if (error as? MKError)?.code == .placemarkNotFound { results = [] }
                else { failed = true }
            }
            if failed {
                DiaryAnalytics.shared.action(.placeSearchFailed)
            } else if results?.isEmpty == true {
                DiaryAnalytics.shared.action(.placeSearchEmpty)
            } else {
                DiaryAnalytics.shared.action(.placeSearchResults)
            }
            search = nil
        }
    }
}
