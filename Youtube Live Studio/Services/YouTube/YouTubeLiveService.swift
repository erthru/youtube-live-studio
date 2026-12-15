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
            if status.streamStatus == "active" {
                return true
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        let status = try await api.getLiveStreamStatus(id: streamID, accessToken: accessToken)
        return status.streamStatus == "active"
    }

    func getStreamStatus(streamID: String, accessToken: String) async throws -> String {
        let status = try await api.getLiveStreamStatus(id: streamID, accessToken: accessToken)
        return status.streamStatus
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

        // ready -> testing (requires active ingest)
        if life == "ready" || life == "created" {
            do {
                latest = try await api.transitionBroadcast(id: b.id, status: "testing", accessToken: accessToken)
                currentBroadcast = latest
                life = latest.status.lowercased()
            } catch {
                latest = await refresh()
                life = latest.status.lowercased()
                if life == "live" { return }
                if life == "testing" || life == "teststarting" {
                    // already transitioning
                } else if isIgnorableTransitionError(error) {
                    // continue
                } else {
                    throw NSError(domain: "YouTubeLiveService", code: 403, userInfo: [NSLocalizedDescriptionKey: "Could not move broadcast to testing (status: \(life)). \(error.localizedDescription)"])
                }
            }

            // wait for testing
            for _ in 0..<20 {
                latest = await refresh()
                life = latest.status.lowercased()
                if life == "testing" || life == "live" { break }
                if life == "teststarting" || life == "ready" {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                break
            }
        }

        latest = await refresh()
        life = latest.status.lowercased()
        if life == "live" { return }
        if life == "complete" {
            throw NSError(domain: "YouTubeLiveService", code: 409, userInfo: [NSLocalizedDescriptionKey: "Broadcast is already complete. Create a new broadcast."])
        }

        // testing -> live
        if life == "testing" || life == "teststarting" {
            // wait if still testStarting
            var waits = 0
            while life == "teststarting" && waits < 15 {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                latest = await refresh()
                life = latest.status.lowercased()
                waits += 1
            }

            if life == "live" { return }

            do {
                latest = try await api.transitionBroadcast(id: b.id, status: "live", accessToken: accessToken)
                currentBroadcast = latest
                life = latest.status.lowercased()
            } catch {
                latest = await refresh()
                life = latest.status.lowercased()
                if life == "live" { return }
                if isIgnorableTransitionError(error) {
                    // redundant/invalid but may already be live or starting
                    for _ in 0..<10 {
                        latest = await refresh()
                        life = latest.status.lowercased()
                        if life == "live" { return }
                        if life == "livestarting" { try await Task.sleep(nanoseconds: 1_000_000_000); continue }
                        break
                    }
                    if life == "live" || life == "livestarting" || life == "testing" { return }
                }
                throw error
            }

            // wait for live
            for _ in 0..<15 {
                latest = await refresh()
                life = latest.status.lowercased()
                if life == "live" { return }
                if life == "livestarting" {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                break
            }
            if life == "live" || life == "livestarting" { return }
        }

        // Last resort: if YouTube already made it live, accept; otherwise report status.
        latest = await refresh()
        life = latest.status.lowercased()
        if life == "live" || life == "livestarting" { return }
        throw NSError(domain: "YouTubeLiveService", code: 409, userInfo: [NSLocalizedDescriptionKey: "Cannot go live from broadcast status '\(life)'. Wait for ingest to be active and try again."])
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
        return msg.contains("redundanttransition") || msg.contains("redundant transition") || (msg.contains("invalidtransition") || msg.contains("invalid transition"))
    }

    func clearCurrent() {
        currentBroadcast = nil
        currentStream = nil
    }
}
