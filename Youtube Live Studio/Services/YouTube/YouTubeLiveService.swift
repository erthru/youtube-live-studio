import Foundation
import Combine

struct YouTubeChannelInfo: Equatable {
    let id: String
    let title: String
}

@MainActor
final class YouTubeLiveService: ObservableObject {
    @Published private(set) var channel: YouTubeChannelInfo?
    @Published private(set) var currentBroadcast: LiveBroadcast?
    @Published private(set) var currentStream: LiveStreamInfo?

    // TODO: Use Google OAuth access token + YouTube Data API v3:
    // - liveBroadcasts.insert / list / transition
    // - liveStreams.insert / list
    // - liveBroadcasts.bind
    //
    // The flow for "new broadcast every start":
    // 1) create liveStream (get RTMPS ingestUrl + streamName/key)
    // 2) create liveBroadcast
    // 3) bind broadcast to stream
    // 4) start local encoder to ingest URL
    // 5) transition broadcast: testing -> live
    // 6) on stop: transition complete and stop encoder

    func loadChannel() async throws {
        // Placeholder until API wiring is added.
        channel = YouTubeChannelInfo(id: "channel-placeholder", title: "Your YouTube Channel")
    }

    func createBroadcast(draft: BroadcastDraft) async throws {
        // Placeholder: create local objects so the UI can be built.
        let broadcast = LiveBroadcast(
            id: UUID().uuidString,
            title: draft.title.isEmpty ? "Untitled live stream" : draft.title,
            description: draft.description,
            privacy: draft.privacy,
            status: "ready"
        )
        let stream = LiveStreamInfo(
            id: UUID().uuidString,
            ingestUrl: "rtmps://a.rtmps.youtube.com/live2",
            streamName: "stream-key-from-api"
        )
        currentBroadcast = broadcast
        currentStream = stream
    }

    func goLive() async throws {
        guard var b = currentBroadcast else { return }
        b.status = "live"
        currentBroadcast = b
    }

    func endBroadcast() async throws {
        guard var b = currentBroadcast else { return }
        b.status = "complete"
        currentBroadcast = b
    }

    func clearCurrent() {
        currentBroadcast = nil
        currentStream = nil
    }
}
