import Foundation
import AVFoundation
import Combine
import AppKit

@MainActor
final class CapturePreviewManager: ObservableObject {
    @Published private(set) var session = AVCaptureSession()
    @Published private(set) var isRunning = false
    @Published var lastError: String?
    @Published var audioLevel: Double = 0.0 // 0...1
    @Published var monitorAudioEnabled: Bool = false {
        didSet { applyMonitorSetting() }
    }

    private var currentVideoID: String?
    private var currentAudioID: String?
    private let audioOutput = AVCaptureAudioDataOutput()
    private let audioPreviewOutput = AVCaptureAudioPreviewOutput()
    private let audioQueue = DispatchQueue(label: "capture.audio.level")
    private var audioDelegate: AudioLevelDelegate?

    func start(videoDeviceID: String?, audioDeviceID: String?) {
        lastError = nil

        guard let videoDeviceID, let video = AVCaptureDevice(uniqueID: videoDeviceID) else {
            stop()
            return
        }

        if isRunning && currentVideoID == videoDeviceID && currentAudioID == audioDeviceID {
            applyMonitorSetting()
            return
        }

        session.beginConfiguration()
        session.sessionPreset = .high

        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }

        do {
            let vInput = try AVCaptureDeviceInput(device: video)
            if session.canAddInput(vInput) {
                session.addInput(vInput)
            } else {
                session.commitConfiguration()
                lastError = "Cannot add selected video input."
                stop()
                return
            }
        } catch {
            session.commitConfiguration()
            lastError = "Video input error: \(error.localizedDescription)"
            stop()
            return
        }

        if let audioDeviceID, let audio = AVCaptureDevice(uniqueID: audioDeviceID) {
            do {
                let aInput = try AVCaptureDeviceInput(device: audio)
                if session.canAddInput(aInput) {
                    session.addInput(aInput)
                }

                // Audio level meter output.
                if session.canAddOutput(audioOutput) {
                    let delegate = AudioLevelDelegate { [weak self] level in
                        Task { @MainActor in self?.audioLevel = level }
                    }
                    audioDelegate = delegate
                    audioOutput.setSampleBufferDelegate(delegate, queue: audioQueue)
                    session.addOutput(audioOutput)
                }

                // Audio monitoring output (hear yourself) - default off.
                if session.canAddOutput(audioPreviewOutput) {
                    session.addOutput(audioPreviewOutput)
                    audioPreviewOutput.volume = monitorAudioEnabled ? 1.0 : 0.0
                }
            } catch {
                // Preview can continue without audio meter/monitor.
            }
        } else {
            audioLevel = 0
        }

        configureFormat(device: video, width: 1920, height: 1080, fps: 60)
        session.commitConfiguration()

        currentVideoID = videoDeviceID
        currentAudioID = audioDeviceID

        let s = session
        DispatchQueue.global(qos: .userInitiated).async {
            if !s.isRunning { s.startRunning() }
            Task { @MainActor in self.isRunning = s.isRunning }
        }
    }

    func stop() {
        let s = session
        currentVideoID = nil
        currentAudioID = nil
        DispatchQueue.global(qos: .userInitiated).async {
            if s.isRunning { s.stopRunning() }
            Task { @MainActor in
                self.isRunning = false
                self.audioLevel = 0
            }
        }
    }

    func setMonitorAudioEnabled(_ enabled: Bool) {
        monitorAudioEnabled = enabled
    }

    private func applyMonitorSetting() {
        // If output isn't in session yet, it will be applied on next start.
        if session.outputs.contains(audioPreviewOutput) {
            audioPreviewOutput.volume = monitorAudioEnabled ? 1.0 : 0.0
        }
    }

    private func configureFormat(device: AVCaptureDevice, width: Int, height: Int, fps: Int) {
        let targetFPS = Double(fps)
        var best: AVCaptureDevice.Format?
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width == Int32(width) && dims.height == Int32(height) else { continue }
            let supports = format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= targetFPS && $0.maxFrameRate >= targetFPS }
            if supports { best = format; break }
        }
        guard let best else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = best
            let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch { }
    }
}

private final class AudioLevelDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let onLevel: @Sendable (Double) -> Void
    init(onLevel: @escaping @Sendable (Double) -> Void) { self.onLevel = onLevel }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer)
        guard status == kCMBlockBufferNoErr, let dataPointer, length > 0 else { return }

        let sampleCount = length / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return }
        let ptr = dataPointer.withMemoryRebound(to: Int16.self, capacity: sampleCount) { $0 }
        var sum: Double = 0
        let strideStep = max(1, sampleCount / 2000)
        var count = 0
        var i = 0
        while i < sampleCount {
            let s = Double(ptr[i]) / 32768.0
            sum += s * s
            count += 1
            i += strideStep
        }
        let rms = sqrt(sum / Double(max(1, count)))
        let scaled = min(1.0, rms * 8.0)
        onLevel(scaled)
    }
}
