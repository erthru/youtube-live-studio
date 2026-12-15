import SwiftUI

struct LiveRoomView: View {
    @EnvironmentObject private var session: AppSession
    @State private var dragStartOffset: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                previewPane
                    .frame(minWidth: 560, minHeight: 420)
                settingsPane
                    .frame(width: 360)
            }
            Divider()
            footer
        }
        .frame(minWidth: 1040, minHeight: 720)
        .sheet(isPresented: $session.showCreateBroadcast) {
            CreateBroadcastSheet()
                .environmentObject(session)
                .interactiveDismissDisabled(session.isLive)
        }
        .task {
            if session.auth.isSignedIn && session.youtube.currentBroadcast == nil && session.phase == .idle {
                await session.onSignedIn()
            } else {
                await session.refreshDevices()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.youtube.currentBroadcast?.title ?? "Live Room")
                    .font(.title3.weight(.semibold))
                Text(session.youtube.channel?.title ?? "No channel loaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Layout", selection: Binding(
                get: { session.settings.layout },
                set: { newLayout in session.settings.applyLayout(newLayout) }
            )) {
                ForEach(LayoutMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
            .disabled(session.isLive)

            statusBadge

            Button("New Broadcast") { session.prepareNewBroadcast() }
                .disabled(session.isLive)

            Button("Sign Out") { session.signOut() }
        }
        .padding(16)
    }

    private var statusBadge: some View {
        Text(session.phase.rawValue.uppercased())
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(statusColor.opacity(0.15))
            .foregroundStyle(statusColor)
            .clipShape(Capsule())
    }

    private var statusColor: Color {
        switch session.phase {
        case .live: return .red
        case .starting, .creating, .stopping: return .orange
        case .ready: return .green
        case .error: return .red
        default: return .secondary
        }
    }

    private var previewPane: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Preview")
                    .font(.headline)
                Spacer()
                Text("\(session.settings.layout.aspectLabel) • \(session.settings.resolutionLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            GeometryReader { geo in
                let aspect = session.settings.aspectRatio
                let maxW = geo.size.width
                let maxH = geo.size.height
                let fitW = min(maxW, maxH * aspect)
                let fitH = fitW / aspect

                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.black)

                    if session.settings.videoDeviceID != nil {
                        CapturePreviewView(
                            session: session.preview.session,
                            rotation: session.settings.rotation,
                            flipHorizontal: session.settings.flipHorizontal,
                            flipVertical: session.settings.flipVertical,
                            scale: session.settings.scale,
                            offsetX: session.settings.offsetX,
                            offsetY: session.settings.offsetY
                        )
                        .frame(width: fitW, height: fitH)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let dx = Double(value.translation.width / max(1, fitW))
                                    let dy = Double(value.translation.height / max(1, fitH))
                                    session.settings.offsetX = max(-1.5, min(1.5, Double(dragStartOffset.width) + dx))
                                    session.settings.offsetY = max(-1.5, min(1.5, Double(dragStartOffset.height) + dy))
                                }
                                .onEnded { _ in
                                    dragStartOffset = CGSize(width: session.settings.offsetX, height: session.settings.offsetY)
                                }
                        )
                        .onAppear {
                            dragStartOffset = CGSize(width: session.settings.offsetX, height: session.settings.offsetY)
                        }
                        .overlay(alignment: .topTrailing) {
                            HStack(spacing: 8) {
                                Button("Reset") { session.settings.resetTransform() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .padding(8)
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "video.slash")
                                .font(.system(size: 36))
                                .foregroundStyle(.gray)
                            Text("Select a capture card to preview")
                                .foregroundStyle(.gray)
                        }
                    }

                    VStack {
                        Spacer()
                        HStack {
                            Text(previewOverlayText)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.55))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            Spacer()
                        }
                        .padding(10)
                    }
                }
                .frame(width: fitW, height: fitH)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        }
        .padding(16)
    }

    private var previewOverlayText: String {
        let cam = session.devices.videoDevices.first(where: { $0.id == session.settings.videoDeviceID })?.name ?? "No video"
        let mic = session.devices.audioDevices.first(where: { $0.id == session.settings.audioDeviceID })?.name ?? "No audio"
        let s = session.streaming.stats
        return "\(cam) | \(mic) | \(session.settings.resolutionLabel)@\(session.settings.fps) | \(s.status)"
    }

    private var settingsPane: some View {
        Form {
            Section("Input") {
                Picker("Video (Capture Card)", selection: Binding(
                    get: { session.settings.videoDeviceID ?? "" },
                    set: { session.settings.videoDeviceID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("None").tag("")
                    ForEach(session.devices.videoDevices) { d in
                        Text(d.name).tag(d.id)
                    }
                }

                Picker("Audio Input", selection: Binding(
                    get: { session.settings.audioDeviceID ?? "" },
                    set: { session.settings.audioDeviceID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("None").tag("")
                    ForEach(session.devices.audioDevices) { d in
                        Text(d.name).tag(d.id)
                    }
                }

                Toggle("Monitor audio (hear yourself)", isOn: Binding(
                    get: { session.preview.monitorAudioEnabled },
                    set: { session.preview.setMonitorAudioEnabled($0) }
                ))

                Button("Refresh Devices") {
                    Task { await session.refreshDevices() }
                }
            }

            Section("Video Settings") {
                Picker("Resolution", selection: Binding(
                    get: { session.settings.resolutionLabel },
                    set: { newValue in
                        let options = session.settings.layout == .horizontal ? ResolutionOption.horizontal : ResolutionOption.vertical
                        if let opt = options.first(where: { $0.label == newValue }) {
                            session.settings.width = opt.width
                            session.settings.height = opt.height
                        }
                    }
                )) {
                    let options = session.settings.layout == .horizontal ? ResolutionOption.horizontal : ResolutionOption.vertical
                    ForEach(options) { opt in
                        Text(opt.label).tag(opt.label)
                    }
                }

                Picker("Frame rate", selection: $session.settings.fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }

                Picker("Rotation", selection: $session.settings.rotation) {
                    ForEach(RotationOption.allCases) { r in
                        Text(r.label).tag(r)
                    }
                }

                Toggle("Flip Horizontal", isOn: $session.settings.flipHorizontal)
                Toggle("Flip Vertical", isOn: $session.settings.flipVertical)

                VStack(alignment: .leading) {
                    Text("Zoom: \(String(format: "%.2f", session.settings.scale))x")
                    Slider(value: $session.settings.scale, in: 0.5...2.5)
                }
                VStack(alignment: .leading) {
                    Text("Crop width: \(Int(session.settings.cropWidth * 100))%")
                    Slider(value: $session.settings.cropWidth, in: 0.3...1.0)
                }
                VStack(alignment: .leading) {
                    Text("Crop height: \(Int(session.settings.cropHeight * 100))%")
                    Slider(value: $session.settings.cropHeight, in: 0.3...1.0)
                }
                Button("Reset position/crop") { session.settings.resetTransform() }

                Text("Drag preview to reposition. Rotate 90° turns 16:9 into 9:16 (no auto-crop).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Output (RTMPS)") {
                HStack {
                    Text("Video bitrate")
                    Spacer()
                    Text("\(session.settings.videoBitrateKbps) kbps")
                        .foregroundStyle(.secondary)
                }
                Stepper("", value: $session.settings.videoBitrateKbps, in: 1000...12000, step: 500)
                    .labelsHidden()

                HStack {
                    Text("Audio bitrate")
                    Spacer()
                    Text("\(session.settings.audioBitrateKbps) kbps")
                        .foregroundStyle(.secondary)
                }
                Stepper("", value: $session.settings.audioBitrateKbps, in: 64...320, step: 32)
                    .labelsHidden()

                if let stream = session.youtube.currentStream {
                    LabeledContent("Ingest") {
                        Text(stream.ingestUrl)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else {
                    Text("Create a broadcast to get RTMPS ingest info.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Status") {
                LabeledContent("Encoder") { Text(session.streaming.stats.status).font(.caption).foregroundStyle(.secondary) }
                LabeledContent("FPS / Bitrate") { Text("\(Int(session.streaming.stats.fps)) fps / \(Int(session.streaming.stats.bitrateKbps)) kbps").font(.caption).foregroundStyle(.secondary) }
                if !session.streaming.stats.logLine.isEmpty {
                    Text(session.streaming.stats.logLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                if let err = session.streaming.lastError {
                    Text(err).font(.caption2).foregroundStyle(.red).textSelection(.enabled)
                }
                if let err = session.preview.lastError {
                    Text(err).font(.caption2).foregroundStyle(.red).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let err = session.lastError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            } else {
                Text(footerStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if session.isLive {
                Button("End Stream") { Task { await session.endStream() } }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(session.phase == .stopping)
            } else {
                Button("Go Live") { Task { await session.goLive() } }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(session.youtube.currentBroadcast == nil || session.phase == .creating || session.phase == .starting)
            }
        }
        .padding(16)
    }

    private var footerStatus: String {
        switch session.phase {
        case .idle:
            return "Create a new broadcast, select capture card/audio, pick layout, then Go Live."
        case .ready:
            return "Broadcast ready. Configure input/output, then Go Live."
        case .starting:
            return "Starting encoder and waiting for YouTube ingest..."
        case .live:
            return "Live. ffmpeg is sending RTMPS ingest to YouTube."
        case .ended:
            return "Stream ended. Create a new broadcast for the next session."
        default:
            return session.phase.rawValue
        }
    }
}
