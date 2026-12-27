import SwiftUI

enum PaperStyle: String, CaseIterable {
    case classic, blossom, meadow, dusk

    func name(_ lang: Language) -> String {
        switch self {
        case .classic: lang("소다 모눈", "ソーダ方眼", "Soda grid")
        case .blossom: lang("벚꽃 줄노트", "桜の横罫", "Cherry lines")
        case .meadow: lang("풀잎 도트", "若葉ドット", "Meadow dots")
        case .dusk: lang("저녁별", "宵の星", "Evening stars")
        }
    }

    var binding: Color {
        switch self {
        case .classic: Theme.binding
        case .blossom: Color(red: 0.64, green: 0.29, blue: 0.36)
        case .meadow: Color(red: 0.23, green: 0.39, blue: 0.27)
        case .dusk: Color(red: 0.32, green: 0.25, blue: 0.49)
        }
    }

    var desk: Color {
        switch self {
        case .classic: Theme.linen
        case .blossom: Color(red: 0.97, green: 0.89, blue: 0.87)
        case .meadow: Color(red: 0.89, green: 0.92, blue: 0.81)
        case .dusk: Color(red: 0.89, green: 0.88, blue: 0.95)
        }
    }

    var page: Color {
        switch self {
        case .classic: Theme.paper
        case .blossom: Color(red: 1, green: 0.97, blue: 0.96)
        case .meadow: Color(red: 0.98, green: 0.99, blue: 0.93)
        case .dusk: Color(red: 0.97, green: 0.97, blue: 1)
        }
    }

    var tapeA: Color {
        switch self {
        case .classic: Color(red: 0.52, green: 0.81, blue: 0.72)
        case .blossom: Color(red: 0.96, green: 0.55, blue: 0.62)
        case .meadow: Color(red: 0.55, green: 0.75, blue: 0.36)
        case .dusk: Color(red: 0.62, green: 0.55, blue: 0.9)
        }
    }

    var tapeB: Color {
        switch self {
        case .classic: Color(red: 0.94, green: 0.56, blue: 0.45)
        case .blossom: Color(red: 0.97, green: 0.74, blue: 0.36)
        case .meadow: Color(red: 0.89, green: 0.68, blue: 0.34)
        case .dusk: Color(red: 0.49, green: 0.74, blue: 0.94)
        }
    }
}

extension DiaryBook {
    var paperStyle: PaperStyle { paperID.flatMap(PaperStyle.init(rawValue:)) ?? .classic }
}

struct PaperSurface: View {
    let style: PaperStyle

    var body: some View {
        ZStack {
            style.page
            if style == .classic {
                PaperTexture(grid: true)
            } else {
                Canvas { context, size in
                    let ink = style.binding
                    var marks = Path()
                    switch style {
                    case .classic: break
                    case .blossom:
                        for y in stride(from: 20, to: size.height, by: 24) {
                            marks.move(to: CGPoint(x: 0, y: y))
                            marks.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(marks, with: .color(ink.opacity(0.15)), lineWidth: 0.7)
                    case .meadow:
                        for y in stride(from: 9, to: size.height, by: 18) {
                            for x in stride(from: 9, to: size.width, by: 18) {
                                marks.addEllipse(in: CGRect(x: x, y: y, width: 1.9, height: 1.9))
                            }
                        }
                        context.fill(marks, with: .color(ink.opacity(0.22)))
                    case .dusk:
                        for (row, y) in stride(from: 13, to: size.height, by: 28).enumerated() {
                            for x in stride(from: row.isMultiple(of: 2) ? 14 : 42, to: size.width, by: 56) {
                                marks.move(to: CGPoint(x: x, y: y - 3))
                                marks.addLine(to: CGPoint(x: x, y: y + 3))
                                marks.move(to: CGPoint(x: x - 2, y: y))
                                marks.addLine(to: CGPoint(x: x + 2, y: y))
                            }
                        }
                        context.stroke(marks, with: .color(ink.opacity(0.17)), lineWidth: 0.85)
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
