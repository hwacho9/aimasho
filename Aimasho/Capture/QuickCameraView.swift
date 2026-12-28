#if os(iOS)
@preconcurrency import AVFoundation
import Combine
import SwiftUI

struct QuickCameraView: View {
    let lang: Language
    var target: DiaryBook?
    let onShot: (PreparedPhoto, Date) -> Void
    let onLibrary: () -> Void
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var camera = CameraController()
    @State private var focus: CGPoint?
    @State private var review: (photo: PreparedPhoto, time: Date)?

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 18))
            VStack(spacing: 10) {
                bar
                if let target {
                    Label(target.title, systemImage: target.sharing == nil ? "book.closed" : "person.2.fill")
                        .font(.subheadline.bold()).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.teal, in: Capsule())
                        .accessibilityIdentifier(target.sharing == nil ? "camera.diary" : "camera.shared")
                }
                if camera.state == .ready || camera.state == .loading {
                    layout {
                        viewfinder(landscape: landscape)
                        controls(landscape: landscape)
                    }
                    .padding(.bottom, 10)
                } else {
                    fallback
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.ink.ignoresSafeArea())
        .buttonStyle(.plain)
        .foregroundStyle(Theme.paper)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(camera.busy)
        .accessibilityHidden(review != nil)
        .diaryScreen(.camera)
        .overlay {
            if let shot = review {
                PhotoCropEditor(lang: lang, mode: .camera, data: shot.photo.jpeg, crop: PhotoCrop(),
                                cancel: { review = nil; camera.retake() }) { crop in
                    let photo = try await Task.detached(priority: .userInitiated) {
                        try PhotoFiles.cropped(shot.photo, using: crop)
                    }.value
                    try Task.checkCancellation()
                    onShot(photo, shot.time)
                }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active, review == nil { camera.start() }
            else { camera.stop() }
        }
        .onChange(of: camera.state) { _, state in
            switch state {
            case .denied, .restricted: DiaryAnalytics.shared.action(.cameraAccessDenied)
            case .unavailable: DiaryAnalytics.shared.action(.cameraUnavailable)
            case .interrupted: DiaryAnalytics.shared.action(.cameraInterrupted)
            case .failed: DiaryAnalytics.shared.action(.cameraStartFailed)
            case .ready, .loading: break
            }
        }
        .onChange(of: camera.captureFailed) { _, failed in
            if failed { DiaryAnalytics.shared.action(.cameraCaptureFailed) }
        }
        .onDisappear { camera.stop() }
        .onReceive(events(AVCaptureSession.wasInterruptedNotification)) { _ in
            camera.interrupt(.interrupted)
        }
        .onReceive(events(AVCaptureSession.interruptionEndedNotification)) { _ in
            if scenePhase == .active, review == nil { camera.start() }
        }
        .onReceive(events(AVCaptureSession.runtimeErrorNotification)) { _ in
            if scenePhase == .active { camera.interrupt(.failed) }
        }
        .alert(lang("촬영하지 못했어요", "撮影できませんでした", "Couldn’t take the photo"), isPresented: $camera.captureFailed) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: {
            Text(lang("다시 찍거나 보관함에서 사진을 골라 주세요.", "もう一度撮るか、ライブラリから写真を選んでください。",
                      "Try again or choose a photo from your library."))
        }
    }

    private func events(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name, object: camera.engine.session).receive(on: DispatchQueue.main)
    }

    private var bar: some View {
        HStack {
            Button {
                DiaryAnalytics.shared.action(.cameraClose)
                onClose()
            } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel(lang("카메라 닫기", "カメラを閉じる", "Close camera"))
            .accessibilityIdentifier("camera.close")
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 8) {
                    Circle().fill(Theme.coral).frame(width: 8, height: 8)
                    Text(context.date.formatted(.verbatim("\(month: .twoDigits).\(day: .twoDigits)   \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                                          locale: lang.locale, timeZone: .current, calendar: .current)))
                    .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                }
            }
            Spacer()
            Button {
                DiaryAnalytics.shared.action(.cameraFlashToggle)
                camera.flash.toggle()
            } label: {
                Image(systemName: camera.flash ? "bolt.fill" : "bolt.slash.fill")
                    .foregroundStyle(camera.flash ? Theme.gold : Theme.paper)
                    .frame(width: 44, height: 44)
            }
            .opacity(camera.flashAvailable ? 1 : 0)
            .disabled(!camera.flashAvailable)
            .accessibilityLabel(lang("플래시", "フラッシュ", "Flash"))
            .accessibilityValue(camera.flash ? lang("켬", "オン", "On") : lang("끔", "オフ", "Off"))
            .accessibilityIdentifier("camera.flash")
        }
        .font(.system(size: 18, weight: .semibold))
        .disabled(camera.busy)
    }

    private func viewfinder(landscape: Bool) -> some View {
        ZStack {
            Color.black
            Viewfinder(camera: camera)
                .opacity(camera.state == .ready && scenePhase == .active ? 1 : 0)
            if camera.state == .loading {
                ProgressView().tint(Theme.paper)
            }
            if let focus {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(Theme.gold, lineWidth: 2)
                    .frame(width: 62, height: 62)
                    .shadow(radius: 2)
                    .position(focus)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(landscape ? 4.0 / 3 : 3.0 / 4, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { point in
            guard camera.state == .ready, !camera.busy else { return }
            DiaryAnalytics.shared.action(.cameraFocus)
            camera.focus(at: point)
            focus = point
        }
        .task(id: focus) {
            guard focus != nil else { return }
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            withAnimation(.easeOut(duration: 0.2)) { focus = nil }
        }
        .padding(6)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 7, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(landscape: Bool) -> some View {
        let row = landscape ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 20))
        return VStack(spacing: 9) {
            if !landscape {
                Text(lang("찍고 나서 원하는 크기로 자를 수 있어요", "撮影後にトリミングできます",
                          "You can crop the photo after you take it."))
                    .font(.subheadline.weight(.medium))
            }
            row {
                libraryButton
                Spacer(minLength: 0)
                Button {
                    DiaryAnalytics.shared.action(.cameraShutter)
                    camera.shoot {
                        DiaryAnalytics.shared.action(.cameraCaptured)
                        review = ($0, $1)
                    }
                } label: {
                    ZStack {
                        Circle().strokeBorder(Theme.paper, lineWidth: 3)
                        Circle().fill(Theme.coral).padding(7)
                        if camera.busy { ProgressView().tint(.white) }
                    }.frame(width: 74, height: 74).contentShape(Circle())
                }
                .accessibilityIdentifier("camera.shutter")
                .accessibilityLabel(lang("사진 찍기", "撮影する", "Take photo"))
                .disabled(camera.state != .ready || camera.busy)
                Spacer(minLength: 0)
                Button {
                    DiaryAnalytics.shared.action(.cameraFlip)
                    camera.flip()
                } label: {
                    Image(systemName: "camera.rotate.fill")
                        .frame(width: 52, height: 52).background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityIdentifier("camera.flip")
                .accessibilityLabel(lang("카메라 전환", "カメラを切り替え", "Switch camera"))
                .disabled(!camera.canFlip || camera.busy)
                .opacity(camera.canFlip ? 1 : 0.28)
            }
            .font(.title2)
            .frame(maxWidth: landscape ? 80 : 320, maxHeight: landscape ? 320 : 82)
        }
    }

    private var libraryButton: some View {
        Button {
            DiaryAnalytics.shared.action(.cameraLibrary)
            onLibrary()
        } label: {
            Image(systemName: "photo.stack")
                .frame(width: 52, height: 52).background(.white.opacity(0.12), in: Circle())
        }
        .disabled(camera.busy)
        .accessibilityIdentifier("camera.library")
        .accessibilityLabel(lang("보관함에서 선택", "ライブラリから選ぶ", "Choose from library"))
    }

    private var fallback: some View {
        ScrollView {
            VStack(spacing: 18) {
                StickerImage(kind: "camera").frame(width: 78, height: 78)
                Text(camera.state.message(lang)).font(.headline)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if camera.state == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button(lang("설정 열기", "設定を開く", "Open Settings")) {
                        DiaryAnalytics.shared.action(.cameraOpenSettings)
                        openURL(settings)
                    }
                    .buttonStyle(ActionPill())
                    .accessibilityIdentifier("camera.settings")
                } else if camera.state == .failed || camera.state == .interrupted {
                    Button(lang("다시 시도", "再試行", "Try again")) {
                        DiaryAnalytics.shared.action(.cameraRetry)
                        camera.start()
                    }
                    .buttonStyle(ActionPill())
                }
                Button {
                    DiaryAnalytics.shared.action(.cameraFallbackLibrary)
                    onLibrary()
                } label: {
                    Label(lang("보관함에서 선택", "ライブラリから選ぶ", "Choose from library"), systemImage: "photo.stack")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("camera.fallback.library")
            }
            .padding(15).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .disabled(camera.busy)
    }
}

private struct Viewfinder: UIViewRepresentable {
    let camera: CameraController

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.videoGravity = .resizeAspectFill
            layer.session = camera.engine.session
            camera.attach(layer)
        }
        return view
    }

    func updateUIView(_ uiView: Surface, context: Context) {}
}
#endif
