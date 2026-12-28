import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct PrintedPNG {
    let data: Data
    let image: CGImage
    let filename: String
}

/// Story selection lasts for the current export. Editing a print never edits the diary.
struct StorySelection: Equatable {
    static let limit = 4
    private(set) var ids: Set<UUID>

    init(book: DiaryBook) {
        let ordered = book.photos.sorted { $0.timelineMinute < $1.timelineMinute }
        let stars = ordered.filter(\.isPick)
        let pool = stars.isEmpty ? ordered : stars
        if pool.count <= Self.limit {
            ids = Set(pool.map(\.id))
        } else {
            // Include both ends of the diary, even when most photos were taken early.
            ids = Set((0..<Self.limit).map { pool[$0 * (pool.count - 1) / (Self.limit - 1)].id })
        }
    }

    /// Use time distance so bursts at the start of a walk do not crowd out the middle.
    mutating func chooseThreeMoments(in book: DiaryBook) {
        let ordered = book.photos.sorted { $0.timelineMinute < $1.timelineMinute }
        guard ordered.count >= 3, let first = ordered.first, let last = ordered.last else { return }
        let interior = ordered.dropFirst().dropLast()
        let target = first.timelineMinute + last.timelineMinute
        let middle = interior.min { a, b in
            abs(2 * a.timelineMinute - target) < abs(2 * b.timelineMinute - target)
        }
        if let middle { ids = [first.id, middle.id, last.id] }
    }

    mutating func toggle(_ id: UUID) {
        if ids.remove(id) == nil, ids.count < Self.limit { ids.insert(id) }
    }

    func pictures(in book: DiaryBook) -> [DiaryPhoto] {
        book.photos.filter { ids.contains($0.id) }.sorted { $0.timelineMinute < $1.timelineMinute }
    }
}

/// Only the fields intended for the print are drawn. Neither EXIF nor participant names are appended.
struct PrintRecipe: Equatable {
    enum Frame: CaseIterable { case paper, film, grid }
    private struct PrintedNote: Equatable {
        let body: String
        let x: Double?
        let y: Double?

        init(_ note: DiaryNote) {
            body = note.body
            x = note.x
            y = note.y
        }

        var label: DiaryNote { DiaryNote(person: 0, body: body, x: x, y: y) }
    }

    private enum Layout: Equatable {
        case story(Frame, String)
        case page(PaperStyle, String, [DiarySticker], [PrintedNote])

        var capacity: Int {
            switch self {
            case .story: StorySelection.limit
            case .page: DiaryBook.photosPerPage
            }
        }
    }

    private let title: String
    private let date: String
    private let endDate: String?
    private let sources: [String]
    let times: [String]
    private let layout: Layout

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func recap(book: DiaryBook, frame: Frame, selection: StorySelection? = nil,
                      includeTitle: Bool = false, includeNote: Bool = false) -> PrintRecipe {
        let chosen = (selection ?? StorySelection(book: book)).pictures(in: book)
        let caption = includeNote ? chosen.last.flatMap { book.scene(at: $0.hourKey).notes.last?.body } : nil
        let dates = chosen.map { day(book.day(for: $0.hourKey)) }
        let start = dates.first ?? day(book.startDay)
        let end = dates.last == start ? nil : dates.last
        let times = zip(chosen, dates).map { photo, date in
            guard let end else { return photo.time }
            let stamp = end.prefix(4) == start.prefix(4) ? String(date.suffix(5)) : date
            return stamp.replacingOccurrences(of: "-", with: ".") + " " + photo.time
        }
        return PrintRecipe(title: includeTitle ? book.title : "", date: start, endDate: end,
                           sources: chosen.map(\.source), times: times,
                           layout: .story(frame, caption ?? ""))
    }

    static func page(lang: Language, book: DiaryBook, hour: Int, page: Int = 0,
                     includeTitle: Bool = false, includeNote: Bool = false) -> PrintRecipe {
        let scene = book.scene(at: hour)
        let photos = book.pagePhotos(at: hour, page: page)
        let notes = includeNote ? book.pageNotes(at: hour, page: page).map(PrintedNote.init) : []
        let heading = includeTitle && !scene.title.isEmpty ? scene.title : lang("이 순간", "この瞬間", "This moment")
        return PrintRecipe(title: includeTitle ? book.title : "", date: day(book.day(for: hour)), endDate: nil,
                           sources: photos.map(\.source), times: photos.map(\.time),
                           layout: .page(book.paperStyle, heading, scene.stickers, notes))
    }

