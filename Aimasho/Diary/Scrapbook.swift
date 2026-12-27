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

/// Fit the paper to the saved crop. A narrow photo may need a little extra paper
/// for its caption, but the image itself must never be stretched or cropped again.
struct FittedPhoto: View {
    private let image: Image
    let size: CGSize

    init(_ pixels: CGImage?, width: CGFloat, height: CGFloat,
         minimumWidth: CGFloat = 0, minimumHeight: CGFloat = 0) {
        image = pixels.map { Image(decorative: $0, scale: 1) } ?? Image(systemName: "photo")
        let bounds = CGSize(width: max(1, width), height: max(1, height))
        guard let pixels else {
            size = bounds
            return
        }
        let w = CGFloat(pixels.width), h = CGFloat(pixels.height)
        let scale = min(bounds.width / w, bounds.height / h)
        size = CGSize(width: min(bounds.width, max(minimumWidth, w * scale)),
                      height: min(bounds.height, max(minimumHeight, h * scale)))
    }

    var body: some View {
        image.resizable().scaledToFit().frame(width: size.width, height: size.height)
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
            // Leave room for the tilt so a landscape shot can't cover its neighbor.
            width = area.width * (solo ? 0.8 : 0.44)
            height = area.height * (solo ? 0.88 : 0.8)
            x = area.minX + area.width * (solo ? 0.50 : left ? 0.266 : 0.735)
            y = area.minY + area.height * (solo ? 0.50 : left ? 0.445 : 0.55)
            angle = solo ? -3 : left ? -5 : 5
        } else {
            // With three photos the first gets the full row, whatever its aspect ratio.
            let panorama = count == 3 && index == 0
            let bottom = index >= count - 2
            left = panorama || (count - index).isMultiple(of: 2)
            width = area.width * (panorama ? 0.87 : 0.47)
            height = area.height * 0.44
            x = area.minX + area.width * (panorama ? 0.5 : left ? 0.25 : 0.75)
            y = area.minY + area.height * ((bottom ? 0.76 : 0.25) + (panorama ? 0 : left ? -0.01 : 0.01))
            angle = panorama ? -1.5 : bottom ? (left ? 2 : -2.8) : (left ? -3 : 2.2)
        }
    }
}

struct PhotoDrag {
    let id: UUID
    let translation: CGSize
    let target: UUID?
}

#if os(iOS)
typealias PhotoDragState = Binding<PhotoDrag?>

// Wait for a stationary hold before taking the touch away from the diary's scroll view.
private struct PhotoTouch: UIViewRepresentable {
    let tap: () -> Void
    let hold: (CGSize, CGPoint, Bool) -> Void
    let cancel: () -> Void

    final class Surface: UIView {
        var actions: PhotoTouch?
        private var start: CGPoint?

        @objc func tapped() { actions?.tap() }

