import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import Photos
#endif

struct RecapView: View {
    let lang: Language
    let book: DiaryBook
    let onPick: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: StorySelection
    @State private var frame = PrintRecipe.Frame.paper
    @State private var includeTitle = false
    @State private var includeNote = false

    init(lang: Language, book: DiaryBook, onPick: @escaping (UUID) -> Void) {
        self.lang = lang
        self.book = book
        self.onPick = onPick
        _selection = State(initialValue: StorySelection(book: book))
    }

    var body: some View {
        NavigationStack {
            Group {
                if book.photos.isEmpty {
                    ContentUnavailableView(lang("사진 한 장으로 시작해요", "写真一枚から作れます",
                                                "Add a photo to start your recap"),
                                           systemImage: "photo.badge.plus")
                } else {
                    let chosen = selection.pictures(in: book)
                    let lastHour = chosen.last?.hourKey
                    let recipe = PrintRecipe.recap(book: book, frame: frame, selection: selection,
                                                   includeTitle: includeTitle, includeNote: includeNote)
                    PrintPanel(lang: lang, recipe: recipe, height: 328) {
                        Picker(lang("프레임", "フレーム", "Frame"), selection: $frame) {
                            Text(lang("피크닉", "ピクニック", "Picnic")).tag(PrintRecipe.Frame.paper)
                            Text(lang("필름", "フィルム", "Film")).tag(PrintRecipe.Frame.film)
                            Text(lang("민트 모눈", "ミント方眼", "Mint grid")).tag(PrintRecipe.Frame.grid)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("recap.frame")
                        .onChange(of: frame) { DiaryAnalytics.shared.action(.recapFrameChanged) }
                        photoPicker(chosen)
                        PrintPrivacy(lang: lang, isPage: false,
                                     notes: lastHour.flatMap { book.scene(at: $0).notes.last }.map { [$0] } ?? [],
                                     includeTitle: $includeTitle, includeNote: $includeNote)
                    }
                }
            }
            .background(Theme.paper)
            .navigationTitle(book.hasOtherDays ? lang("일기 리캡", "日記の振り返り", "Diary recap")
                             : lang("오늘의 한 장", "一日のまとめ", "Recap"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(.recapClose)
                        dismiss()
                    }
                }
            }
        }
        .diarySheet()
        .diaryScreen(.recap)
    }

