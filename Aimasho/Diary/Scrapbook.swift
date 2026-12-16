import SwiftUI

struct PaperTexture: View {
    var grid = false

    var body: some View {
        Canvas { context, size in
            let pitch: CGFloat = grid ? 22 : 7
            var marks = Path()
            for x in stride(from: 0, to: size.width, by: pitch) {
                if grid {
                    marks.move(to: CGPoint(x: x, y: 0))
                    marks.addLine(to: CGPoint(x: x, y: size.height))
                } else {
                    for y in stride(from: 0, to: size.height, by: pitch) {
                        marks.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                    }
                }
            }
            if grid {
                for y in stride(from: 0, to: size.height, by: pitch) {
                    marks.move(to: CGPoint(x: 0, y: y))
                    marks.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(marks, with: .color(Theme.teal.opacity(0.073)), lineWidth: 0.7)
            } else {
                context.fill(marks, with: .color(Theme.teal.opacity(0.12)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct BindingRings: View {
    var body: some View {
        GeometryReader { geo in
            ForEach(0..<9, id: \.self) { i in
                ZStack(alignment: .trailing) {
                    Circle().fill(Color(red: 0.35, green: 0.31, blue: 0.26))
                        .frame(width: 12, height: 12).offset(x: 3)
                    Capsule().fill(LinearGradient(
                        colors: [Color(white: 0.38), Color(white: 0.96), Color(white: 0.76), Color(white: 0.38)],
                        startPoint: .top, endPoint: .bottom))
                        .frame(width: 29, height: 7).shadow(color: .black.opacity(0.25), radius: 1, y: 2)
                }
                .position(x: 5, y: 29 + CGFloat(i) * (geo.size.height - 58) / 8)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct DiaryPaperKey: EnvironmentKey {
    static let defaultValue = PaperStyle.classic
}

extension EnvironmentValues {
    var diaryPaper: PaperStyle {
        get { self[DiaryPaperKey.self] }
        set { self[DiaryPaperKey.self] = newValue }
    }
}

struct Tape: View {
    @Environment(\.diaryPaper) private var paper
    let left: Bool

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(left ? paper.tapeA : paper.tapeB))
            var path = Path()
            for x in stride(from: -size.height, to: size.width, by: 6) {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x + (left ? 0 : size.height), y: size.height))
            }
            context.stroke(path, with: .color(.white.opacity(0.44)), lineWidth: 1.8)
        }.clipped().opacity(0.67).rotationEffect(.degrees(left ? -8 : 3))
            .allowsHitTesting(false)
    }
}

/// The editor and the printed page use the same card centers, rotations and order.
struct ScrapbookSlot {
    let width: CGFloat
    let height: CGFloat
    let x: CGFloat
    let y: CGFloat
    let angle: Double
    let left: Bool

    init(index: Int, count: Int, in area: CGRect) {
        if count <= 2 {
            let solo = count == 1
            left = index == 0
            width = area.width * (solo ? 0.8 : 0.525)
            height = min(area.height * 0.8, area.width * 0.52 + 31)
            x = area.minX + area.width * (solo ? 0.50 : left ? 0.266 : 0.735)
            y = area.minY + area.height * (solo ? 0.50 : left ? 0.445 : 0.55)
            angle = solo ? -3 : left ? -5 : 5
        } else {
            // Three frames give the first shot a panorama. Four keep the same two rows.
            let panorama = count == 3 && index == 0
            let bottom = index >= count - 2
            left = panorama || (count - index).isMultiple(of: 2)
            width = area.width * (panorama ? 0.87 : 0.485)
            height = area.height * 0.44
            x = area.minX + area.width * (panorama ? 0.5 : left ? 0.25 : 0.75)
            y = area.minY + area.height * ((bottom ? 0.76 : 0.25) + (panorama ? 0 : left ? -0.01 : 0.01))
            angle = panorama ? -1.5 : bottom ? (left ? 2 : -2.8) : (left ? -3 : 2.2)
        }
    }
}

private struct PastedPhoto: View {
    let lang: Language
    let photo: DiaryPhoto
    let first: Bool
    let width: CGFloat
    let height: CGFloat
    let action: (DiaryAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button { action(.photo(photo.id)) } label: {
                (PhotoFiles.image(photo.source) ?? Image(systemName: "photo"))
                    .resizable().scaledToFill().frame(width: width - 11, height: height - 41)
                    .clipped().contentShape(Rectangle())
            }
            .accessibilityLabel(lang.name(photo.person) + " " + photo.time)
            .accessibilityIdentifier("diary.photo." + photo.time)
            HStack(spacing: 4) {
                if !first { Spacer(minLength: 0) }
                if width >= 128 { AvatarView(person: photo.person, size: 18) }
                Text(lang.name(photo.person)).font(.system(size: 12, weight: .bold))
                Text(photo.time).font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.muted).fixedSize()
                if first { Spacer(minLength: 0) }
            }
            .lineLimit(1).padding(.horizontal, 3).frame(height: 29)
        }
        .padding(5.5)
        .frame(width: width, height: height)
        .background(.white, in: RoundedRectangle(cornerRadius: 2))
        .shadow(color: .black.opacity(0.17), radius: 3.5, y: 3)
        .overlay(alignment: .top) {
            Tape(left: first).frame(width: width * 0.48, height: 17)
                .offset(x: -width * 0.05, y: -7)
        }
        .overlay(alignment: .topTrailing) {
            Button { action(.pick(photo.id)) } label: {
                Image(systemName: photo.isPick ? "star.fill" : "star")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(photo.isPick ? Color.orange : Theme.muted)
                    .frame(width: 30, height: 30)
                    .background(Theme.paper, in: Circle()).shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(lang.name(photo.person) + " " + (photo.isPick ? lang("별표 떼기", "星を外す") : lang("별표 붙이기", "星をつける")))
            .accessibilityAddTraits(photo.isPick ? .isSelected : [])
            .accessibilityIdentifier("diary.star." + photo.time)
            .padding(3)
        }
    }
}

private struct MovableSticker: View {
    let item: DiarySticker
    let lang: Language
    let size: CGSize
    let editing: Bool
    let action: (DiaryAction) -> Void
    @GestureState private var drag: CGSize = .zero

    private func moved(_ delta: CGSize) -> DiarySticker {
        var next = item
        next.move(x: item.x + delta.width / max(1, size.width),
                  y: item.y + delta.height / max(1, size.height))
        return next
    }

    var body: some View {
        let staged = moved(drag)
        let name = DiarySticker.label(for: item.kind, lang: lang)
        StickerImage(kind: item.kind)
            .frame(width: size.width * 0.205, height: size.width * 0.205)
            .rotationEffect(.degrees(-10))
            .scaleEffect(drag == .zero ? 1 : 1.08)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in action(.move(moved(value.translation))) })
            .accessibilityLabel(name)
            .accessibilityAction(named: lang("떼기", "はがす")) { action(.unstick(item.id)) }
            .overlay(alignment: .topTrailing) {
                if editing {
                    Button { action(.unstick(item.id)) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Theme.ink)
                            .font(.system(size: 23)).frame(width: 37, height: 37)
                    }.accessibilityLabel(name + lang(" 떼기", "をはがす")).offset(x: 9, y: -10)
                }
            }
            .position(x: staged.x * size.width, y: staged.y * size.height)
    }
}

struct PhotoSpread: View {
    let lang: Language
    let photos: [DiaryPhoto]
    let stickers: [DiarySticker]
    let editing: Bool
    let action: (DiaryAction) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if photos.isEmpty {
                    Button { action(.add) } label: {
                        VStack(spacing: 11) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 32, weight: .light))
                            Text(lang("사진을 한 장 또는 여러 장 골라보세요", "写真を一枚でも、何枚でも"))
                                .font(.subheadline).multilineTextAlignment(.center)
                        }
                        .padding().frame(width: w * 0.91, height: h * 0.75)
                        .background(.white.opacity(0.6)).foregroundStyle(Theme.teal)
                        .overlay(RoundedRectangle(cornerRadius: 13)
                            .stroke(Theme.muted.opacity(0.5), style: StrokeStyle(dash: [4, 4])))
                    }
                }
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, picture in
                    let slot = ScrapbookSlot(index: index, count: photos.count, in: CGRect(origin: .zero, size: geo.size))
                    PastedPhoto(lang: lang, photo: picture, first: slot.left,
                                width: slot.width, height: slot.height, action: action)
                        .rotationEffect(.degrees(slot.angle))
                        .position(x: slot.x, y: slot.y)
                }
                ForEach(stickers) { item in
                    MovableSticker(item: item, lang: lang, size: geo.size, editing: editing, action: action)
                        .allowsHitTesting(editing)
                        .accessibilityHidden(!editing)
                }
            }
            .frame(width: w, height: h)
        }
        .buttonStyle(.plain).foregroundStyle(Theme.ink)
    }
}

