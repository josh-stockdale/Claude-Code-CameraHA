import SwiftUI
import AVFoundation
import UIKit

/// A SwiftUI view that displays a live camera preview using AVCaptureVideoPreviewLayer.
/// Works on both iOS and Mac Catalyst (UIKit-based on both platforms).
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    /// Rotation angle (degrees CW) to apply to the preview layer.
    let rotationAngle: Double
    /// When true the preview is horizontally flipped (selfie/mirror view for front camera).
    let isMirrored: Bool

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        guard let conn = uiView.previewLayer.connection else { return }

        if conn.isVideoRotationAngleSupported(rotationAngle) {
            conn.videoRotationAngle = rotationAngle
        }

        if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = isMirrored
        }
    }
}

/// A UIView whose backing layer is an AVCaptureVideoPreviewLayer.
final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // swiftlint:disable:next force_cast
        layer as! AVCaptureVideoPreviewLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}