        @objc func pressed(_ press: UILongPressGestureRecognizer) {
            // The card itself moves and rotates as it is lifted.
            let point = press.location(in: window)
            switch press.state {
            case .began: start = point
            case .changed, .ended: break
            default:
                start = nil
                actions?.cancel()
                return
            }
            guard let start else { return }
            let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
            actions?.hold(delta, point, press.state == .ended)
            if press.state == .ended { self.start = nil }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        let press = UILongPressGestureRecognizer(target: view, action: #selector(Surface.pressed(_:)))
        press.minimumPressDuration = 0.35
        let tap = UITapGestureRecognizer(target: view, action: #selector(Surface.tapped))
        tap.require(toFail: press)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { view.actions = self }
}
#else
typealias PhotoDragState = GestureState<PhotoDrag?>
#endif

private struct PastedPhoto: View {
    let lang: Language
    let book: DiaryBook
    let photo: DiaryPhoto
    let pagePhotos: [DiaryPhoto]
    let picture: FittedPhoto
    let area: CGRect
    let drag: PhotoDragState?
    let first: Bool
    let action: (DiaryAction) -> Void
    @State private var removing = false
    @State private var showingActions = false

    private var width: CGFloat { picture.size.width + 11 }
    private var author: String { book.participantName(photo.person, lang: lang) }

    @ViewBuilder private var photoActions: some View {
        if let position = pagePhotos.firstIndex(where: { $0.id == photo.id }) {
            if position > 0 {
                Button { action(.swapPhotos(photo.id, pagePhotos[position - 1].id)) } label: {
                    Label(lang("앞 사진과 자리 바꾸기", "前の写真と入れ替える", "Swap with previous photo"), systemImage: "arrow.backward")
                }
            }
            if position + 1 < pagePhotos.count {
                Button { action(.swapPhotos(photo.id, pagePhotos[position + 1].id)) } label: {
                    Label(lang("뒤 사진과 자리 바꾸기", "次の写真と入れ替える", "Swap with next photo"), systemImage: "arrow.forward")
                }
            }
        }
        if book.canEditPhoto(photo) {
            Button(role: .destructive) {
                DiaryAnalytics.shared.action(.photoDeleteRequest)
                removing = true
            } label: {
                Label(lang("사진 삭제", "写真を削除", "Delete photo"), systemImage: "trash")
            }
            .accessibilityIdentifier("diary.photo.delete")
        }
    }

    private func target(at point: CGPoint) -> UUID? {
        guard area.contains(point) else { return nil }
        for (index, other) in pagePhotos.enumerated() where other.id != photo.id {
            let slot = ScrapbookSlot(index: index, count: pagePhotos.count, in: area)
            let local = CGPoint(x: point.x - slot.x, y: point.y - slot.y)
                .applying(CGAffineTransform(rotationAngle: -slot.angle * .pi / 180))
            if abs(local.x) <= slot.width / 2, abs(local.y) <= slot.height / 2 { return other.id }
        }
        return nil
    }

    private func finishHold(_ delta: CGSize, at point: CGPoint?) {
        if hypot(delta.width, delta.height) < 10 {
            DiaryAnalytics.shared.action(.photoActionsOpen)
            showingActions = true
        } else if let point, let other = target(at: point) {
            action(.swapPhotos(photo.id, other))
        } else {
            DiaryAnalytics.shared.action(.photoDragMiss)
        }
    }

    #if os(iOS)
    private func photoTouch(_ drag: PhotoDragState) -> some View {
        func clearDrag() {
            if drag.wrappedValue?.id == photo.id { drag.wrappedValue = nil }
        }
        return GeometryReader { proxy in
            let window = proxy.frame(in: .global)
            let local = proxy.frame(in: .named(book.id))
            PhotoTouch(tap: { action(.photo(photo.id)) }, hold: { delta, point, ended in
                let location = CGPoint(x: point.x - window.minX + local.minX,
                                       y: point.y - window.minY + local.minY)
                if ended {
                    clearDrag()
                    finishHold(delta, at: location)
                } else {
                    drag.wrappedValue = PhotoDrag(id: photo.id, translation: delta, target: target(at: location))
                }
            }, cancel: clearDrag)
        }
        .onDisappear(perform: clearDrag)
    }
    #else
    private func photoGesture(_ drag: PhotoDragState) -> some Gesture {
        let hold = LongPressGesture(minimumDuration: 0.35, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(book.id)))
            .updating(drag) { value, state, _ in
                guard case .second(true, let movement) = value else { return }
                state = PhotoDrag(id: photo.id, translation: movement?.translation ?? .zero,
                                  target: movement.flatMap { target(at: $0.location) })
            }
        return hold.simultaneously(with: TapGesture()).onEnded { result in
            guard case .second(true, let movement)? = result.first else {
                if result.second != nil { action(.photo(photo.id)) }
                return
            }
            finishHold(movement?.translation ?? .zero, at: movement?.location)
        }
    }
    #endif

    @ViewBuilder private var imageButton: some View {
        let button = picture
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(author + " " + photo.time)
            .accessibilityIdentifier("diary.photo." + photo.time)
            .accessibilityAction { action(.photo(photo.id)) }
            .accessibilityActions { photoActions }
        if pagePhotos.count > 1, let drag {
            button
                .accessibilityHint(lang("길게 눌러 다른 사진 위로 끌면 자리가 바뀌어요", "長押ししてほかの写真に重ねると入れ替わります",
                                        "Touch and hold a photo, then drag it onto another to swap them."))
                #if os(iOS)
                .overlay { photoTouch(drag) }
                #else
                .gesture(photoGesture(drag))
                #endif
                .confirmationDialog(lang("사진을 길게 눌러 다른 사진 위로 끌어보세요", "写真を長押ししてほかの写真に重ねてください",
                                         "Touch and hold a photo, then drag it onto another."),
                                    isPresented: $showingActions, titleVisibility: .visible) {
                    photoActions
                    Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                        DiaryAnalytics.shared.action(.photoActionsCancel)
                    }
                }
        } else if drag != nil {
            button.onTapGesture { action(.photo(photo.id)) }.contextMenu { photoActions }
        } else {
            picture
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            imageButton
                .photoDeleteConfirmation(lang: lang, shared: book.sharing != nil, isPresented: $removing) {
                    action(.removePhoto(photo.id))
                }
            HStack(spacing: 4) {
                if !first { Spacer(minLength: 0) }
                if photo.place != nil {
                    Image(systemName: "mappin").font(.caption.bold()).foregroundStyle(Theme.teal)
                } else if width >= 128 { AvatarView(person: photo.person, size: 18, name: author) }
                Text(author).font(.system(size: 12, weight: .bold))
                Text(photo.time).font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.muted).fixedSize()
                if first { Spacer(minLength: 0) }
            }
            .lineLimit(1).padding(.horizontal, 3).frame(width: picture.size.width, height: 29)
        }
        .padding(5.5)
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
            .accessibilityLabel(author + " " + (photo.isPick ? lang("별표 떼기", "星を外す", "Remove star") : lang("별표 붙이기", "星をつける", "Add star")))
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
            .accessibilityAction(named: lang("떼기", "はがす", "Remove")) { action(.unstick(item.id)) }
            .overlay(alignment: .topTrailing) {
                if editing {
                    Button { action(.unstick(item.id)) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Theme.ink)
                            .font(.system(size: 23)).frame(width: 37, height: 37)
                    }.accessibilityLabel(lang("\(name) 떼기", "\(name)をはがす", "Remove \(name)")).offset(x: 9, y: -10)
                }
            }
            .position(x: staged.x * size.width, y: staged.y * size.height)
    }
}