    @MainActor
    func render() async -> PrintedPNG? {
        guard (1...layout.capacity).contains(sources.count), !Task.isCancelled else { return nil }
        let images = sources.compactMap { PhotoFiles.raster($0) }
        guard images.count == sources.count else { return nil }
        let renderer = ImageRenderer(content: printView(images)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .medium))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.cgImage, !Task.isCancelled else { return nil }
        let suffix: String = switch layout {
        case .story: "recap"
        case .page: times[0].replacingOccurrences(of: ":", with: "")
        }
        let span = date + (endDate.map { "_" + $0 } ?? "")
        return await Self.encode(image, filename: "\(Brand.name)-\(span)-\(suffix)")
    }

    // Compress the final raster off the main actor. Share and save use the same bytes as the preview.
    private static func encode(_ image: CGImage, filename: String) async -> PrintedPNG? {
        guard !Task.isCancelled else { return nil }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { return nil }
        return PrintedPNG(data: bytes as Data, image: image, filename: filename)
    }

    @MainActor @ViewBuilder
    private func printView(_ images: [CGImage]) -> some View {
        switch layout {
        case let .page(style, heading, stickers, notes):
            DiaryPagePrint(style: style, title: title, date: date, heading: heading, stickers: stickers,
                           notes: notes.map(\.label), images: images, times: times)
                .environment(\.diaryPaper, style)
        case let .story(frame, note):
            RecapPrint(title: title, date: date, endDate: endDate, frame: frame, images: images, times: times, note: note)
        }
    }
}

// Fixed point sizes keep typography, frames and timestamps aligned at 3× output.
private struct RecapPrint: View {
    let title: String
    let date: String
    let endDate: String?
    let frame: PrintRecipe.Frame
    let images: [CGImage]
    let times: [String]
    let note: String

    private var film: Bool { frame == .film }
    private var ink: Color { film ? Color(red: 1, green: 0.98, blue: 0.94) : Theme.ink }
    private var accent: Color {
        switch frame {
        case .film: Color(red: 1, green: 0.69, blue: 0.32)
        case .paper: Theme.coral
        case .grid: Theme.teal
        }
    }

    private var stock: some View {
        ZStack {
            switch frame {
            case .film:
                Color(red: 0.12, green: 0.13, blue: 0.14)
                Path { path in
                    for x in [6, 344] {
                        for y in stride(from: 11, through: 623, by: 17) {
                            path.addRoundedRect(in: CGRect(x: x, y: y, width: 10, height: 6),
                                                cornerSize: CGSize(width: 1.5, height: 1.5))
                        }
                    }
                }.fill(Color(red: 0.94, green: 0.90, blue: 0.84))
            case .paper:
                Color(red: 1, green: 0.98, blue: 0.92)
                Path { path in
                    for i in stride(from: 0, to: 640, by: 18) {
                        path.addRect(CGRect(x: i, y: 0, width: 9, height: 640))
                        path.addRect(CGRect(x: 0, y: i, width: 360, height: 9))
                    }
                }.fill(Theme.coral.opacity(0.09))
            case .grid:
                Color(red: 0.89, green: 0.96, blue: 0.95)
                PaperTexture(grid: true)
                Rectangle().fill(Theme.coral.opacity(0.34)).frame(width: 0.8).offset(x: -164)
            }
        }.clipped()
    }

    private var header: some View {
        let span = date + (endDate.map { " – " + $0 } ?? "")
        let label = endDate == nil ? "A DAY IN FRAMES" : "DAYS IN FRAMES"
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title.isEmpty ? label : span.replacingOccurrences(of: "-", with: " · "))
                    .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.72)
                Text(verbatim: title.isEmpty ? span.replacingOccurrences(of: "-", with: ".") : title)
                    .font(.system(size: 25, weight: .black, design: .rounded))
                    .tracking(-0.6).minimumScaleFactor(0.52).lineLimit(title.isEmpty ? 1 : 2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if film {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill").font(.system(size: 13))
                    Text(verbatim: "0\(images.count)").font(.system(size: 22, weight: .bold, design: .monospaced))
                }.foregroundStyle(accent)
            } else {
                StickerImage(kind: frame == .paper ? "cherry" : "camera")
                    .frame(width: 59, height: 59).rotationEffect(.degrees(9))
            }
        }.frame(width: 304, height: 66).position(x: 180, y: 47)
    }

    private func slot(_ i: Int) -> CGRect {
        let pair = images.count == 4 || (images.count == 3 && i > 0)
        let right = pair && (i + images.count) % 2 == 1
        let bottom = i >= (images.count == 4 ? 2 : 1)
        let height: CGFloat = note.isEmpty ? 468 : 440
        let row = (height - 12) / 2
        return CGRect(x: right ? 186 : 26, y: bottom ? 92 + row + 12 : 92,
                      width: pair ? 148 : 308, height: images.count == 1 ? height : row)
    }

    private func framed(_ i: Int) -> some View {
        let rect = slot(i)
        let pad: CGFloat = film ? 0 : 6
        let photo = FittedPhoto(images[i], width: rect.width - 2 * pad,
                                height: rect.height - pad - 24, minimumWidth: 112)
        let angle = (i.isMultiple(of: 2) ? -1.0 : 1) * (rect.width > 200 ? 1.2 : 2.3)
        return VStack(spacing: 0) {
            photo
            HStack(spacing: 3) {
                Text(verbatim: times[i])
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(film ? accent : Theme.teal)
                Spacer(minLength: 0)
                if endDate == nil || photo.size.width >= 160 {
                    Text(verbatim: film ? "▶ 0\(i + 1)A" : "0\(i + 1)")
                        .foregroundStyle(film ? ink : accent)
                }
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(0.7)
            .padding(.horizontal, 5).frame(width: photo.size.width, height: 24)
        }
        .padding(.horizontal, pad).padding(.top, pad)
        .background(film ? Color.clear : .white)
        .overlay(alignment: .top) {
            if !film {
                Tape(left: i.isMultiple(of: 2)).frame(width: 62, height: 16).offset(y: -6)
            }
        }
        .shadow(color: .black.opacity(film ? 0 : 0.17), radius: 3.2, y: 2)
        .rotationEffect(.degrees(frame == .paper ? angle : 0))
        .position(x: rect.midX, y: rect.midY)
    }

    private var footer: some View {
        VStack(spacing: 9) {
            if !note.isEmpty {
                Text(verbatim: note.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.82)
                    .frame(width: 304, height: 34, alignment: .leading)
            }
            HStack {
                Text(verbatim: Brand.name)
                    .font(.system(size: 17, weight: .heavy, design: .rounded)).tracking(-0.8)
                Spacer()
                if film {
                    HStack(spacing: 2) {
                        ForEach([Theme.coral, accent, Color.mint], id: \.self) { color in
                            color.frame(width: 14, height: 9)
                        }
                    }
                } else {
                    HeartLine()
                }
            }.frame(width: 304, height: 27)
        }.position(x: 180, y: note.isEmpty ? 598 : 576)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            stock
            header
            ForEach(images.indices, id: \.self) { framed($0) }
            footer
        }
        .frame(width: 360, height: 640).clipped()
        .foregroundStyle(ink)
    }
}

