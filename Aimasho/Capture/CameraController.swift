#if os(iOS)
@preconcurrency import AVFoundation
import Combine
import Foundation

@MainActor
final class CameraController: ObservableObject {
    enum State {
        case loading, ready, denied, restricted, unavailable, interrupted, failed

        func message(_ lang: Language) -> String {
            switch self {
            case .denied:
                lang("설정에서 카메라 접근을 허용해 주세요.", "設定でカメラへのアクセスを許可してください。",
                     "Allow camera access in Settings.")
            case .restricted:
                lang("이 기기에서 카메라 사용이 제한되어 있어요.", "この端末ではカメラの使用が制限されています。",
                     "Camera access is restricted on this device.")
            case .unavailable:
                lang("이 기기에서 쓸 수 있는 카메라가 없어요.", "この端末で使えるカメラがありません。",
                     "No camera is available on this device.")
            case .interrupted:
                lang("카메라를 잠시 사용할 수 없어요.", "一時的にカメラを使用できません。",
                     "The camera is temporarily unavailable.")
            case .failed:
                lang("카메라를 열지 못했어요.", "カメラを起動できませんでした。", "Couldn’t open the camera.")
            case .ready, .loading: ""
            }
        }
    }

    let engine = DiaryCameraSession()
    @Published private(set) var state = State.loading
    @Published private(set) var busy = false
    @Published var captureFailed = false
    @Published var flash = false
    private var lens: DiaryCameraSession.Lens?
    private weak var preview: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?
    private var loading: Task<Void, Never>?

    var canFlip: Bool { state == .ready && lens?.canSwitch == true }
    var flashAvailable: Bool { state == .ready && lens?.hasFlash == true }

    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        preview = layer
        alignCamera()
    }

    private func alignCamera() {
        guard let preview, let device = lens?.device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
        rotation = coordinator
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
            [weak self] _, _ in
            Task { @MainActor in
                guard let connection = self?.preview?.connection,
                      let angle = self?.rotation?.videoRotationAngleForHorizonLevelPreview,
                      connection.isVideoRotationAngleSupported(angle) else { return }
                connection.videoRotationAngle = angle
            }
        }
    }

    func start(_ position: AVCaptureDevice.Position? = nil) {
        loading?.cancel()
        state = .loading
        loading = Task {
            guard !Task.isCancelled else { return }
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil,
                      AVCaptureDevice.default(for: .video) != nil else { state = .unavailable; return }
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled else { return }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: break
            case .restricted: state = .restricted; return
            default: state = .denied; return
            }
            do {
                let selected = try await engine.start(position: position ?? lens?.device.position ?? .back)
                guard !Task.isCancelled else { return }
                lens = selected
                if !selected.hasFlash { flash = false }
                alignCamera()
                state = .ready
            } catch {
                guard !Task.isCancelled else { return }
                if case DiaryCameraSession.Failure.interrupted = error {
                    state = .interrupted
                } else {
                    state = .failed
                    await engine.stop()
                }
            }
        }
    }

    func interrupt(_ reason: State) {
        loading?.cancel()
        state = reason
        if reason == .failed { Task { await engine.stop() } }
    }

    func stop() {
        interrupt(.loading)
        observation = nil
        rotation = nil
        Task { await engine.stop() }
    }

    func flip() {
        guard canFlip, !busy else { return }
        flash = false
        start(lens?.device.position == .back ? .front : .back)
    }

    func focus(at point: CGPoint) {
        guard let preview else { return }
        let target = preview.captureDevicePointConverted(fromLayerPoint: point)
        Task { await engine.focus(at: target) }
    }

    func shoot(_ onShot: @escaping (PreparedPhoto, Date) -> Void) {
        guard !busy, state == .ready, let rotation else { return }
        busy = true
        let angle = rotation.videoRotationAngleForHorizonLevelCapture
        Task {
            do {
                let (photo, takenAt) = try await engine.shoot(angle: angle, flash: flash)
                // Keep the shutter locked until the photo is saved or the user asks for a retake.
                stop()
                onShot(photo, takenAt)
            } catch {
                busy = false
                captureFailed = true
            }
        }
    }

    func retake() {
        busy = false
        start()
    }
}
#endif