extension DiaryNote {
    /// Unplaced notes, including those written in older diaries, start along the paper edges.
    func placement(at index: Int) -> CGPoint {
        if let x, let y { return CGPoint(x: x, y: y) }
        let slots = [CGPoint(x: 0.50, y: 1), CGPoint(x: 0.02, y: 0.24), CGPoint(x: 0.98, y: 0.49),
                     CGPoint(x: 0.02, y: 0.78), CGPoint(x: 0.96, y: 0.10), CGPoint(x: 0.02, y: 0.57)]
        let slot = slots[index % slots.count]
        // Stagger additional stacks so an older note still has an edge to grab.
        let inset = CGFloat(index / slots.count % 6) * 0.055
        return CGPoint(x: slot.x + (slot.x < 0.5 ? inset : -inset),
                       y: slot.y + (slot.y < 0.5 ? inset : -inset))
    }
}

/// The same layer renders on the page and in the optional export. Prints omit authors.
struct ScrapbookNotes: View {
    let notes: [DiaryNote]
    var lang: Language = .system
    var shared = false
    var page = 0
    var action: ((DiaryAction) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    MovableNote(note: note, index: index, lang: lang, page: page, size: proxy.size,
                                editable: !shared || note.person == 0, action: action)
                }
            }
        }
    }
}

