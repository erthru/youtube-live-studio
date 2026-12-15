import Foundation
import SwiftUI
import Combine

@MainActor
final class AppSession: ObservableObject {
    @Published var auth = AuthService()
    @Published var youtube = YouTubeLiveService()
    @Published var devices = DeviceManager()
    @Published var streaming = StreamingEngine()

    @Published var phase: StreamPhase = .idle
    @Published var settings = StreamSettings()
    @Published var showCreateBroadcast = false
    @Published var lastError: String?

    var isLive: Bool { phase == .live || phase == .testing || phase == .starting }
    var canStart: Bool { phase == .idle || phase == .ready || phase == .ended || phase == .error }

    func onSignedIn() async {
        do {
            try await youtube.loadChannel()
            await devices.refresh()
            // Per product decision: open live room and prompt to create a new broadcast.
            showCreateBroadcast = true
            phase = .idle
        } catch {
            lastError = error.localizedDescription
            phase = .error
        }
    }

    func createBroadcast(_ draft: BroadcastDraft) async {
        lastError = nil
        phase = .creating
        do {
            try await youtube.createBroadcast(draft: draft)
            phase = .ready
            showCreateBroadcast = false
        } catch {
            lastError = error.localizedDescription
            phase = .error
        }
    }

    func goLive() async {
        guard youtube.currentBroadcast != nil, youtube.currentStream != nil else {
            lastError = "Create a broadcast first."
            return
        }
        lastError = nil
        phase = .starting
        do {
            // Real implementation: start local encoder -> push RTMPS ingest -> transition broadcast to live.
            try await streaming.start(stream: youtube.currentStream!, settings: settings)
            try await youtube.goLive()
            phase = .live
        } catch {
            lastError = error.localizedDescription
            phase = .error
            await streaming.stop()
        }
    }

    func endStream() async {
        lastError = nil
        phase = .stopping
        do {
            try await youtube.endBroadcast()
        } catch {
            // Still stop local encoder even if API transition fails.
            lastError = error.localizedDescription
        }
        await streaming.stop()
        phase = .ended
    }

    func prepareNewBroadcast() {
        guard !isLive else { return }
        showCreateBroadcast = true
    }

    func signOut() {
        Task { await streaming.stop() }
        youtube.clearCurrent()
        auth.signOut()
        phase = .idle
        showCreateBroadcast = false
        lastError = nil
    }
}
