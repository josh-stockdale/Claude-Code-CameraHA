import AVFoundation
import CoreImage
import UIKit

/// Manages the AVCaptureSession, delivers JPEG frames via `onFrame`, and handles
/// front/back switching (iOS) or multi-device selection (Mac Catalyst).
final class CameraManager: NSObject, ObservableObject, @unchecked Sendable {

    // MARK: - Published state

    @Published private(set) var isRunning = false
    @Published private(set) var isAuthorized = false
    @Published private(set) var authorizationDenied = false

#if !targetEnvironment(macCatalyst)
    @Published private(set) var currentPosition: AVCaptureDevice.Position = .back
#else
    @Published private(set) var availableDevices: [AVCaptureDevice] = []
    @Published var selectedDevice: AVCaptureDevice? {
        didSet {
            guard let device = selectedDevice,
                  device.uniqueID != currentInputDevice?.uniqueID else { return }
            sessionQueue.async { [weak self] in self?.reconfigureInput(device: device) }
        }
    }
    private var currentInputDevice: AVCaptureDevice?
#endif

    // MARK: - Public

    /// Called on a background queue with each new JPEG frame.
    var onFrame: ((Data) -> Void)?

    /// The capture session — used by `CameraPreviewView`.
    let session = AVCaptureSession()

    // MARK: - Private

    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.cameraha.session", qos: .userInitiated)
    private let frameQueue  = DispatchQueue(label: "com.cameraha.frames",  qos: .userInitiated)
    private let ciContext   = CIContext(options: [.useSoftwareRenderer: false])
    private var orientationAngle: Double = 90

    // MARK: - Lifecycle

    func start() {
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            await MainActor.run {
                isAuthorized = granted
                authorizationDenied = !granted
            }
            guard granted else { return }
            sessionQueue.async { [weak self] in self?.configureAndStart() }   // self captured weakly — safe
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
            DispatchQueue.main.async { self?.isRunning = false }
        }
    }

    func updateRotationAngle(_ angle: Double) {
        orientationAngle = angle
        sessionQueue.async { [weak self] in self?.applyRotationAngle() }
    }

    // MARK: - iOS: front/back switch

#if !targetEnvironment(macCatalyst)
    func switchCamera() {
        let next: AVCaptureDevice.Position = (currentPosition == .back) ? .front : .back
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.reconfigureInput(position: next)
            DispatchQueue.main.async { self.currentPosition = next }
        }
    }
#endif

    // MARK: - Session setup

    private func configureAndStart() {
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720

#if targetEnvironment(macCatalyst)
        let discovered = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        ).devices

        if let first = discovered.first {
            currentInputDevice = first
            addInput(device: first)
        }
#else
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            addInput(device: device)
        }
#endif

        // Configure video output
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }

        session.commitConfiguration()
        applyRotationAngle()
        session.startRunning()

        DispatchQueue.main.async { [weak self] in
            self?.isRunning = true
#if targetEnvironment(macCatalyst)
            self?.availableDevices = discovered
            // Set without re-triggering reconfiguration (uniqueID matches currentInputDevice)
            self?.selectedDevice = discovered.first
#endif
        }
    }

    // MARK: - Input management

    private func addInput(device: AVCaptureDevice) {
        session.inputs.forEach { session.removeInput($0) }
        guard let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
    }

#if !targetEnvironment(macCatalyst)
    private func reconfigureInput(position: AVCaptureDevice.Position) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else { return }
        session.beginConfiguration()
        addInput(device: device)
        session.commitConfiguration()
        applyRotationAngle()
    }
#else
    private func reconfigureInput(device: AVCaptureDevice) {
        currentInputDevice = device
        session.beginConfiguration()
        addInput(device: device)
        session.commitConfiguration()
        applyRotationAngle()
    }
#endif

    private func applyRotationAngle() {
        guard let connection = videoOutput.connection(with: .video),
              connection.isVideoRotationAngleSupported(orientationAngle) else { return }
        connection.videoRotationAngle = orientationAngle

#if !targetEnvironment(macCatalyst)
        // Explicitly disable mirroring on the capture output so streamed JPEG frames
        // are never left/right flipped regardless of which camera is active.
        if connection.isVideoMirroringSupported {
            connection.isVideoMirrored = false
        }
#endif
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.75) else { return }
        onFrame?(jpegData)
    }
}
