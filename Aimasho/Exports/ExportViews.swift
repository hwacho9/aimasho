import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import Photos
#endif

struct RecapView: View {
    let lang: Language
    let book: DiaryBook
    let onPick: (UUID) -> Void
    let onNext: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var frame = PrintRecipe.Frame.paper

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if Set(book.picks.map(\.person)).count >= 2 {
                        PrintPanel(lang: lang, recipe: .recap(book: book, frame: frame), height: 260) {
                            Text(lang("한 사람당 대표 사진 한 장씩. 별표를 옮겨도 다른 사진은 일기에 남아요.",
                                      "一人一枚。星を移しても、ほかの写真は日記に残ります。"))
                                .font(.subheadline).foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            picks
                            Picker(lang("프레임", "フレーム"), selection: $frame) {
                                Text(lang("종이", "ペーパー")).tag(PrintRecipe.Frame.paper)
                                Text(lang("필름", "フィルム")).tag(PrintRecipe.Frame.film)
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("recap.frame")
                        }
                    } else {
                        ContentUnavailableView {
                            Label(lang("친구의 한 장을 기다려요", "友だちの一枚を待っています"),
                                  systemImage: "photo.on.rectangle.angled")
                        } description: {
                            Text(lang("두 명 이상이 사진을 올리면 리캡을 만들 수 있어요. 그전에도 일기를 쓰고 한 페이지씩 저장할 수 있어요.",
                                      "2人分の写真がそろうとカードが作れます。その前でも日記を書いたり、ページごとに保存できます。"))
                        }
                        picks
                    }

                    Button(action: onNext) {
                        Label(lang("이 멤버로 다음 약속 잡기", "このメンバーで次の予定を立てる"),
                              systemImage: "calendar.badge.plus")
                            .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recap.next")
                }
                .padding(20).frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .background(Theme.paper)
            .navigationTitle(lang("우리의 한 장", "みんなの一枚"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) { dismiss() }
                }
            }
        }
        .diarySheet()
    }

    private var picks: some View {
        VStack(spacing: 10) {
            ForEach(book.people, id: \.self) { person in
                let photos = book.photos.filter { $0.person == person }
                if !photos.isEmpty {
                    HStack(spacing: 10) {
                        VStack(spacing: 2) {
                            AvatarView(person: person, size: 28)
                            Text(lang.name(person)).font(.caption.bold())
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(width: 48)
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 8) {
                                ForEach(photos, id: \.id) { photo in
                                    Button { onPick(photo.id) } label: {
                                        pickTile(photo)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(lang.name(person)) \(photo.time)")
                                    .accessibilityHint(lang("대표 사진으로 선택", "代表写真にする"))
                                    .accessibilityAddTraits(photo.isPick ? .isSelected : [])
                                    .accessibilityIdentifier("recap.pick.\(photo.id)")
                                }
                            }
                        }
                        .frame(height: 58)
                        .scrollIndicators(.hidden)
                    }
                }
            }
        }
    }

    private func pickTile(_ photo: DiaryPhoto) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        return Group {
            if let image = PhotoFiles.image(photo.source) {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: "exclamationmark.triangle")
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(shape)
        .overlay {
            if photo.isPick {
                shape.strokeBorder(Theme.coral, lineWidth: 3)
            }
        }
        .overlay(alignment: .topTrailing) {
            if photo.isPick {
                Image(systemName: "star.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.orange)
                    .padding(4).background(.white, in: Circle()).padding(4)
            }
        }
    }
}

struct PageExportView: View {
    let lang: Language
    let book: DiaryBook
    let hour: Int
    let photos: [DiaryPhoto]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if photos.isEmpty {
                    ContentUnavailableView(
                        lang("사진을 먼저 추가해 주세요", "まず写真を追加してください"),
                        systemImage: "photo.badge.plus"
                    )
                } else {
                    PrintPanel(lang: lang, recipe: .page(lang: lang, book: book, hour: hour, photos: photos),
                               height: 408) {
                        Text(lang("지금 펼친 사진과 스티커, 마지막 한마디가 담겨요.",
                                  "今のページの写真とシール、最後のひと言が入ります。"))
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .padding(20).frame(maxWidth: 540).frame(maxWidth: .infinity)
                }
            }
            .background(Theme.paper)
            .navigationTitle(lang("일기 페이지", "日記のページ"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) { dismiss() }
                }
            }
        }
        .diarySheet()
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
        VStack(spacing: 16) {
            Group {
                if completed != recipe {
                    ProgressView()
                } else if let output {
                    Image(decorative: output.image, scale: 3)
                        .resizable().scaledToFit()
                        .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
                        .accessibilityLabel(lang("저장할 이미지", "保存する画像"))
                } else {
                    Label(lang("이미지를 만들 수 없어요. 사진을 확인해 주세요.",
                               "画像を作れませんでした。写真を確認してください。"),
                          systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 16))

            choices

            if completed == recipe, let output {
                SaveOrShare(lang: lang, output: output)
            }
        }
        .task(id: recipe) {
            guard !Task.isCancelled else { return }
            output = recipe.render()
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
                Label(lang("PNG 저장", "PNGを保存"), systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionPill())
            .disabled(saving)
            .accessibilityIdentifier("print.save")

            ShareLink(
                item: SharePNG(data: output.data, name: output.filename),
                preview: SharePreview(output.filename, image: Image(decorative: output.image, scale: 3))
            ) {
                Label(lang("공유", "共有"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(ActionPill(tint: Theme.teal))
            .accessibilityIdentifier("print.share")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(lang("확인", "OK")) { message = nil }
        }
        #if os(macOS)
        .fileExporter(isPresented: $exportFile, document: PNGDocument(data: output.data),
                      contentType: .png, defaultFilename: output.filename) { result in
            if case let .failure(error) = result, (error as NSError).code != NSUserCancelledError {
                message = lang("파일을 저장하지 못했어요.", "ファイルを保存できませんでした。")
            }
        }
        #endif
    }

    private func save() {
        #if os(iOS)
        saving = true
        let data = output.data
        Task { @MainActor in
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                message = lang("설정에서 사진 추가를 허용하거나 공유 메뉴에서 파일로 저장해 주세요.",
                               "設定で写真の追加を許可するか、共有メニューからファイルに保存してください。")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
                message = lang("사진 앱에 저장했어요.", "写真に保存しました。")
            } catch {
                message = lang("사진 앱에 저장하지 못했어요. 공유 메뉴에서 파일로 저장할 수 있어요.",
                               "写真に保存できませんでした。共有メニューからファイルに保存できます。")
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
