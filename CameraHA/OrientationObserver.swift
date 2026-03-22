import UIKit

/// Tracks device orientation and publishes the corresponding video rotation angle (degrees).
/// On Mac Catalyst the angle is fixed at 90° — Mac FaceTime cameras report their sensor in
/// portrait axis, so a 90° clockwise rotation is needed to produce landscape output.
final class OrientationObserver: ObservableObject {
    /// Rotation angle in degrees clockwise, suitable for `AVCaptureConnection.videoRotationAngle`.
    @Published private(set) var videoRotationAngle: Double = 90

    private var notificationToken: NSObjectProtocol?

    init() {
#if !targetEnvironment(macCatalyst)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        notificationToken = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.update()
        }
        update()
#else
        videoRotationAngle = 90  // Mac: rotate 90° CW to convert portrait sensor axis → landscape
#endif
    }

    deinit {
#if !targetEnvironment(macCatalyst)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        if let token = notificationToken {
            NotificationCenter.default.removeObserver(token)
        }
#endif
    }

#if !targetEnvironment(macCatalyst)
    private func update() {
        let angle: Double
        switch UIDevice.current.orientation {
        case .portrait:           angle = 90
        case .portraitUpsideDown: angle = 270
        case .landscapeLeft:      angle = 0
        case .landscapeRight:     angle = 180
        default:                  return  // keep current angle for flat/unknown
        }
        videoRotationAngle = angle
    }
#endif
}
