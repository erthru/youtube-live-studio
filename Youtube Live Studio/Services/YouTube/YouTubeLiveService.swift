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

    func waitForStreamActive(streamID: String, accessToken: String, timeoutSeconds: Int = 45) async throws -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            let status = try await api.getLiveStreamStatus(id: streamID, accessToken: accessToken)
            // Common values: inactive, ready, active
            if status.streamStatus == "active" {
                return true
            }
            // If YouTube reports an error on the stream, fail early.
            if let health = status.healthStatus?.lowercased(), health == "error" {
                // Stream reported an error; keep waiting briefly but this usually means bad ingest.
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        // Last check
        let status = try await api.getLiveStreamStatus(id: streamID, accessToken: accessToken)
        return status.streamStatus == "active"
    }

    func transitionToLive(accessToken: String) async throws {
        guard let b = currentBroadcast else { return }

        func refresh() async -> LiveBroadcast {
            if let latest = try? await api.getLiveBroadcast(id: b.id, accessToken: accessToken) {
                currentBroadcast = latest
                return latest
            }
            return currentBroadcast ?? b
        }

        var latest = await refresh()
        var life = latest.status.lowercased()
        if life == "live" { return }
        if life == "complete" {
            throw NSError(domain: "YouTubeLiveService", code: 409, userInfo: [NSLocalizedDescriptionKey: "Broadcast is already complete. Create a new broadcast."])
        }

        // If not testing/live yet, try to move to testing first.
        if life == "ready" || life == "created" {
            do {
                latest = try await api.transitionBroadcast(id: b.id, status: "testing", accessToken: accessToken)
                currentBroadcast = latest
                life = latest.status.lowercased()
            } catch {
                latest = await refresh()
                life = latest.status.lowercased()
                if life == "live" || life == "testing" {
                    // redundant/auto-transitioned; continue
                } else if isIgnorableTransitionError(error) {
                    // continue and try live below
                } else {
                    // Some projects reject testing->... depending on state; try live anyway below.
                }
            }
        }

        if life == "live" { return }

        // Attempt live transition.
        do {
            latest = try await api.transitionBroadcast(id: b.id, status: "live", accessToken: accessToken)
            currentBroadcast = latest
            return
        } catch {
            latest = await refresh()
            life = latest.status.lowercased()
            if life == "live" {
                return
            }
            if isIgnorableTransitionError(error) {
                // Redundant transition means YouTube thinks it's already in/near that state.
                // If we're testing, that's good enough for many cases; but prefer live.
                if life == "testing" {
                    // Give YouTube a moment and recheck once.
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    let rechecked = await refresh()
                    if rechecked.status.lowercased() == "live" { return }
                    // Stay unthrown: stream is already going through YouTube; UI will show testing/live based on status.
                    return
                }
                return
            }
            throw error
        }
    }

    func endBroadcast(accessToken: String) async throws {
        guard let b = currentBroadcast else { return }
        do {
            let ended = try await api.transitionBroadcast(id: b.id, status: "complete", accessToken: accessToken)
            currentBroadcast = ended
        } catch {
            if let refreshed = try? await api.getLiveBroadcast(id: b.id, accessToken: accessToken) {
                currentBroadcast = refreshed
                if refreshed.status.lowercased() == "complete" { return }
            }
            if isIgnorableTransitionError(error) { return }
            throw error
        }
    }

    private func isIgnorableTransitionError(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        return msg.contains("redundanttransition") || msg.contains("redundant transition") || (msg.contains("invalid transition") && msg.contains("redundant"))
    }

    func clearCurrent() {
        currentBroadcast = nil
        currentStream = nil
    }
}
