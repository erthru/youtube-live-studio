import SwiftUI

struct LiveRoomView: View {
    @EnvironmentObject private var session: AppSession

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
                Text("Canvas")
                    .font(.headline)
                Spacer()
                Text("\(session.settings.layout.aspectLabel) • \(session.settings.resolutionLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            GeometryReader { geo in
                let aspect = session.settings.aspectRatio
                let fitW = min(geo.size.width, geo.size.height * aspect)
                let fitH = fitW / aspect

                ZStack {
                    Rectangle().fill(.black)
                    if session.settings.videoDeviceID != nil {
                        CapturePreviewView(
                            session: session.preview.session,
                            rotation: session.settings.rotation,
                            flipHorizontal: session.settings.flipHorizontal,
                            flipVertical: session.settings.flipVertical
                        )
                    } else {
                        Text("Select a capture card to preview")
                            .foregroundStyle(.gray)
                    }
                }
                .frame(width: fitW, height: fitH)
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text("Preview. Rotation/flip/layout apply to the stream output.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .padding(16)
    }

    private var isStreamLocked: Bool {
        session.isLive || session.phase == .starting || session.phase == .stopping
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
                .disabled(isStreamLocked)

                Picker("Audio Input", selection: Binding(
                    get: { session.settings.audioDeviceID ?? "" },
                    set: { session.settings.audioDeviceID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("None").tag("")
                    ForEach(session.devices.audioDevices) { d in
                        Text(d.name).tag(d.id)
                    }
                }
                .disabled(isStreamLocked)

                Toggle("Monitor audio (hear yourself)", isOn: Binding(
                    get: { session.preview.monitorAudioEnabled },
                    set: { session.preview.setMonitorAudioEnabled($0) }
                ))

                Button("Refresh Devices") {
                    Task { await session.refreshDevices() }
                }
                .disabled(isStreamLocked)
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
                .disabled(isStreamLocked)

                Picker("Frame rate", selection: $session.settings.fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                .disabled(isStreamLocked)

                Picker("Rotation", selection: $session.settings.rotation) {
                    ForEach(RotationOption.allCases) { r in
                        Text(r.label).tag(r)
                    }
                }
                .disabled(isStreamLocked)

                Toggle("Flip Horizontal", isOn: $session.settings.flipHorizontal)
                    .disabled(isStreamLocked)
                Toggle("Flip Vertical", isOn: $session.settings.flipVertical)
                    .disabled(isStreamLocked)

                Text(isStreamLocked ? "Settings locked while streaming." : "Rotate 90° turns 16:9 into 9:16 (no auto-crop).")
                    .font(.caption)
                    .foregroundStyle(isStreamLocked ? .orange : .secondary)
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
                    .disabled(isStreamLocked)

                HStack {
                    Text("Audio bitrate")
                    Spacer()
                    Text("\(session.settings.audioBitrateKbps) kbps")
                        .foregroundStyle(.secondary)
                }
                Stepper("", value: $session.settings.audioBitrateKbps, in: 64...320, step: 32)
                    .labelsHidden()
                    .disabled(isStreamLocked)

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
                LabeledContent("Output") { Text("\(session.settings.resolutionLabel)@\(session.settings.fps) • \(session.settings.videoBitrateKbps)k/\(session.settings.audioBitrateKbps)k").font(.caption).foregroundStyle(.secondary) }
                LabeledContent("FPS / Bitrate") { Text("\(Int(session.streaming.stats.fps)) fps / \(Int(session.streaming.stats.bitrateKbps)) kbps").font(.caption).foregroundStyle(.secondary) }
                if isStreamLocked {
                    Text("Output/input settings are locked while streaming. End stream to change them.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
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
