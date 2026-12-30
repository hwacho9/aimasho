import PhotosUI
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

struct LanguagePicker: View {
    let lang: Language
    let select: (Language) -> Void
    var compact = false

    var body: some View {
        Menu {
            ForEach(Language.allCases, id: \.self) { option in
                Button { select(option) } label: {
                    if option == lang {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
                .accessibilityIdentifier("language.\(option.rawValue)")
            }
        } label: {
            if compact {
                Label(lang.displayName, systemImage: "globe")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            } else {
                HStack {
                    Label(lang("언어", "言語", "Language"), systemImage: "globe")
                    Spacer()
                    Text(lang.displayName).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .contentShape(Rectangle())
            }
        }
        .accessibilityLabel(lang("언어", "言語", "Language"))
        .accessibilityValue(lang.displayName)
    }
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

private struct DiaryAvatarsKey: EnvironmentKey {
    static let defaultValue: [Int: DiaryAvatar] = [:]
}

extension EnvironmentValues {
    var diaryAvatars: [Int: DiaryAvatar] {
        get { self[DiaryAvatarsKey.self] }
        set { self[DiaryAvatarsKey.self] = newValue }
    }
}

struct DiaryAvatarImage: View {
    let avatar: DiaryAvatar?
    let size: CGFloat

    var body: some View {
        ZStack {
            Theme.linen
            if let asset = avatar?.preset, DiaryAvatar.presets.contains(asset) {
                Resources.artwork(asset).resizable().scaledToFit()
                    .padding(asset.hasPrefix("sticker-") ? size * 0.08 : 0)
            } else if let jpeg = avatar?.jpeg, let image = PhotoFiles.avatarRaster(jpeg) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(Theme.teal)
            }
        }
        .frame(width: size, height: size).clipShape(Circle())
    }
}

struct AvatarView: View {
    let person: Int
    var size: CGFloat = 30
    var name: String?
    @Environment(\.diaryAvatars) private var avatars

    var body: some View {
        Group {
            if let avatar = avatars[person] {
                DiaryAvatarImage(avatar: avatar, size: size)
            } else if person > 0 {
                let hue = (Double(person) * 0.618).truncatingRemainder(dividingBy: 1)
                let initial = (name ?? CompanionDirectory.nickname(person))?.first ?? "?"
                ZStack {
                    Circle().fill(Color(hue: hue, saturation: 0.25, brightness: 0.98))
                    Text(String(initial).uppercased())
                        .font(.system(size: size * 0.52, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            } else {
                DiaryAvatarImage(avatar: nil, size: size)
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
}

struct DiaryAvatarPicker: View {
    private struct SelectedPhoto: Identifiable {
        let id = UUID()
        let data: Data
    }

    let lang: Language
    @Binding var selection: DiaryAvatar?
    @Binding var loading: Bool
    @State private var item: PhotosPickerItem?
    @State private var editing: SelectedPhoto?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                DiaryAvatarImage(avatar: selection, size: 62)
                    .padding(3).background(.white, in: Circle())
                    .shadow(color: Theme.ink.opacity(0.12), radius: 3, y: 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(lang("내 아이콘", "自分のアイコン", "My profile picture"))
                    .accessibilityValue(selection.map { label($0.preset) } ?? lang("기본", "デフォルト", "Default"))
                    .accessibilityIdentifier("avatar.preview")
                VStack(alignment: .leading, spacing: 4) {
                    Text(lang("프로필 아이콘", "プロフィールアイコン", "Profile picture")).font(.headline)
                    Text(lang("같은 일기에 참여한 친구에게 보여요.", "一緒に日記を書いている友だちに表示されます。", "Friends in your shared diaries can see this."))
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: 0), count: 6), spacing: 4) {
                ForEach(DiaryAvatar.presets, id: \.self) { asset in
                    presetButton(asset)
                }
            }
            HStack(spacing: 14) {
                PhotosPicker(selection: $item, matching: .images, preferredItemEncoding: .current) {
                    HStack {
                        if loading { ProgressView().controlSize(.small) }
                        Label(lang("사진에서 선택", "写真から選ぶ", "Choose from library"), systemImage: "photo")
                    }
                    .padding(.horizontal, 13).frame(minHeight: 44)
                    .background(Theme.linen, in: Capsule())
                }
                .accessibilityIdentifier("avatar.photo")
                .simultaneousGesture(TapGesture().onEnded { DiaryAnalytics.shared.action(.avatarPickerOpen) })
                .onChange(of: item) { _, photo in
                    if photo != nil { DiaryAnalytics.shared.action(.avatarPhotoSelected) }
                }
                Spacer(minLength: 0)
                Button(lang("기본으로", "元に戻す", "Reset to default")) {
                    DiaryAnalytics.shared.action(.avatarReset)
                    selection = nil
                    failed = false
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("avatar.reset")
                .disabled(selection == nil)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.teal)
            if failed {
                Text(lang("사진을 불러오지 못했어요. 다시 선택해 주세요.", "写真を読み込めませんでした。もう一度選んでください。", "Couldn’t load the photo. Try choosing it again."))
                    .font(.footnote).foregroundStyle(Theme.coral)
                    .accessibilityIdentifier("avatar.error")
            }
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .task(id: item) {
            guard let item else { return }
            loading = true
            failed = false
            defer { loading = false; self.item = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                try Task.checkCancellation()
                editing = SelectedPhoto(data: data)
            } catch {
                failed = !Task.isCancelled
                if failed { DiaryAnalytics.shared.action(.avatarPhotoLoadFailed) }
            }
        }
        .sheet(item: $editing) { photo in
            PhotoCropEditor(lang: lang, mode: .profile, data: photo.data, crop: PhotoCrop(aspect: .square),
                            cancel: { editing = nil }) { crop in
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try PhotoFiles.avatarJPEG(photo.data, using: crop)
                }.value
                try Task.checkCancellation()
                selection = DiaryAvatar(jpeg: jpeg)
                editing = nil
            }
        }
    }

    private func presetButton(_ asset: String) -> some View {
        let selected = selection?.preset == asset
        return Button {
            if !selected { DiaryAnalytics.shared.action(.avatarPreset) }
            selection = DiaryAvatar(preset: asset)
            failed = false
        } label: {
            DiaryAvatarImage(avatar: DiaryAvatar(preset: asset), size: 36)
                .padding(4)
                .overlay {
                    if selected { Circle().strokeBorder(Theme.teal, lineWidth: 2) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 15))
                            .foregroundStyle(.white, Theme.teal).background(.white, in: Circle())
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label(asset))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("avatar.preset.\(asset)")
    }

    private func label(_ asset: String?) -> String {
        switch asset {
        case "avatar-0": return lang("빨간 옷", "赤い服", "Red shirt")
        case "avatar-1": return lang("흰 옷", "白い服", "White shirt")
        case "avatar-2": return lang("파란 옷", "青い服", "Blue shirt")
        case "avatar-3": return lang("노란 옷", "黄色い服", "Yellow shirt")
        case let asset?: return DiarySticker.label(for: String(asset.dropFirst("sticker-".count)), lang: lang)
        case nil: return lang("내 사진", "自分の写真", "My photo")
        }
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

struct DiaryHeading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(.title3, design: .rounded).weight(.heavy))
            .tracking(-0.55)
            .accessibilityAddTraits(.isHeader)
            .background(alignment: .bottom) {
                Rectangle().fill(Theme.gold.opacity(0.32)).frame(height: 8)
                    .rotationEffect(.degrees(-2))
            }
    }
}

struct Brand: View {
    nonisolated static let name = "DiaryRoll"

    var body: some View {
        HStack(spacing: 6) {
            Resources.artwork("diaryroll-mark").resizable()
                .frame(width: 29, height: 29)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .rotationEffect(.degrees(-8))
            Text(verbatim: Self.name)
                .font(.system(size: 21, weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.8)
                .tracking(-1.15).foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.name))
    }
}

extension View {
    func diarySettingsForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }

    func diarySheet() -> some View {
        #if os(macOS)
        frame(minWidth: 468, idealWidth: 510, maxWidth: 800, minHeight: 580, idealHeight: 720, maxHeight: 950)
        #else
        presentationDragIndicator(.visible)
        #endif
    }
}
