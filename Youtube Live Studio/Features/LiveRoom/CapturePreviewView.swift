import SwiftUI
import AVFoundation
import AppKit

struct CapturePreviewView: NSViewRepresentable {
    let session: AVCaptureSession
    let rotation: RotationOption
    let flipHorizontal: Bool
    let flipVertical: Bool

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.previewLayer.session = session
        view.apply(rotation: rotation, flipH: flipHorizontal, flipV: flipVertical)
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {
        if nsView.previewLayer.session !== session {
            nsView.previewLayer.session = session
        }
        nsView.apply(rotation: rotation, flipH: flipHorizontal, flipV: flipVertical)
    }
}

final class PreviewNSView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspect
        previewLayer.frame = bounds
        previewLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }

    func apply(rotation: RotationOption, flipH: Bool, flipV: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Prefer connection rotation for correct sizing (no crop), fallback to transform.
        if let connection = previewLayer.connection {
            let angle = CGFloat(rotation.rawValue)
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
                previewLayer.transform = CATransform3DIdentity
            } else {
                var t = CATransform3DIdentity
                switch rotation {
                case .deg0: break
                case .deg90: t = CATransform3DRotate(t, CGFloat.pi / 2, 0, 0, 1)
                case .deg180: t = CATransform3DRotate(t, CGFloat.pi, 0, 0, 1)
                case .deg270: t = CATransform3DRotate(t, -CGFloat.pi / 2, 0, 0, 1)
                }
                previewLayer.transform = t
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = flipH
            }
        } else {
            var t = CATransform3DIdentity
            switch rotation {
            case .deg0: break
            case .deg90: t = CATransform3DRotate(t, CGFloat.pi / 2, 0, 0, 1)
            case .deg180: t = CATransform3DRotate(t, CGFloat.pi, 0, 0, 1)
            case .deg270: t = CATransform3DRotate(t, -CGFloat.pi / 2, 0, 0, 1)
            }
            t = CATransform3DScale(t, flipH ? -1 : 1, 1, 1)
            previewLayer.transform = t
        }

        // Vertical flip is applied via transform on layer when mirroring not enough.
        // (connection mirroring handles horizontal; vertical flip we handle by scaling)
        if flipV {
            previewLayer.transform = CATransform3DConcat(previewLayer.transform, CATransform3DMakeScale(1, -1, 1))
        }

        CATransaction.commit()
    }
}
