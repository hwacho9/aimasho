import SwiftUI

enum Theme {
    static let ink = Color(red: 0.13, green: 0.19, blue: 0.23)
    static let muted = Color(red: 0.36, green: 0.41, blue: 0.40)
    static let coral = Color(red: 0.87, green: 0.29, blue: 0.18)
    static let teal = Color(red: 0.13, green: 0.32, blue: 0.36)
    static let paper = Color(red: 0.99, green: 0.983, blue: 0.954)
    static let linen = Color(red: 0.885, green: 0.925, blue: 0.917)
    static let binding = Color(red: 0.18, green: 0.32, blue: 0.45)
    static let gold = Color(red: 1.0, green: 0.75, blue: 0.12)
}

enum Resources {
    static func url(_ basename: String, _ ext: String) -> URL? {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return bundle.url(forResource: basename, withExtension: ext, subdirectory: "Resources")
            ?? bundle.url(forResource: basename, withExtension: ext)
    }

    static func artwork(_ basename: String) -> Image {
        if let url = url(basename, "png") {
            #if os(iOS)
            if let value = UIImage(contentsOfFile: url.path) { return Image(uiImage: value) }
            #elseif os(macOS)
            if let value = NSImage(contentsOf: url) { return Image(nsImage: value) }
            #endif
        }
        return Image(systemName: "sparkle")
    }
}

struct AvatarView: View {
    let person: Int
    var size: CGFloat = 30
    var body: some View {
        Group {
            if person > 3 {
                let hue = (Double(person) * 0.618).truncatingRemainder(dividingBy: 1)
                let initial = CompanionDirectory.nickname(person)?.prefix(1) ?? "?"
                ZStack {
                    Circle().fill(Color(hue: hue, saturation: 0.25, brightness: 0.98))
                    Text(String(initial).uppercased())
                        .font(.system(size: size * 0.52, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            } else {
                Resources.artwork("avatar-\(person)").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
}

struct StickerImage: View {
    let kind: String
    var body: some View {
        Resources.artwork("sticker-\(kind)").resizable().scaledToFit()
            .shadow(color: .black.opacity(0.22), radius: 1.7, y: 2)
    }
}

struct ActionPill: ButtonStyle {
    var tint: Color = Theme.coral
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(.white).padding(.horizontal, 14).frame(minHeight: 44)
            .background(tint, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
    }
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("a").font(.custom("Georgia-BoldItalic", size: 25))
                .foregroundStyle(.white).padding(.bottom, 5)
                .frame(width: 29, height: 29)
                .background(Theme.coral, in: RoundedRectangle(cornerRadius: 9))
                .rotationEffect(.degrees(-8))
            Text("aimasho")
                .font(.system(size: 21, weight: .heavy, design: .rounded))
                .tracking(-1.15).foregroundStyle(Theme.ink)
        }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("aimasho")
    }
}

extension View {
    func diarySheet() -> some View {
        #if os(macOS)
        frame(minWidth: 468, idealWidth: 510, maxWidth: 800, minHeight: 580, idealHeight: 720, maxHeight: 950)
        #else
        presentationDragIndicator(.visible)
        #endif
    }
}