    private func photoPicker(_ chosen: [DiaryPhoto]) -> some View {
        let full = chosen.count == StorySelection.limit
        let dated = book.hasOtherDays
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(lang("시간순으로 담기", "時間順に並べる", "By time taken")).font(.headline)
                Spacer(minLength: 2)
                if book.photos.count >= 3 {
                    Button {
                        DiaryAnalytics.shared.action(.recapPickThree)
                        selection.chooseThreeMoments(in: book)
                        includeNote = false
                    } label: {
                        Label(lang("외출 세 컷", "おでかけ3枚", "Pick 3"), systemImage: "sparkles")
                            .font(.caption.bold()).padding(.horizontal, 9).frame(height: 31)
                            .background(Theme.linen, in: Capsule()).frame(minHeight: 44)
                    }
                    .accessibilityHint(lang("첫 장과 중간 시각에 가까운 장, 마지막 장을 골라요", "最初・中間に近い時刻・最後の写真を選びます",
                                            "Selects the first and last photos and one taken near the midpoint."))
                    .accessibilityIdentifier("recap.three")
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
                }
                Text("\(chosen.count) / \(StorySelection.limit)")
                    .accessibilityIdentifier("recap.count")
                    .font(.subheadline.bold().monospacedDigit()).foregroundStyle(Theme.teal)
            }
            Text(full && book.photos.count > chosen.count
                 ? lang("사진을 바꾸려면 선택한 사진을 먼저 눌러 빼세요.", "入れ替えるには、選んだ写真をタップして外します。",
                        "To swap photos, tap a selected photo to remove it first.")
                 : lang("사진을 1~4장 골라요. 별표는 일기에 남아요.", "写真を1〜4枚選べます。星は日記に残ります。",
                        "Choose 1–4 photos. Your favorites stay in your diary."))
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(book.photos.sorted { $0.timelineMinute < $1.timelineMinute }) { photo in
                        let index = chosen.firstIndex { $0.id == photo.id }
                        let stamp = dated ? book.pageDayStamp(at: photo.hourKey, lang: lang) + " " + photo.time : photo.time
                        VStack(spacing: 0) {
                            Button {
                                if index == nil { DiaryAnalytics.shared.action(.recapSelectPhoto) }
                                else { DiaryAnalytics.shared.action(.recapDeselectPhoto) }
                                selection.toggle(photo.id)
                                if chosen.last?.id != selection.pictures(in: book).last?.id {
                                    includeNote = false
                                }
                            } label: {
                                pickTile(photo, index: index)
                            }
                            .buttonStyle(.plain)
                            .disabled(full && index == nil)
                            .accessibilityLabel(lang("사진", "写真", "Photo") + " " + stamp)
                            .accessibilityAddTraits(index == nil ? [] : .isSelected)
                            .accessibilityIdentifier("recap.pick.\(photo.id)")
                            Button {
                                DiaryAnalytics.shared.action(.recapFavoriteToggle)
                                onPick(photo.id)
                            } label: {
                                HStack(spacing: 5) {
                                    VStack(spacing: 1) {
                                        if dated {
                                            Text(verbatim: book.pageDayStamp(at: photo.hourKey, lang: lang, compact: true))
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        }
                                        Text(verbatim: photo.time)
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    }
                                    Image(systemName: photo.isPick ? "star.fill" : "star")
                                        .font(.system(size: 16))
                                        .foregroundStyle(photo.isPick ? Theme.coral : Theme.muted)
                                }.frame(width: 80, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(stamp + (photo.isPick
                                ? lang(" 즐겨찾기 해제", " お気に入りから外す", ", remove from favorites")
                                : lang(" 즐겨찾기 추가", " お気に入りに追加", ", add to favorites")))
                            .accessibilityIdentifier("recap.star.\(photo.id)")
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func pickTile(_ photo: DiaryPhoto, index: Int?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return Group {
            if let image = PhotoFiles.preview(photo.source) {
                image.resizable().scaledToFit()
            } else {
                Image(systemName: "exclamationmark.triangle")
            }
        }
        .frame(width: 80, height: 80)
        .clipShape(shape)
        .overlay(alignment: .topTrailing) {
            if let index {
                shape.strokeBorder(Theme.coral, lineWidth: 3)
                Text(verbatim: "\(index + 1)").font(.caption.bold())
                    .foregroundStyle(.white).frame(width: 22, height: 22)
                    .background(Theme.coral, in: Circle()).padding(5)
            }
        }
    }
}

struct PageExportView: View {
    let lang: Language
    let book: DiaryBook
    let hour: Int
    let page: Int
    @Environment(\.dismiss) private var dismiss
    @State private var includeTitle = false
    @State private var approvedNotes: [DiaryNote]?

    var body: some View {
        let notes = book.pageNotes(at: hour, page: page)
        // Incoming shared edits must never put unreviewed text into an open export.
        let includeNote = Binding(get: { approvedNotes == notes }, set: { approvedNotes = $0 ? notes : nil })
        let recipe = PrintRecipe.page(lang: lang, book: book, hour: hour, page: page,
                                      includeTitle: includeTitle, includeNote: includeNote.wrappedValue)
        NavigationStack {
            Group {
                if recipe.times.isEmpty {
                    ContentUnavailableView(lang("사진을 먼저 추가해 주세요", "まず写真を追加してください", "Add a photo first"),
                                           systemImage: "photo.badge.plus")
                } else {
                    PrintPanel(lang: lang, recipe: recipe, height: 408) {
                        PrintPrivacy(lang: lang, isPage: true, notes: notes,
                                     includeTitle: $includeTitle, includeNote: includeNote)
                    }
                }
            }
            .background(Theme.paper)
            .navigationTitle(lang("일기 페이지", "日記のページ", "Diary page"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる", "Close")) {
                        DiaryAnalytics.shared.action(.pageExportClose)
                        dismiss()
                    }
                }
            }
        }
        .diarySheet()
        .diaryScreen(.pageExport)
    }
}

private struct PrintPrivacy: View {
    let lang: Language
    let isPage: Bool
    let notes: [DiaryNote]
    @Binding var includeTitle: Bool
    @Binding var includeNote: Bool

    var body: some View {
        // Other selections and incoming edits can reset approval without a tap.
        let title = Binding(get: { includeTitle }, set: {
            DiaryAnalytics.shared.action(.exportTitleToggle)
            includeTitle = $0
        })
        let note = Binding(get: { includeNote }, set: {
            DiaryAnalytics.shared.action(.exportNoteToggle)
            includeNote = $0
        })
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isPage ? lang("일기와 장면 제목 넣기", "日記と場面のタイトルを入れる", "Include diary and scene titles")
                          : lang("일기 제목 넣기", "日記のタイトルを入れる", "Include diary title"), isOn: title)
                .accessibilityIdentifier("print.title")
            if !notes.isEmpty {
                Toggle(isOn: note) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(isPage ? lang("이 페이지의 한마디 \(notes.count)개 넣기", "このページのひと言を\(notes.count)件入れる",
                                           "Include \(lang.count(notes.count, "note")) on this page")
                                    : lang("마지막 사진 시간대의 한마디 넣기", "最後の写真の時間帯のひと言を入れる",
                                           "Include the note from the last photo’s scene"))
                        Text(verbatim: notes.map(\.body).joined(separator: " · "))
                            .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
                .accessibilityIdentifier("print.note")
            }
            Text(lang("날짜와 시각은 항상 표시돼요. 작성자 이름은 표시하지 않아요.",
                      "日付と時刻は常に表示されます。投稿者名は表示しません。",
                      "Dates and times are always visible. Author names are hidden."))
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).toggleStyle(.switch).tint(Theme.teal)
    }
}

private struct PrintPanel<Choices: View>: View {
    let lang: Language
    let recipe: PrintRecipe
    let height: CGFloat
    @ViewBuilder let choices: Choices

