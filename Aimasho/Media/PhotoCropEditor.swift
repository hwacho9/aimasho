import SwiftUI

/// Keeps adjustments local until the user confirms. All paths use the same upright source and crop.
struct PhotoCropEditor: View {
    enum Mode { case profile, diary, camera }
    let lang: Language
    let mode: Mode
    let data: Data
    @State var crop: PhotoCrop
    let cancel: () -> Void
    let apply: (PhotoCrop) async throws -> Void

    @State private var image: CGImage?
    @State private var failed = false
    @State private var saving = false
    @State private var sliderStart: CGFloat?
    @GestureState private var movement = Movement()

    private struct Movement {
        var pan: CGSize = .zero
        var magnification: CGFloat = 1
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button(mode == .camera ? lang("다시 찍기", "撮り直す", "Retake") : lang("취소", "キャンセル", "Cancel")) {
                    if mode == .camera { DiaryAnalytics.shared.action(.cameraRetake) }
                    else { DiaryAnalytics.shared.action(.photoCropCancel) }
                    cancel()
                }
                .frame(minHeight: 44).accessibilityIdentifier("crop.cancel")
                Spacer()
                Text(mode == .profile ? lang("프로필 사진", "プロフィール写真", "Profile photo") : lang("사진 자르기", "トリミング", "Crop photo"))
                    .font(.headline)
                Spacer()
                Button {
                    DiaryAnalytics.shared.action(.photoCropApply)
                    saving = true
                } label: {
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        Text(mode == .camera ? lang("추가", "追加", "Add") : lang("완료", "完了", "Done")).bold()
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 42)
                .background(Theme.coral, in: Capsule()).foregroundStyle(.white)
                .disabled(image == nil).accessibilityIdentifier("crop.apply")
            }
            .font(.subheadline).buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.75)
            if let image {
                GeometryReader { proxy in
                    canvas(image, size: proxy.size)
                }
                controls(CGSize(width: image.width, height: image.height))
            } else {
                ZStack {
                    if failed {
                        Text(lang("사진을 불러오지 못했어요.", "写真を読み込めませんでした。", "Couldn’t load the photo."))
                    } else {
                        ProgressView().tint(.white)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .foregroundStyle(Theme.paper)
        .background(Theme.ink.ignoresSafeArea())
        .tint(Theme.gold)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .diaryScreen(.photoCrop)
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 500, minHeight: 480, idealHeight: 670)
        #endif
        .task {
            do {
                let source = try await Task.detached(priority: .userInitiated) { [data] in
                    try PhotoFiles.cropSource(data)
                }.value
                if !Task.isCancelled { image = source }
            } catch {
                guard !Task.isCancelled else { return }
                DiaryAnalytics.shared.action(.photoCropLoadFailed)
                failed = true
            }
        }
        .task(id: saving) {
            guard saving else { return }
            do {
                try await apply(crop)
                DiaryAnalytics.shared.action(.photoCropApplied)
            } catch {
                guard !Task.isCancelled else { return }
                DiaryAnalytics.shared.action(.photoCropApplyFailed)
                saving = false
                failed = true
            }
        }
    }

    private func controls(_ pixels: CGSize) -> some View {
        VStack(spacing: 8) {
            if failed {
                Text(lang("사진을 처리하지 못했어요. 다시 시도해 주세요.", "写真を処理できませんでした。もう一度お試しください。",
                          "Couldn’t process the photo. Try again."))
                    .foregroundStyle(Theme.gold)
            } else {
                Text(lang("사진을 움직이거나 두 손가락으로 확대해 보세요.", "写真をドラッグしたり、2本の指で拡大したりできます。",
                          "Drag to move the photo. Pinch to zoom."))
                    .foregroundStyle(Theme.paper.opacity(0.8))
            }
            if mode != .profile {
                HStack(spacing: 4) {
                    ForEach(PhotoCrop.Aspect.allCases, id: \.self) { aspect in
                        let chosen = crop.aspect == aspect
                        Button {
                            if !chosen { DiaryAnalytics.shared.action(.photoCropAspectChanged) }
                            crop.aspect = aspect
                            crop = crop.moved(in: pixels)
                        } label: {
                            Text(aspectLabel(aspect)).font(.subheadline.bold())
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(chosen ? Theme.paper : Color.clear, in: Capsule())
                                .foregroundStyle(chosen ? Theme.ink : Theme.paper)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("crop.\(aspect)")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(3).background(.black.opacity(0.22), in: Capsule())
            }
            HStack(spacing: 12) {
                Image(systemName: "minus.magnifyingglass")
                Slider(value: Binding(get: { crop.zoom }, set: { value in
                    crop = crop.moved(in: pixels, magnification: value / crop.zoom)
                }), in: 1...PhotoCrop.maxZoom, onEditingChanged: { editing in
                    if editing {
                        sliderStart = crop.zoom
                    } else {
                        if let sliderStart, crop.zoom != sliderStart { DiaryAnalytics.shared.action(.photoCropZoom) }
                        sliderStart = nil
                    }
                })
                .accessibilityLabel(lang("확대", "拡大", "Zoom"))
                .accessibilityIdentifier("crop.zoom")
                Image(systemName: "plus.magnifyingglass")
                Button {
                    DiaryAnalytics.shared.action(.photoCropReset)
                    crop = PhotoCrop(aspect: mode == .profile ? .square : .original)
                } label: {
                    Label(lang("초기화", "リセット", "Reset"), systemImage: "arrow.counterclockwise")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain).font(.subheadline.bold())
                .accessibilityIdentifier("crop.reset")
            }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
    }

    private func aspectLabel(_ aspect: PhotoCrop.Aspect) -> String {
        switch aspect {
        case .original: lang("원본 비율", "元の比率", "Original")
        case .square: "1:1"
        case .landscape: "4:3"
        case .portrait: "3:4"
        }
    }

    private func canvas(_ image: CGImage, size: CGSize) -> some View {
        let pixels = CGSize(width: image.width, height: image.height)
        let bounds = crop.rect(in: pixels)
        let scale = min(max(1, size.width - 24) / bounds.width, max(1, size.height - 24) / bounds.height)
        let frame = CGRect(x: (size.width - bounds.width * scale) / 2, y: (size.height - bounds.height * scale) / 2,
                           width: bounds.width * scale, height: bounds.height * scale)
        func adjusted(_ movement: Movement) -> PhotoCrop {
            let pan = CGSize(width: movement.pan.width / frame.width, height: movement.pan.height / frame.height)
            return crop.moved(in: pixels, by: pan, magnification: movement.magnification)
        }
        let selection = adjusted(movement).rect(in: pixels)
        let outline = mode == .profile ? Path(ellipseIn: frame) : Path(frame)
        let drag = DragGesture(minimumDistance: 0).simultaneously(with: MagnifyGesture())
            .updating($movement) { value, state, _ in
                state.pan = value.first?.translation ?? .zero
                state.magnification = value.second?.magnification ?? 1
            }
            .onEnded { value in
                let next = adjusted(Movement(pan: value.first?.translation ?? .zero,
                                             magnification: value.second?.magnification ?? 1))
                if next.zoom != crop.zoom { DiaryAnalytics.shared.action(.photoCropZoom) }
                else if next.rect(in: pixels) != crop.rect(in: pixels) { DiaryAnalytics.shared.action(.photoCropPan) }
                crop = next
            }
        return ZStack(alignment: .topLeading) {
            Color.black
            Image(decorative: image, scale: 1).resizable()
                .frame(width: pixels.width * frame.width / selection.width,
                       height: pixels.height * frame.height / selection.height)
                .offset(x: frame.minX - selection.minX * frame.width / selection.width,
                        y: frame.minY - selection.minY * frame.height / selection.height)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addPath(outline)
            }.fill(.black.opacity(0.65), style: FillStyle(eoFill: true))
            outline.stroke(.white, lineWidth: 1.5)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .gesture(drag)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lang("사진 위치", "写真の位置", "Photo position"))
        .accessibilityIdentifier("crop.canvas")
    }
}
