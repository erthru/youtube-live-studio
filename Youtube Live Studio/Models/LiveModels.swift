import Foundation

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
        // YouTube RTMPS ingest is typically ingestUrl/streamName.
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
    var width: Int = 1920
    var height: Int = 1080
    var fps: Int = 60
    var videoBitrateKbps: Int = 6000
    var audioBitrateKbps: Int = 160
}
