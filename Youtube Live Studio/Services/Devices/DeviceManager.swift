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
        // Capture cards typically show up as AVFoundation external devices (UVC).
        let videoTypes: [AVCaptureDevice.DeviceType] = [.external]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: videoTypes,
            mediaType: .video,
            position: .unspecified
        )
        var vids = discovery.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .video) }
        // Fallback: include any video devices if external-only returned nothing.
        if vids.isEmpty {
            let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
            vids = all.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .video) }
        }
        // Deduplicate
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
}