    @State private var completed: PrintRecipe?
    @State private var output: PrintedPNG?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Group {
                    if recipe.times.isEmpty {
                        Label(lang("사진을 1~4장 골라 주세요", "写真を1〜4枚選んでください", "Choose 1–4 photos"), systemImage: "photo")
                    } else if completed != recipe {
                        ProgressView()
                    } else if let output {
                        Image(decorative: output.image, scale: 3)
                            .resizable().scaledToFit()
                            .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
                            .accessibilityLabel(lang("저장할 이미지", "保存する画像", "Image preview"))
                    } else {
                        Label(lang("이미지를 만들 수 없어요. 사진을 확인해 주세요.",
                                   "画像を作れませんでした。写真を確認してください。",
                                   "Couldn’t create the image. Check your photos."),
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(Theme.linen, in: RoundedRectangle(cornerRadius: 16))
                choices
            }
            .padding(18).frame(maxWidth: 540).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Group {
                if completed == recipe, let output {
                    SaveOrShare(lang: lang, output: output)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: 540).frame(maxWidth: .infinity)
            .background(Theme.paper)
        }
        .foregroundStyle(Theme.ink)
        .task(id: recipe) {
            let image = await recipe.render()
            guard !Task.isCancelled else { return }
            if image == nil, !recipe.times.isEmpty { DiaryAnalytics.shared.action(.exportRenderFailed) }
            output = image
            completed = recipe
        }
    }
}

private struct SharePNG: Transferable {
    let data: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName { $0.name + ".png" }
    }
}

private struct SaveOrShare: View {
    let lang: Language
    let output: PrintedPNG

    @State private var message: String?
    @State private var saving = false
    #if os(macOS)
    @State private var exportFile = false
    #endif

    var body: some View {
        HStack(spacing: 10) {
            Button(action: save) {
                Label(lang("PNG 저장", "PNGを保存", "Save PNG"), systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill())
            .disabled(saving)
            .accessibilityIdentifier("print.save")

            ShareLink(
                item: SharePNG(data: output.data, name: output.filename),
                preview: SharePreview(output.filename, image: Image(decorative: output.image, scale: 3))
            ) {
                Label(lang("공유", "共有", "Share"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(ActionPill(tint: Theme.teal))
            .accessibilityIdentifier("print.share")
            .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.exportShareTap) })
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(lang("확인", "OK", "OK")) { message = nil }
        }
        #if os(macOS)
        .fileExporter(isPresented: $exportFile, document: PNGDocument(data: output.data),
                      contentType: .png, defaultFilename: output.filename) { result in
            switch result {
            case .success: break
            case let .failure(error) where (error as NSError).code == NSUserCancelledError: break
            case .failure:
                message = lang("파일을 저장하지 못했어요.", "ファイルを保存できませんでした。", "Couldn’t save the file.")
            }
        }
        #endif
    }

    private func save() {
        #if os(iOS)
        DiaryAnalytics.shared.action(.exportSave)
        saving = true
        let data = output.data
        Task { @MainActor in
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                DiaryAnalytics.shared.action(.exportAccessDenied)
                message = lang("설정에서 사진 추가를 허용하거나 공유 메뉴에서 파일로 저장해 주세요.",
                               "設定で写真の追加を許可するか、共有メニューからファイルに保存してください。",
                               "In Settings, allow \(Brand.name) to add photos, or choose Save to Files from the share menu.")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
                DiaryAnalytics.shared.action(.exportSaved)
                message = lang("사진 앱에 저장했어요.", "写真に保存しました。", "Saved to Photos.")
            } catch {
                DiaryAnalytics.shared.action(.exportSaveFailed)
                message = lang("사진 앱에 저장하지 못했어요. 공유 메뉴에서 파일로 저장할 수 있어요.",
                               "写真に保存できませんでした。共有メニューからファイルに保存できます。",
                               "Couldn’t save to Photos. You can choose Save to Files from the share menu.")
            }
        }
        #elseif os(macOS)
        exportFile = true
        #endif
    }
}

#if os(macOS)
private struct PNGDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.png]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let payload = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = payload
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif
