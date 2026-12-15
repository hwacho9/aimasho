import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct PrintedPNG {
    let data: Data
    let image: CGImage
    let filename: String
}

/// Only the fields intended for the print are drawn. Neither EXIF nor participant names are appended.
struct PrintRecipe: Equatable {
    enum Frame { case paper, film }

    private let title: String
    private let date: String
    private let photos: [DiaryPhoto]
    private let frame: Frame
    private let scene: DiaryScene?
    private let heading: String

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func recap(book: DiaryBook, frame: Frame) -> PrintRecipe {
        PrintRecipe(title: book.title, date: day(book.date), photos: book.picks,
                    frame: frame, scene: nil, heading: "")
    }

    static func page(lang: Language, book: DiaryBook, hour: Int, photos: [DiaryPhoto]) -> PrintRecipe {
        let scene = book.scene(at: hour)
        let heading = scene.title.isEmpty ? lang("이 시간, 우리", "この時間の私たち") : scene.title
        return PrintRecipe(title: book.title, date: day(book.date), photos: photos, frame: .paper,
                           scene: scene, heading: heading)
    }

    @MainActor
    func render() -> PrintedPNG? {
        if scene == nil {
            guard (2...4).contains(photos.count), Set(photos.map(\.person)).count == photos.count else { return nil }
        } else {
            guard (1...2).contains(photos.count) else { return nil }
        }
        let images = photos.compactMap { PhotoFiles.image($0.source) }
        guard images.count == photos.count else { return nil }
        let renderer = ImageRenderer(content: printView(images).environment(\.colorScheme, .light))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { return nil }
        let suffix = scene == nil ? "recap" : photos[0].time.replacingOccurrences(of: ":", with: "")
        return PrintedPNG(data: bytes as Data, image: image, filename: "aimasho-\(date)-\(suffix)")
    }

    @MainActor @ViewBuilder
    private func printView(_ images: [Image]) -> some View {
        if let scene {
            DiaryPagePrint(title: title, date: date, heading: heading, scene: scene,
                           images: images, times: photos.map(\.time))
        } else {
            RecapPrint(title: title, date: date, film: frame == .film, images: images)
        }
    }
}

// Layout is defined in points for a 3x export. The rendered bitmap is reused for the preview.
private struct RecapPrint: View {
    let title: String
    let date: String
    let film: Bool
    let images: [Image]

    private var ink: Color { film ? Color(red: 1, green: 0.98, blue: 0.94) : Theme.ink }
    private var accent: Color { film ? Color(red: 1, green: 0.71, blue: 0.39) : Theme.coral }

    private var stock: some View {
        ZStack {
            if film {
                Color(red: 0.12, green: 0.13, blue: 0.14)
                Path { path in
                    for x in [7, 343] {
                        for y in stride(from: 12, through: 530, by: 17) {
                            path.addRoundedRect(in: CGRect(x: x, y: y, width: 10, height: 6),
                                                cornerSize: CGSize(width: 1.5, height: 1.5))
                        }
                    }
                }.fill(Color(red: 0.94, green: 0.9, blue: 0.84))
            } else {
                Color(red: 1, green: 0.98, blue: 0.92)
                ForEach([true, false], id: \.self) { vertical in
                    Path { path in
                        for i in stride(from: 0, to: 540, by: 16) {
                            path.addRect(vertical ? CGRect(x: i, y: 0, width: 8, height: 540)
                                                  : CGRect(x: 0, y: i, width: 360, height: 8))
                        }
                    }.fill(Color.orange.opacity(0.075))
                }
            }
        }.clipped()
    }

    private func slot(_ index: Int) -> CGRect {
        let pair = images.count == 4 || (images.count == 3 && index > 0)
        let right = pair && (index + images.count) % 2 == 1
        let bottom = index >= (images.count == 4 ? 2 : 1)
        return CGRect(x: right ? 185 : 26, y: bottom ? 295 : 94,
                      width: pair ? 149 : 308, height: 191)
    }

    private func framed(_ index: Int) -> some View {
        let rect = slot(index)
        let pad: CGFloat = film ? 0 : 7
        let angle = (index.isMultiple(of: 2) ? -1.0 : 1) * (rect.width > 200 ? 1.3 : 2.4)
        return images[index].resizable().scaledToFill()
            .frame(width: rect.width - 2 * pad, height: rect.height - 3 * pad)
            .clipped()
            .frame(width: rect.width, height: rect.height, alignment: .top)
            .offset(y: pad)
            .background(Color.white)
            .overlay(alignment: .top) {
                if !film && index.isMultiple(of: 2) {
                    PrintTape(color: index == 0 ? .orange : .mint, width: 64)
                        .rotationEffect(.degrees(index == 0 ? -3 : 4)).offset(y: -6)
                }
            }
            .shadow(color: .black.opacity(film ? 0 : 0.18), radius: 3.2, y: 2)
            .rotationEffect(.degrees(film ? 0 : angle))
            .position(x: rect.midX, y: rect.midY)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            stock
            Text(verbatim: date.replacingOccurrences(of: "-", with: " . "))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(film ? accent : Theme.teal)
                .offset(x: 26, y: 16)
            Text(verbatim: title)
                .font(.system(size: 25, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.46).lineLimit(2)
                .frame(width: 260, height: 46, alignment: .leading)
                .offset(x: 26, y: 32)
            Image(systemName: "sparkles")
                .font(.system(size: 37, weight: .light))
                .foregroundStyle(accent).offset(x: 291, y: 21)
            ForEach(images.indices, id: \.self) { framed($0) }
            Text(verbatim: "aimasho")
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .offset(x: 26, y: 503)
            if film {
                HStack(spacing: 2) {
                    ForEach([Theme.coral, accent, Color.mint], id: \.self) { color in
                        color.frame(width: 14, height: 9)
                    }
                }.offset(x: 288, y: 510)
            } else {
                HeartLine().frame(width: 96, height: 27).offset(x: 238, y: 496)
            }
        }
        .frame(width: 360, height: 540)
        .foregroundStyle(ink)
    }
}

