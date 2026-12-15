import Foundation
import SwiftUI
import Combine

@MainActor
final class AppSession: ObservableObject {
    @Published var auth = AuthService()
    @Published var youtube = YouTubeLiveService()
    @Published var devices = DeviceManager()
    @Published var streaming = StreamingEngine()
    @Published var preview = CapturePreviewManager()

    @Published var phase: StreamPhase = .idle
    @Published var settings = StreamSettings() {
        didSet {
            if oldValue.videoDeviceID != settings.videoDeviceID || oldValue.audioDeviceID != settings.audioDeviceID {
                syncPreview()
            }
        }
    }
    @Published var showCreateBroadcast = false
    @Published var lastError: String?

    var isLive: Bool { phase == .live || phase == .testing || phase == .starting }
    var canStart: Bool { phase == .idle || phase == .ready || phase == .ended || phase == .error }

    func onSignedIn() async {
        do {
            let token = try await auth.validAccessToken()
            try await youtube.loadChannel(accessToken: token)
            await devices.refresh()
            autoSelectDevicesIfNeeded()
            syncPreview()
            // Per product decision: open live room and prompt for a new broadcast.
            showCreateBroadcast = true
            phase = .idle
        } catch {
            lastError = error.localizedDescription
            phase = .error
        }
    }

    func syncPreview() {
        preview.start(videoDeviceID: settings.videoDeviceID, audioDeviceID: settings.audioDeviceID)
    }

    func refreshDevices() async {
        await devices.refresh()
        autoSelectDevicesIfNeeded()
        syncPreview()
    }

    private func autoSelectDevicesIfNeeded() {
        if settings.videoDeviceID == nil || !devices.videoDevices.contains(where: { $0.id == settings.videoDeviceID }) {
            settings.videoDeviceID = devices.videoDevices.first?.id
        }
        if settings.audioDeviceID == nil || !devices.audioDevices.contains(where: { $0.id == settings.audioDeviceID }) {
            settings.audioDeviceID = devices.audioDevices.first?.id
        }
    }

    func createBroadcast(_ draft: BroadcastDraft) async {
        lastError = nil
        phase = .creating
        do {
            let token = try await auth.validAccessToken()
            try await youtube.createBroadcast(draft: draft, accessToken: token)
            phase = .ready
            showCreateBroadcast = false
        } catch {
            lastError = error.localizedDescription
            phase = .error
        }
    }

    func goLive() async {
        guard youtube.currentBroadcast != nil, let stream = youtube.currentStream else {
            lastError = "Create a broadcast first."
            return
        }
        lastError = nil
        phase = .starting
        do {
            let token = try await auth.validAccessToken()

            let videoName = devices.videoDevices.first(where: { $0.id == settings.videoDeviceID })?.name
            let audioName = devices.audioDevices.first(where: { $0.id == settings.audioDeviceID })?.name
            guard videoName != nil else {
                throw NSError(domain: "AppSession", code: 10, userInfo: [NSLocalizedDescriptionKey: "Select a capture card video input before going live."])
            }

            // Stop local preview to avoid capture-device conflicts with ffmpeg.
            preview.stop()
            try await Task.sleep(nanoseconds: 300_000_000)

            // 1) Start local encoder to the RTMPS ingest.
            try await streaming.start(stream: stream, settings: settings, videoDeviceName: videoName, audioDeviceName: audioName)

            // 2) Wait for YouTube to receive ingest and the stream to become active.
            streaming.setStatus("Waiting for YouTube ingest...")
            let becameActive = try await waitForIngestOrFailure(streamID: stream.id, accessToken: token, timeoutSeconds: 45)
            if !becameActive {
                let ff = streaming.lastError ?? streaming.stats.logLine
                let detail = ff.isEmpty ? "" : " ffmpeg: \(ff)"
                throw NSError(domain: "AppSession", code: 11, userInfo: [NSLocalizedDescriptionKey: "YouTube did not receive the stream ingest yet. Check capture device/permission/format (try 1280x720@30 for webcam).\(detail)"])
            }

            // 3) Transition broadcast to live (with safe handling for redundant/auto transitions).
            streaming.setStatus("Transitioning YouTube broadcast...")
            try await youtube.transitionToLive(accessToken: token)
            if youtube.currentBroadcast?.status.lowercased() == "testing" {
                phase = .testing
                streaming.setStatus("Testing (YouTube is transitioning)")
            } else {
                phase = .live
                streaming.setStatus("Live")
            }
        } catch {
            lastError = error.localizedDescription
            phase = .error
            await streaming.stop()
            syncPreview()
        }
    }

    func endStream() async {
        lastError = nil
        phase = .stopping
        do {
            let token = try await auth.validAccessToken()
            try await youtube.endBroadcast(accessToken: token)
        } catch {
            // Still stop local encoder even if API transition fails.
            lastError = error.localizedDescription
        }
        await streaming.stop()
        syncPreview()
        phase = .ended
    }

    func prepareNewBroadcast() {
        guard !isLive else { return }
        showCreateBroadcast = true
    }

    private func waitForIngestOrFailure(streamID: String, accessToken: String, timeoutSeconds: Int) async throws -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            // If ffmpeg died, fail fast with its log.
            if let err = streaming.lastError, !err.isEmpty {
                throw NSError(domain: "AppSession", code: 12, userInfo: [NSLocalizedDescriptionKey: err])
            }
            if !streaming.isRunning {
                let msg = streaming.lastError ?? streaming.stats.logLine
                throw NSError(domain: "AppSession", code: 13, userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "ffmpeg stopped before YouTube received ingest." : msg])
            }

            let status = try await youtube.getStreamStatus(streamID: streamID, accessToken: tokenOr(accessToken: accessToken))
            if status.lowercased() == "active" { return true }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        let status = try await youtube.getStreamStatus(streamID: streamID, accessToken: tokenOr(accessToken: accessToken))
        return status.lowercased() == "active"
    }

    private func tokenOr(accessToken: String) -> String { accessToken }

    func signOut() {
        Task { await streaming.stop() }
        preview.stop()
        youtube.clearCurrent()
        auth.signOut()
        phase = .idle
        showCreateBroadcast = false
        lastError = nil
    }
}
