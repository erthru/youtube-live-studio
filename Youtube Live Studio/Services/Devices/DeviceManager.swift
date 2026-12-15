import Foundation
import Combine
import AVFoundation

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
        let cam = await AVCaptureDevice.requestAccess(for: .video)
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        cameraAuthorized = cam
        micAuthorized = mic
    }

    func loadDevices() {
        // Capture cards typically show up as AVFoundation video/audio devices (UVC).
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        videoDevices = discovery.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .video) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let audioDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        audioDevices = audioDiscovery.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName, kind: .audio) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
