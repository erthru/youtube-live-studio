import Foundation
import AVFoundation
import Combine

struct StreamStats: Equatable {
    var bitrateKbps: Double = 0
    var fps: Double = 0
    var droppedFrames: Int = 0
    var uptimeSeconds: Int = 0
    var status: String = "Idle"
    var logLine: String = ""
}

@MainActor
final class StreamingEngine: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var stats = StreamStats()
    @Published var lastError: String?

    private var process: Process?
    private var stderrPipe: Pipe?
    private var startedAt: Date?
    private var logTail: [String] = []

    func start(stream: LiveStreamInfo, settings: StreamSettings, videoDeviceName: String?, audioDeviceName: String?) async throws {
        guard !isRunning else { return }
        lastError = nil

        guard let ffmpeg = FFmpegLocator.locate() else {
            throw NSError(domain: "StreamingEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "ffmpeg not found. Install it (e.g. `brew install ffmpeg`) or place it at /opt/homebrew/bin/ffmpeg."])
        }

        let (videoIndex, audioIndex) = try await Self.avfoundationIndices(ffmpeg: ffmpeg, videoName: videoDeviceName, audioName: audioDeviceName)

        let outputURL = stream.rtmpsUrl
        guard !outputURL.isEmpty, !stream.streamName.isEmpty else {
            throw NSError(domain: "StreamingEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing RTMPS ingest URL or stream key. Create a broadcast first."])
        }

        // Build ffmpeg command.
        // Video comes from capture card (AVFoundation) at 1080p60. We encode H.264 + AAC and push RTMPS.
        let vStr = videoIndex.map(String.init) ?? "none"
        let aStr = audioIndex.map(String.init) ?? "none"
        let input = "\(vStr):\(aStr)"
        let fps = max(1, settings.fps)
        let outW = settings.width
        let outH = settings.height
        let isQuarterTurn = (settings.rotation == .deg90 || settings.rotation == .deg270)
        let preferredW = isQuarterTurn ? outH : outW
        let preferredH = isQuarterTurn ? outW : outH
        // Pick an actual capture mode supported by the selected device (fixes webcam 1080p60 errors).
        let mode = devicesBestCaptureMode(deviceID: settings.videoDeviceID, preferredWidth: preferredW, preferredHeight: preferredH, preferredFPS: fps)
        let captureW = mode.width
        let captureH = mode.height
        let captureFPS = mode.fps
        let vf = VideoTransform.ffmpegFilter(settings: settings, captureWidth: captureW, captureHeight: captureH)
        let captureSize = "\(captureW)x\(captureH)"
        let vBitrate = "\(max(500, settings.videoBitrateKbps))k"
        let aBitrate = "\(max(64, settings.audioBitrateKbps))k"
        let bufsize = "\(max(1000, settings.videoBitrateKbps * 2))k"
        let gop = String(fps * 2) // keyframe every ~2s

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "info",
            "-fflags", "nobuffer",
            "-f", "avfoundation",
            "-framerate", String(captureFPS),
            "-video_size", captureSize,
            "-i", input,
            "-vf", vf,
            "-r", String(fps),
            "-c:v", "h264_videotoolbox",
            "-b:v", vBitrate,
            "-maxrate", vBitrate,
            "-bufsize", bufsize,
            "-g", gop,
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            "-b:a", aBitrate,
            "-ar", "48000",
            "-ac", "2",
            "-f", "flv",
            "-rtmp_live", "live",
            outputURL
        ]

        // If there is no audio device selected, generate silence so YouTube gets an audio track.
        if audioIndex == nil {
            let vIdx = videoIndex.map(String.init) ?? "0"
            args = [
                "-hide_banner",
                "-loglevel", "info",
                "-fflags", "nobuffer",
                "-f", "avfoundation",
                "-framerate", String(captureFPS),
                "-video_size", captureSize,
                "-i", "\(vIdx):none",
                "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
                "-map", "0:v:0",
                "-map", "1:a:0",
                "-vf", vf,
                "-r", String(fps),
                "-c:v", "h264_videotoolbox",
                "-b:v", vBitrate,
                "-maxrate", vBitrate,
                "-bufsize", bufsize,
                "-g", gop,
                "-pix_fmt", "yuv420p",
                "-c:a", "aac",
                "-b:a", aBitrate,
                "-ar", "48000",
                "-ac", "2",
                "-shortest",
                "-f", "flv",
                "-rtmp_live", "live",
                outputURL
            ]
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpeg)
        proc.arguments = args

        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()

        stderrPipe = errPipe
        logTail = []
        startedAt = Date()
        stats = StreamStats(bitrateKbps: 0, fps: 0, droppedFrames: 0, uptimeSeconds: 0, status: "Starting ffmpeg...", logLine: "")

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let chunk = text
            Task { @MainActor [weak self] in
                self?.consumeFFmpegOutput(chunk)
            }
        }

        proc.terminationHandler = { [weak self] p in
            Task { @MainActor in
                guard let self else { return }
                let code = p.terminationStatus
                let wasRunning = self.isRunning
                self.isRunning = false
                self.process = nil
                self.stderrPipe?.fileHandleForReading.readabilityHandler = nil
                self.stderrPipe = nil
                if wasRunning {
                    if code == 0 {
                        self.stats.status = "Stopped"
                    } else {
                        let tail = self.logTail.suffix(6).joined(separator: " | ")
                        self.stats.status = "ffmpeg exited (\(code))"
                        self.lastError = tail.isEmpty ? "ffmpeg exited with code \(code)." : "ffmpeg exited (\(code)): \(tail)"
                    }
                }
            }
        }

        do {
            try proc.run()
        } catch {
            stderrPipe?.fileHandleForReading.readabilityHandler = nil
            stderrPipe = nil
            throw error
        }

        process = proc
        isRunning = true
        stats.status = "Streaming to YouTube (RTMPS)"
    }

    func stop() async {
        guard let proc = process else {
            isRunning = false
            stats.status = "Idle"
            return
        }
        isRunning = false
        stats.status = "Stopping..."
        // Ask ffmpeg to quit gracefully.
        if proc.isRunning {
            proc.terminate()
        }
        // Give it a moment.
        let deadline = Date().addingTimeInterval(2)
        while proc.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
        }
        process = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe = nil
        stats.status = "Stopped"
    }

    private func devicesBestCaptureMode(deviceID: String?, preferredWidth: Int, preferredHeight: Int, preferredFPS: Int) -> CaptureMode {
        // Inline simple fallback using AVFoundation formats (DeviceManager is main-actor isolated).
        guard let deviceID, let device = AVCaptureDevice(uniqueID: deviceID) else {
            return CaptureMode(width: preferredWidth, height: preferredHeight, fps: preferredFPS)
        }
        var best: CaptureMode? = nil
        var bestScore = Int.min
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let w = Int(dims.width), h = Int(dims.height)
            guard w > 0, h > 0 else { continue }
            for range in format.videoSupportedFrameRateRanges {
                let maxFPS = Int(range.maxFrameRate.rounded())
                let minFPS = Int(range.minFrameRate.rounded())
                let candidates = [60,30,25,24].filter { $0 >= minFPS && $0 <= maxFPS }
                let fpsValues = candidates.isEmpty ? [max(1, min(preferredFPS, maxFPS))] : candidates
                for fps in fpsValues {
                    var score = 0
                    if fps == preferredFPS { score += 100 } else if fps == 30 { score += 30 }
                    if w == preferredWidth && h == preferredHeight { score += 120 }
                    let aspect = Double(w)/Double(h)
                    let prefAspect = Double(preferredWidth)/Double(max(1, preferredHeight))
                    let diff = abs(aspect - prefAspect)
                    if diff < 0.05 { score += 40 } else if diff < 0.2 { score += 10 }
                    if w == 1920 && h == 1080 { score += 20 }
                    if w == 1280 && h == 720 { score += 15 }
                    if score > bestScore { bestScore = score; best = CaptureMode(width: w, height: h, fps: fps) }
                }
            }
        }
        return best ?? CaptureMode(width: 1280, height: 720, fps: min(preferredFPS, 30))
    }

    func setStatus(_ status: String) {
        stats.status = status
    }

    private func consumeFFmpegOutput(_ text: String) {
        // ffmpeg uses \r for progress updates; normalize.
        let parts = text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        for part in parts {
            let line = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            logTail.append(line)
            if logTail.count > 50 { logTail.removeFirst(logTail.count - 50) }
            stats.logLine = line

            // Parse progress: frame=  123 fps= 60 q=... size=... time=00:00:05.00 bitrate=6000.0kbits/s speed=1x
            if line.contains("time=") || line.contains("bitrate=") {
                if let fps = Self.extractDouble(pattern: #"fps=\s*([0-9.]+)"#, in: line) {
                    stats.fps = fps
                }
                if let br = Self.extractDouble(pattern: #"bitrate=\s*([0-9.]+)kbits/s"#, in: line) {
                    stats.bitrateKbps = br
                }
                if let time = Self.extractTimeSeconds(line) {
                    stats.uptimeSeconds = Int(time)
                }
                if line.contains("drop") {
                    // best-effort; not always present in this form
                }
                stats.status = "Streaming"
            } else if line.lowercased().contains("error") || line.lowercased().contains("failed") {
                // Keep as last line; termination handler will surface tail.
            }
        }
    }

    // MARK: - ffmpeg avfoundation device discovery

    private static func avfoundationIndices(ffmpeg: String, videoName: String?, audioName: String?) async throws -> (Int?, Int?) {
        let listing = try await listAVFoundationDevices(ffmpeg: ffmpeg)
        let videoIndex = matchIndex(name: videoName, in: listing.video)
        let audioIndex = matchIndex(name: audioName, in: listing.audio)

        if videoName != nil && videoIndex == nil {
            let names = listing.video.map { "[\($0.index)] \($0.name)" }.joined(separator: ", ")
            throw NSError(domain: "StreamingEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not match selected capture video device in ffmpeg. ffmpeg video devices: \(names.isEmpty ? "(none)" : names)"])
        }
        return (videoIndex, audioIndex)
    }

    private struct AVDevice { let index: Int; let name: String }

    private static func listAVFoundationDevices(ffmpeg: String) async throws -> (video: [AVDevice], audio: [AVDevice]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpeg)
        proc.arguments = ["-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", ""]
        let err = Pipe()
        proc.standardError = err
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let data = err.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""

        var video: [AVDevice] = []
        var audio: [AVDevice] = []
        var section: String = ""
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            if line.contains("AVFoundation video devices:") { section = "video"; continue }
            if line.contains("AVFoundation audio devices:") { section = "audio"; continue }
            // Example: [AVFoundation indev @ 0x...] [0] FaceTime HD Camera
            guard let range = line.range(of: #"\[(\d+)\]\s+(.+)$"#, options: .regularExpression) else { continue }
            let match = String(line[range])
            // extract index and name
            if let idxMatch = match.range(of: #"^\[(\d+)\]"#, options: .regularExpression) {
                let idxStr = match[idxMatch].dropFirst().dropLast()
                if let idx = Int(idxStr) {
                    let name = String(match[match.index(idxMatch.upperBound, offsetBy: 0)...]).trimmingCharacters(in: .whitespaces)
                    let cleaned = name.trimmingCharacters(in: .whitespaces)
                    if section == "video" { video.append(AVDevice(index: idx, name: cleaned)) }
                    else if section == "audio" { audio.append(AVDevice(index: idx, name: cleaned)) }
                }
            }
        }
        return (video, audio)
    }

    private static func matchIndex(name: String?, in devices: [AVDevice]) -> Int? {
        guard let name, !name.isEmpty else { return nil }
        // exact
        if let d = devices.first(where: { $0.name == name }) { return d.index }
        // case-insensitive contains
        let lower = name.lowercased()
        if let d = devices.first(where: { $0.name.lowercased() == lower }) { return d.index }
        if let d = devices.first(where: { $0.name.lowercased().contains(lower) || lower.contains($0.name.lowercased()) }) { return d.index }
        return nil
    }

    private static func extractDouble(pattern: String, in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return Double(text[r])
    }

    private static func extractTimeSeconds(_ line: String) -> Double? {
        // time=HH:MM:SS.xx
        guard let regex = try? NSRegularExpression(pattern: #"time=(\d+):(\d+):(\d+(?:\.\d+)?)"#) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = regex.firstMatch(in: line, range: range), m.numberOfRanges == 4,
              let hr = Range(m.range(at: 1), in: line),
              let min = Range(m.range(at: 2), in: line),
              let sec = Range(m.range(at: 3), in: line) else { return nil }
        let h = Double(line[hr]) ?? 0
        let mi = Double(line[min]) ?? 0
        let s = Double(line[sec]) ?? 0
        return h * 3600 + mi * 60 + s
    }
}
