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

    private let api = YouTubeAPI()

    func loadChannel(accessToken: String) async throws {
        channel = try await api.fetchMyChannel(accessToken: accessToken)
    }

    /// "New broadcast every start": create a fresh liveStream + liveBroadcast and bind them.
    func createBroadcast(draft: BroadcastDraft, accessToken: String) async throws {
        let stream = try await api.createLiveStream(title: draft.title, accessToken: accessToken)
        let broadcast = try await api.createLiveBroadcast(draft: draft, accessToken: accessToken)
        let bound = try await api.bindBroadcast(broadcastID: broadcast.id, streamID: stream.id, accessToken: accessToken)
        currentBroadcast = bound
        currentStream = stream
    }

    func transitionToLive(accessToken: String) async throws {
        guard let b = currentBroadcast else { return }
        // YouTube requires the broadcast to be in "testing" (ingest started) before going live.
        // We attempt testing first, then live. If testing isn't possible yet, surface the error.
        do {
            _ = try await api.transitionBroadcast(id: b.id, status: "testing", accessToken: accessToken)
        } catch {
            // If already testing or transition not applicable, continue to try live.
            // Keep the error only if live also fails.
        }
        let live = try await api.transitionBroadcast(id: b.id, status: "live", accessToken: accessToken)
        currentBroadcast = live
    }

    func endBroadcast(accessToken: String) async throws {
        guard let b = currentBroadcast else { return }
        let ended = try await api.transitionBroadcast(id: b.id, status: "complete", accessToken: accessToken)
        currentBroadcast = ended
    }

    func clearCurrent() {
        currentBroadcast = nil
        currentStream = nil
    }
}
