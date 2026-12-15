import Foundation
import AVFoundation
import Combine

struct CaptureDevice: Identifiable, Equatable {
    enum Kind: String {
        case video
        case audio
    }

    let id: String
    let name: String
    let kind: Kind
}

struct CaptureMode: Equatable {
    let width: Int
    let height: Int
    let fps: Int
}

@MainActor
final class DeviceManager: ObservableObject {
    @Published private(set) var videoDevices: [CaptureDevice] = []
    @Published private(set) var audioDevices: [CaptureDevice] = []
    @Published private(set) var cameraAuthorized: Bool = false
    @Published private(set) var micAuthorized: Bool = false
    @Published var lastError: String?

    func refresh() async {
        await requestPermissions()
        loadDevices()
    }

    func requestPermissions() async {
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if camStatus == .notDetermined {
            cameraAuthorized = await AVCaptureDevice.requestAccess(for: .video)
        } else {
            cameraAuthorized = (camStatus == .authorized)
        }

        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if micStatus == .notDetermined {
            micAuthorized = await AVCaptureDevice.requestAccess(for: .audio)
        } else {
            micAuthorized = (micStatus == .authorized)
        }
    }

    func loadDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        var vids = discovery.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .video) }
        if vids.isEmpty {
            let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
            vids = all.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .video) }
        }
        var seen = Set<String>()
        videoDevices = vids.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let audioDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        var seenA = Set<String>()
        audioDevices = audioDiscovery.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .audio) }
            .filter { seenA.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func videoDevice(id: String?) -> AVCaptureDevice? {
        guard let id else { return nil }
        return AVCaptureDevice(uniqueID: id)
    }

    func audioDevice(id: String?) -> AVCaptureDevice? {
        guard let id else { return nil }
        return AVCaptureDevice(uniqueID: id)
    }

    func bestCaptureMode(deviceID: String?, preferredWidth: Int, preferredHeight: Int, preferredFPS: Int) -> CaptureMode {
        guard let id = deviceID, let device = AVCaptureDevice(uniqueID: id) else {
            return CaptureMode(width: preferredWidth, height: preferredHeight, fps: preferredFPS)
        }

        struct Candidate {
            let width: Int
            let height: Int
            let fps: Int
            let score: Int
        }

        var candidates: [Candidate] = []
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let w = Int(dims.width)
            let h = Int(dims.height)
            guard w > 0, h > 0 else { continue }
            for range in format.videoSupportedFrameRateRanges {
                let maxFPS = Int(range.maxFrameRate.rounded())
                let minFPS = Int(range.minFrameRate.rounded())
                // consider common fps values
                let possible = [60, 30, 24, 25].filter { $0 >= minFPS && $0 <= maxFPS }
                let fpsValues = possible.isEmpty ? [maxFPS] : possible
                for fps in fpsValues {
                    var score = 0
                    // prefer exact fps match
                    if fps == preferredFPS { score += 100 } else if fps == 30 && preferredFPS == 60 { score += 40 } else if fps == preferredFPS - 30 { score += 30 }
                    // prefer exact size
                    if w == preferredWidth && h == preferredHeight { score += 100 }
                    // prefer same orientation / aspect closeness
                    let aspect = Double(w) / Double(h)
                    let prefAspect = Double(preferredWidth) / Double(max(1, preferredHeight))
                    let aspectDiff = abs(aspect - prefAspect)
                    if aspectDiff < 0.05 { score += 40 } else if aspectDiff < 0.2 { score += 15 }
                    // prefer 1080p for capture cards, 720p for webcams when 1080p not requested
                    if w == 1920 && h == 1080 { score += 20 }
                    if w == 1280 && h == 720 { score += 15 }
                    // penalize tiny
                    if w < 640 { score -= 20 }
                    candidates.append(Candidate(width: w, height: h, fps: fps, score: score))
                }
            }
        }

        if let best = candidates.sorted(by: { $0.score > $1.score }).first {
            // If preferred fps not supported, downgrade safely.
            return CaptureMode(width: best.width, height: best.height, fps: best.fps)
        }

        // Safe fallback for webcams.
        return CaptureMode(width: 1280, height: 720, fps: min(preferredFPS, 30))
    }
}
