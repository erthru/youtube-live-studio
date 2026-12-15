import Foundation
import Combine

struct StreamStats: Equatable {
    var bitrateKbps: Int = 0
    var fps: Int = 0
    var droppedFrames: Int = 0
    var uptimeSeconds: Int = 0
    var status: String = "Idle"
}

@MainActor
final class StreamingEngine: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var stats = StreamStats()
    @Published var lastError: String?

    // TODO: Implement real capture + encode + RTMPS ingest.
    // Recommended direction for this project (Apple Silicon, 1080p60):
    // AVFoundation capture -> VideoToolbox H.264 + AAC encode -> RTMPS mux/output.
    // A fallback option is an FFmpeg-based pipeline.
    func start(stream: LiveStreamInfo, settings: StreamSettings) async throws {
        guard !isRunning else { return }
        // Placeholder: mark running so the live room flow is testable before encoder is wired.
        isRunning = true
        stats = StreamStats(bitrateKbps: settings.videoBitrateKbps, fps: settings.fps, droppedFrames: 0, uptimeSeconds: 0, status: "Sending (placeholder)")
        _ = stream // will be used for RTMPS URL/key
    }

    func stop() async {
        isRunning = false
        stats.status = "Stopped"
    }
}