private struct DiaryPagePrint: View {
    let title: String
    let date: String
    let heading: String
    let scene: DiaryScene
    let images: [Image]
    let times: [String]
    private let area = CGRect(x: 32, y: 88, width: 296, height: 244)

    private func snapshot(_ index: Int) -> some View {
        let solo = images.count == 1
        let second = index == 1
        let width = area.width * (solo ? 0.81 : 0.53)
        let height = (width - 10) / (solo ? 1.6 : 1)
        let x = area.minX + area.width * (solo ? 0.5 : second ? 0.7325 : 0.2675)
        let y = area.midY + (solo ? 0 : second ? 0.07 : -0.06) * (height + 31)
        return VStack(spacing: 0) {
            images[index].resizable().scaledToFill()
                .frame(width: width - 10, height: height).clipped()
            Text(verbatim: times[index])
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.teal)
                .frame(width: width - 22, height: 26, alignment: second ? .trailing : .leading)
        }
        .padding(.horizontal, 5).padding(.top, 5)
        .background(Color.white.shadow(.drop(color: .black.opacity(0.18), radius: 3, y: 3)))
        .overlay(alignment: .top) {
            PrintTape(color: second ? Theme.coral : Color.mint, width: 78)
                .rotationEffect(.degrees(second ? 2 : -7)).offset(y: -7)
        }
        .rotationEffect(.degrees(solo ? -3 : second ? 5.6 : -5))
        .position(x: x, y: y)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.99, green: 0.985, blue: 0.954)
            Path { path in
                for i in stride(from: 4, to: 450, by: 16) {
                    path.addRect(CGRect(x: CGFloat(i), y: 0, width: 0.46, height: 450))
                    path.addRect(CGRect(x: 0, y: CGFloat(i), width: 360, height: 0.46))
                }
            }.fill(Theme.teal.opacity(0.12))
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.teal).lineLimit(1).minimumScaleFactor(0.78)
                .frame(width: 186, alignment: .leading).offset(x: 32, y: 20)
            Text(verbatim: date.replacingOccurrences(of: "-", with: "."))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 0.19, green: 0.34, blue: 0.46)).offset(x: 253, y: 21)
            Text(verbatim: heading)
                .font(.system(size: 22, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.55)
                .frame(width: 296, height: 43, alignment: .leading).offset(x: 32, y: 39)
            ForEach(images.indices, id: \.self) { snapshot($0) }
            ForEach(scene.stickers.indices, id: \.self) { index in
                let sticker = scene.stickers[index]
                StickerImage(kind: sticker.kind)
                    .frame(width: 59, height: 59)
                    .rotationEffect(.degrees(-9))
                    .shadow(color: .black.opacity(0.18), radius: 1.6, y: 1.5)
                    .position(x: area.minX + sticker.x * area.width,
                              y: area.minY + sticker.y * area.height)
            }
            memo
            Text(verbatim: "aimasho")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .offset(x: 32, y: 418)
            HeartLine().frame(width: 57, height: 17).offset(x: 271, y: 415)
        }
        .frame(width: 360, height: 450).clipped()
        .foregroundStyle(Theme.ink)
    }

    private var memo: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for y in [19, 41, 63] {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: 292, y: y))
                }
            }.stroke(Theme.teal.opacity(0.45), style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))
            Text(verbatim: (scene.notes.last?.body ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "))
                .font(.system(size: 13, weight: .semibold)).lineSpacing(6)
                .lineLimit(3).minimumScaleFactor(0.85)
                .foregroundStyle(Color(red: 0.20, green: 0.33, blue: 0.44))
        }
        .frame(width: 292, height: 65, alignment: .topLeading)
        .rotationEffect(.degrees(-1)).offset(x: 34, y: 340)
    }
}

private struct PrintTape: View {
    let color: Color
    let width: CGFloat

    var body: some View {
        color.opacity(0.55).frame(width: width, height: 16)
            .overlay {
                HStack(spacing: 5) {
                    ForEach(0..<12, id: \.self) { _ in Color.white.opacity(0.36).frame(width: 2) }
                }
            }.clipped()
    }
}

private struct HeartLine: View {
    var body: some View {
        Path { p in
            p.move(to: .init(x: 2, y: 24))
            p.addCurve(to: .init(x: 85, y: 11), control1: .init(x: 32, y: 11), control2: .init(x: 77, y: 37))
            p.addCurve(to: .init(x: 76, y: 12), control1: .init(x: 91, y: -6), control2: .init(x: 73, y: 2))
            p.addCurve(to: .init(x: 96, y: 21), control1: .init(x: 56, y: -4), control2: .init(x: 59, y: 32))
        }
        .stroke(Theme.coral, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        .frame(width: 98, height: 27).aspectRatio(contentMode: .fit)
    }
}