private struct DiaryPagePrint: View {
    let style: PaperStyle
    let title: String
    let date: String
    let heading: String
    let stickers: [DiarySticker]
    let notes: [DiaryNote]
    let images: [CGImage]
    let times: [String]
    private var noteSpace: CGFloat { notes.isEmpty ? 0 : 42 }
    private var area: CGRect {
        CGRect(x: 32, y: 88, width: 296, height: images.count <= 2 ? 231 : 310 - noteSpace)
    }

    private func snapshot(_ index: Int) -> some View {
        let slot = ScrapbookSlot(index: index, count: images.count, in: area)
        let photo = FittedPhoto(images[index], width: slot.width - 10, height: slot.height - 31, minimumWidth: 56)
        return VStack(spacing: 0) {
            photo
            Text(verbatim: times[index])
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.teal)
                .frame(width: photo.size.width - 12, height: 26, alignment: slot.left ? .leading : .trailing)
        }
        .padding(.horizontal, 5).padding(.top, 5)
        .background(Color.white.shadow(.drop(color: .black.opacity(0.18), radius: 3, y: 3)))
        .overlay(alignment: .top) {
            Tape(left: slot.left).frame(width: (photo.size.width + 10) * 0.48, height: 16).offset(y: -7)
        }
        .rotationEffect(.degrees(slot.angle))
        .position(x: slot.x, y: slot.y)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PaperSurface(style: style)
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.teal).lineLimit(1).minimumScaleFactor(0.78)
                .frame(width: 186, alignment: .leading).offset(x: 32, y: 20)
            Text(verbatim: date.replacingOccurrences(of: "-", with: "."))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(style.binding).offset(x: 253, y: 21)
            Text(verbatim: heading)
                .font(.system(size: 22, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.55)
                .frame(width: 296, height: 43, alignment: .leading).offset(x: 32, y: 39)
            ForEach(images.indices, id: \.self) { snapshot($0) }
            ForEach(stickers.indices, id: \.self) { index in
                let sticker = stickers[index]
                StickerImage(kind: sticker.kind)
                    .frame(width: 59, height: 59)
                    .rotationEffect(.degrees(-9))
                    .shadow(color: .black.opacity(0.18), radius: 1.6, y: 1.5)
                    .position(x: area.minX + sticker.x * area.width,
                              y: area.minY + sticker.y * area.height)
            }
            if images.count <= 2 { ruledPaper }
            if !notes.isEmpty {
                ScrapbookNotes(notes: notes)
                    .frame(width: area.width, height: area.height + noteSpace)
                    .position(x: area.midX, y: area.midY + noteSpace / 2)
            }
            Text(verbatim: Brand.name)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .offset(x: 32, y: 418)
            HeartLine().frame(width: 57, height: 17).offset(x: 271, y: 415)
        }
        .frame(width: 360, height: 450).clipped()
        .foregroundStyle(Theme.ink)
    }

    private var ruledPaper: some View {
        Path { path in
            for y in [19, 41, 63] {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: 292, y: y))
            }
        }
        .stroke(style.binding.opacity(0.45), style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))
        .frame(width: 292, height: 65, alignment: .topLeading)
        .rotationEffect(.degrees(-1)).offset(x: 34, y: 340)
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
