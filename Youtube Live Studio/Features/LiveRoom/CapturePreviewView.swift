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
        layer?.masksToBounds = true
        previewLayer.videoGravity = .resizeAspect
        previewLayer.frame = bounds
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

        var base = CATransform3DIdentity
        if let connection = previewLayer.connection {
            let angle = CGFloat(rotation.rawValue)
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            } else {
                switch rotation {
                case .deg0: break
                case .deg90: base = CATransform3DRotate(base, CGFloat.pi / 2, 0, 0, 1)
                case .deg180: base = CATransform3DRotate(base, CGFloat.pi, 0, 0, 1)
                case .deg270: base = CATransform3DRotate(base, -CGFloat.pi / 2, 0, 0, 1)
                }
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = flipH
            } else {
                base = CATransform3DScale(base, flipH ? -1 : 1, 1, 1)
            }
        } else {
            switch rotation {
            case .deg0: break
            case .deg90: base = CATransform3DRotate(base, CGFloat.pi / 2, 0, 0, 1)
            case .deg180: base = CATransform3DRotate(base, CGFloat.pi, 0, 0, 1)
            case .deg270: base = CATransform3DRotate(base, -CGFloat.pi / 2, 0, 0, 1)
            }
            base = CATransform3DScale(base, flipH ? -1 : 1, 1, 1)
        }
        if flipV {
            base = CATransform3DScale(base, 1, -1, 1)
        }
        previewLayer.transform = base
        previewLayer.frame = bounds
        CATransaction.commit()
    }
}
