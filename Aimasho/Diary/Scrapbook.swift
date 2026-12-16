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
            let single = photos.count == 1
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
                    let first = index == 0
                    PastedPhoto(lang: lang, photo: picture, first: first,
                                width: w * (single ? 0.8 : 0.525), height: min(h * 0.8, w * 0.52 + 31),
                                action: action)
                        .rotationEffect(.degrees(single ? -3 : first ? -5 : 5))
                        .position(x: w * (single ? 0.50 : first ? 0.266 : 0.735),
                                  y: h * (single ? 0.5 : first ? 0.445 : 0.55))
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
