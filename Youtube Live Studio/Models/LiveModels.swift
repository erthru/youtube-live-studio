import Foundation
import CoreGraphics

enum BroadcastPrivacy: String, CaseIterable, Identifiable {
    case private_ = "private"
    case unlisted = "unlisted"
    case public_ = "public"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .private_: return "Private"
        case .unlisted: return "Unlisted"
        case .public_: return "Public"
        }
    }

    var apiValue: String { rawValue }
}

enum BroadcastLatency: String, CaseIterable, Identifiable {
    case normal
    case low
    case ultraLow

    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .low: return "Low"
        case .ultraLow: return "Ultra low"
        }
    }
}

enum LayoutMode: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: String { rawValue }

    var label: String {
        switch self {
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        }
    }

    var aspectLabel: String {
        switch self {
        case .horizontal: return "16:9"
        case .vertical: return "9:16"
        }
    }
}

enum RotationOption: Int, CaseIterable, Identifiable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    var id: Int { rawValue }
    var label: String { "\(rawValue)°" }
}

struct ResolutionOption: Identifiable, Equatable, Hashable {
    let width: Int
    let height: Int
    var id: String { "\(width)x\(height)" }
    var label: String { "\(width)x\(height)" }

    static let horizontal: [ResolutionOption] = [
        .init(width: 1920, height: 1080),
        .init(width: 1280, height: 720),
        .init(width: 854, height: 480)
    ]

    static let vertical: [ResolutionOption] = [
        .init(width: 1080, height: 1920),
        .init(width: 720, height: 1280),
        .init(width: 480, height: 854)
    ]
}

struct BroadcastDraft {
    var title: String = ""
    var description: String = ""
    var privacy: BroadcastPrivacy = .private_
    var latency: BroadcastLatency = .normal
}

struct LiveBroadcast: Identifiable, Equatable {
    let id: String
    var title: String
    var description: String
    var privacy: BroadcastPrivacy
    var status: String
}

struct LiveStreamInfo: Equatable {
    let id: String
    let ingestUrl: String
    let streamName: String

    var rtmpsUrl: String {
        if ingestUrl.hasSuffix("/") { return ingestUrl + streamName }
        return ingestUrl + "/" + streamName
    }
}

enum StreamPhase: String, Equatable {
    case idle = "Idle"
    case creating = "Creating broadcast"
    case ready = "Ready"
    case starting = "Starting"
    case testing = "Testing"
    case live = "Live"
    case stopping = "Stopping"
    case ended = "Ended"
    case error = "Error"
}

struct StreamSettings: Equatable {
    var videoDeviceID: String?
    var audioDeviceID: String?
    var layout: LayoutMode = .horizontal
    var width: Int = 1920
    var height: Int = 1080
    var fps: Int = 60
    var videoBitrateKbps: Int = 6000
    var audioBitrateKbps: Int = 160
    var rotation: RotationOption = .deg0
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false

    // UI source transform (applied to preview and ffmpeg output)
    // Crop is normalized to the source frame (before rotation): 0...1
    var cropCenterX: Double = 0.5
    var cropCenterY: Double = 0.5
    var cropWidth: Double = 1.0
    var cropHeight: Double = 1.0
    // Scale/position after crop+rotation, in output-canvas space
    var scale: Double = 1.0
    var offsetX: Double = 0.0
    var offsetY: Double = 0.0

    var aspectRatio: CGFloat { CGFloat(width) / CGFloat(max(1, height)) }
    var resolutionLabel: String { "\(width)x\(height)" }

    mutating func applyLayout(_ layout: LayoutMode) {
        self.layout = layout
        let options = layout == .horizontal ? ResolutionOption.horizontal : ResolutionOption.vertical
        if !options.contains(where: { $0.width == width && $0.height == height }) {
            let first = options[0]
            width = first.width
            height = first.height
        }
    }

    mutating func resetTransform() {
        cropCenterX = 0.5; cropCenterY = 0.5; cropWidth = 1.0; cropHeight = 1.0
        scale = 1.0; offsetX = 0.0; offsetY = 0.0
    }
}