/// The coordinate is a fraction of the available travel, so even long notes stay on
/// the page after rotation, a font change or a differently sized print.
private struct NotePlacement: Layout {
    let point: CGPoint

    static func travel(in area: CGSize, note: CGSize) -> CGSize {
        CGSize(width: max(0, area.width - note.width - 8), height: max(0, area.height - note.height - 8))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let limit = ProposedViewSize(width: min(260, bounds.width * 0.68), height: bounds.height * 0.52)
        let travel = Self.travel(in: bounds.size, note: card.sizeThatFits(limit))
        card.place(at: CGPoint(x: bounds.minX + 4 + travel.width * point.x,
                               y: bounds.minY + 4 + travel.height * point.y), anchor: .topLeading, proposal: limit)
    }
}

private struct MovableNote: View {
    let note: DiaryNote
    let index: Int
    let lang: Language
    let page: Int
    let size: CGSize
    let editable: Bool
    let action: ((DiaryAction) -> Void)?
    @State private var measured: CGSize = .zero
    @GestureState private var drag: CGSize = .zero

    private func moved(_ delta: CGSize) -> CGPoint {
        let initial = note.placement(at: index)
        let travel = NotePlacement.travel(in: size, note: measured)
        return CGPoint(x: min(1, max(0, initial.x + delta.width / max(1, travel.width))),
                       y: min(1, max(0, initial.y + delta.height / max(1, travel.height))))
    }

    private func save(_ delta: CGSize) {
        guard editable, let action else { return }
        var next = note
        let point = moved(delta)
        next.move(x: point.x, y: point.y, page: page)
        action(.moveNote(next))
    }

    private var paper: some View {
        HStack(alignment: .center, spacing: 6) {
            if action != nil { AvatarView(person: note.person, size: 21) }
            Text(verbatim: note.body)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                .lineLimit(5).minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 3))
        .shadow(color: Theme.ink.opacity(0.19), radius: drag == .zero ? 2 : 5, y: drag == .zero ? 2 : 5)
        .overlay(alignment: .topLeading) {
            Tape(left: index.isMultiple(of: 2)).frame(width: 32, height: 10).offset(x: 5, y: -5)
        }
        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -2 : 2))
        .contentShape(Rectangle())
    }

    var body: some View {
        let point = moved(drag)
        NotePlacement(point: point) {
            if let action {
                let button = Button { action(editable ? .editNote(note.id) : .note) } label: { paper }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("diary.note." + note.id.uuidString)
                    .accessibilityLabel(lang.name(note.person) + " " + note.body)
                if editable {
                    button
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
                        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation }
                            .onEnded { value in save(value.translation) })
                        .accessibilityHint(lang("눌러서 수정하거나 끌어서 옮겨요", "タップで編集、ドラッグで移動"))
                        .accessibilityValue("\(Int(point.x * 100))%, \(Int(point.y * 100))%")
                        .accessibilityAction(named: lang("왼쪽으로", "左へ")) { save(CGSize(width: -24, height: 0)) }
                        .accessibilityAction(named: lang("오른쪽으로", "右へ")) { save(CGSize(width: 24, height: 0)) }
                        .accessibilityAction(named: lang("위로", "上へ")) { save(CGSize(width: 0, height: -24)) }
                        .accessibilityAction(named: lang("아래로", "下へ")) { save(CGSize(width: 0, height: 24)) }
                } else {
                    button
                }
            } else {
                paper
            }
        }
        .zIndex(drag == .zero ? 0 : 1)
    }
}
