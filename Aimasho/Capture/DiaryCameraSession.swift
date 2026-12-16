#if os(iOS)
@preconcurrency import AVFoundation
import Foundation

/// Session configuration, start/stop and JPEG conversion stay off the main thread.
actor DiaryCameraSession {
    private let queue = DispatchSerialQueue(label: "app.aimasho.camera", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    // Only the preview layer and notification subscriptions need the session outside this actor.
    nonisolated let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var pending: StillRequest?

    enum Failure: Error { case unavailable, interrupted, capture }

    struct Lens {
        let device: AVCaptureDevice
        let hasFlash: Bool
        let canSwitch: Bool
    }

    func start(position: AVCaptureDevice.Position) throws -> Lens {
        guard let device = Self.camera(position) ?? AVCaptureDevice.default(for: .video) else {
            throw Failure.unavailable
        }
        if input?.device.uniqueID != device.uniqueID {
            try install(device)
        }
        if !session.isRunning { session.startRunning() }
        guard !session.isInterrupted else { throw Failure.interrupted }
        guard session.isRunning else { throw Failure.unavailable }
        return Lens(
            device: device,
            hasFlash: output.supportedFlashModes.contains(.on),
            canSwitch: Self.camera(device.position == .back ? .front : .back) != nil
        )
    }

    private static func camera(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    private func install(_ device: AVCaptureDevice) throws {
        let newInput = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        if let input { session.removeInput(input) }
        guard session.canAddInput(newInput) else {
            if let input, session.canAddInput(input) { session.addInput(input) }
            throw Failure.unavailable
        }
        session.addInput(newInput)
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else {
                session.removeInput(newInput)
                throw Failure.unavailable
            }
            session.addOutput(output)
        }
        input = newInput
    }

    func stop() {
        if session.isRunning || session.isInterrupted { session.stopRunning() }
    }

    func focus(at point: CGPoint) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusPointOfInterest = point
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposurePointOfInterest = point
            device.exposureMode = .continuousAutoExposure
        }
    }

    func shoot(angle: CGFloat, flash: Bool) async throws -> (PreparedPhoto, Date) {
        guard pending == nil, session.isRunning, !session.isInterrupted,
              let connection = output.connection(with: .video), connection.isActive else {
            throw Failure.capture
        }
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = input?.device.position == .front
        }
        let settings = AVCapturePhotoSettings()
        if flash, output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
        defer { pending = nil }
        let (data, takenAt): (Data, Date) = try await withCheckedThrowingContinuation { continuation in
            let request = StillRequest(continuation)
            pending = request
            output.capturePhoto(with: settings, delegate: request)
        }
        return (try PhotoFiles.prepare(data), takenAt)
    }
}

/// AVFoundation delivers the callbacks on one queue. Only the final callback
/// resumes the request, including when an error prevents image processing.
private final class StillRequest: NSObject, AVCapturePhotoCaptureDelegate {
    private let result: CheckedContinuation<(Data, Date), Error>
    private var takenAt = Date.now
    private var data: Data?

    init(_ result: CheckedContinuation<(Data, Date), Error>) { self.result = result }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor settings: AVCaptureResolvedPhotoSettings) {
        takenAt = Date.now
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error == nil { data = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let data, error == nil { result.resume(returning: (data, takenAt)) }
        else { result.resume(throwing: error ?? DiaryCameraSession.Failure.capture) }
    }
}
#endif
