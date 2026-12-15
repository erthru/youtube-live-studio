import Foundation

enum VideoTransform {
    static func ffmpegFilter(settings: StreamSettings, captureWidth: Int, captureHeight: Int) -> String {
        var filters: [String] = []

        // 1) User crop in source space (drag UI) - crop BEFORE rotation.
        let cropW = max(0.2, min(1.0, settings.cropWidth))
        let cropH = max(0.2, min(1.0, settings.cropHeight))
        let centerX = max(0.0, min(1.0, settings.cropCenterX))
        let centerY = max(0.0, min(1.0, settings.cropCenterY))

        if cropW < 0.999 || cropH < 0.999 || abs(centerX - 0.5) > 0.001 || abs(centerY - 0.5) > 0.001 {
            let cw = max(2, Int(Double(captureWidth) * cropW))
            let ch = max(2, Int(Double(captureHeight) * cropH))
            let maxX = max(0, captureWidth - cw)
            let maxY = max(0, captureHeight - ch)
            let x = max(0, min(maxX, Int((Double(captureWidth) * centerX) - Double(cw) / 2.0)))
            let y = max(0, min(maxY, Int((Double(captureHeight) * centerY) - Double(ch) / 2.0)))
            filters.append("crop=\(cw):\(ch):\(x):\(y)")
        }

        // 2) Rotation / flip
        switch settings.rotation {
        case .deg0: break
        case .deg90: filters.append("transpose=1")
        case .deg180: filters.append("transpose=1,transpose=1")
        case .deg270: filters.append("transpose=2")
        }
        if settings.flipHorizontal { filters.append("hflip") }
        if settings.flipVertical { filters.append("vflip") }

        // 3) User scale (zoom) after rotation, keep aspect, then pad to output canvas.
        let zoom = max(0.5, min(2.0, settings.scale))
        let outW = settings.width
        let outH = settings.height
        let scaledW = max(2, Int(Double(outW) * zoom))
        let scaledH = max(2, Int(Double(outH) * zoom))
        filters.append("scale=\(scaledW):\(scaledH):force_original_aspect_ratio=decrease")
        filters.append("pad=\(outW):\(outH):(ow-iw)/2+(ow*\(fmt(settings.offsetX))):(oh-ih)/2+(oh*\(fmt(settings.offsetY))):black")
        filters.append("format=yuv420p")

        return filters.joined(separator: ",")
    }

    private static func fmt(_ v: Double) -> String {
        String(format: "%.5f", v)
    }
}