struct PhotoSpread: View {
    let lang: Language
    let book: DiaryBook
    let photos: [DiaryPhoto]
    let stickers: [DiarySticker]
    let editing: Bool
    let preview: Bool
    // Static renders and neighboring sheets need just the pictures, without UIKit touch surfaces.
    let drag: PhotoDragState?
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
                            Text(lang("사진을 한 장 또는 여러 장 골라보세요", "写真を一枚でも、何枚でも", "Choose one or more photos"))
                                .font(.subheadline).multilineTextAlignment(.center)
                        }
                        .padding().frame(width: w * 0.91, height: h * 0.75)
                        .background(.white.opacity(0.6)).foregroundStyle(Theme.teal)
                        .overlay(RoundedRectangle(cornerRadius: 13)
                            .stroke(Theme.muted.opacity(0.5), style: StrokeStyle(dash: [4, 4])))
                    }
                }
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, picture in
                    let area = CGRect(origin: .zero, size: geo.size)
                    let slot = ScrapbookSlot(index: index, count: photos.count, in: area)
                    let fitted = FittedPhoto(PhotoFiles.raster(picture.source, preview: preview),
                                             width: slot.width - 11, height: slot.height - 40,
                                             minimumWidth: 88, minimumHeight: 44)
                    let lifted = drag?.wrappedValue?.id == picture.id
                    let highlighted = drag?.wrappedValue?.target == picture.id
                    PastedPhoto(lang: lang, book: book, photo: picture, pagePhotos: editing ? [] : photos,
                                picture: fitted, area: area, drag: drag, first: slot.left, action: action)
                        .overlay {
                            if highlighted {
                                RoundedRectangle(cornerRadius: 3).stroke(Theme.teal, lineWidth: 3).allowsHitTesting(false)
                            }
                        }
                        .rotationEffect(.degrees(lifted ? 0 : slot.angle))
                        .scaleEffect(lifted ? 1.05 : 1)
                        .shadow(color: .black.opacity(lifted ? 0.22 : 0), radius: 9, y: 6)
                        .opacity(lifted && drag?.wrappedValue?.target != nil ? 0.65 : 1)
                        .offset(lifted ? drag?.wrappedValue?.translation ?? .zero : .zero)
                        .position(x: slot.x, y: slot.y)
                        .zIndex(lifted ? 1 : 0)
                        .animation(.snappy(duration: 0.28), value: index)
                }
                ForEach(stickers) { item in
                    MovableSticker(item: item, lang: lang, size: geo.size, editing: editing, action: action)
                        .allowsHitTesting(editing)
                        .accessibilityHidden(!editing)
                }
            }
            .frame(width: w, height: h)
            .coordinateSpace(name: book.id)
            .onChange(of: drag?.wrappedValue != nil) { _, lifted in
                if lifted && !preview { DiaryAnalytics.shared.action(.photoLift) }
            }
            .sensoryFeedback(.selection, trigger: drag?.wrappedValue?.id) { _, id in id != nil }
            .sensoryFeedback(.selection, trigger: drag?.wrappedValue?.target) { _, id in id != nil }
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
    var book: DiaryBook?
    var page = 0
    var action: ((DiaryAction) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    MovableNote(note: note, author: book?.participantName(note.person, lang: lang),
                                index: index, lang: lang, page: page, size: proxy.size,
                                editable: book?.sharing == nil || note.person == 0, action: action)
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
    let author: String?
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
            if let author { AvatarView(person: note.person, size: 21, name: author) }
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
                    .accessibilityLabel([author, note.body].compactMap { $0 }.joined(separator: " "))
                if editable {
                    button
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
                        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation }
                            .onEnded { value in save(value.translation) })
                        .accessibilityHint(lang("눌러서 수정하거나 끌어서 옮겨요", "タップで編集、ドラッグで移動", "Tap to edit or drag to move"))
                        .accessibilityValue("\(Int(point.x * 100))%, \(Int(point.y * 100))%")
                        .accessibilityAction(named: lang("왼쪽으로", "左へ", "Move left")) { save(CGSize(width: -24, height: 0)) }
                        .accessibilityAction(named: lang("오른쪽으로", "右へ", "Move right")) { save(CGSize(width: 24, height: 0)) }
                        .accessibilityAction(named: lang("위로", "上へ", "Move up")) { save(CGSize(width: 0, height: -24)) }
                        .accessibilityAction(named: lang("아래로", "下へ", "Move down")) { save(CGSize(width: 0, height: 24)) }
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
