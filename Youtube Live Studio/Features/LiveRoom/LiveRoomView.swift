import SwiftUI

struct LiveRoomView: View {
    @EnvironmentObject private var session: AppSession

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                previewPane
                    .frame(minWidth: 520, minHeight: 420)
                settingsPane
                    .frame(width: 340)
            }
            Divider()
            footer
        }
        .frame(minWidth: 980, minHeight: 680)
        .sheet(isPresented: $session.showCreateBroadcast) {
            CreateBroadcastSheet()
                .environmentObject(session)
                .interactiveDismissDisabled(session.isLive)
        }
        .task {
            // When logged in, ensure we have a channel and prompt for a new broadcast.
            if session.auth.isSignedIn && session.youtube.currentBroadcast == nil && session.phase == .idle {
                await session.onSignedIn()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.youtube.currentBroadcast?.title ?? "Live Room")
                    .font(.title3.weight(.semibold))
                Text(session.youtube.channel?.title ?? "No channel loaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusBadge

            Button("New Broadcast") {
                session.prepareNewBroadcast()
            }
            .disabled(session.isLive)

            Button("Sign Out") {
                session.signOut()
            }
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
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.opacity(0.85))
            VStack(spacing: 10) {
                Image(systemName: "video.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.gray)
                Text("Capture preview")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(previewSubtitle)
                    .font(.caption)
                    .foregroundStyle(.gray)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .padding(16)
    }

    private var previewSubtitle: String {
        let cam = session.settings.videoDeviceID ?? "No capture card selected"
        let mic = session.settings.audioDeviceID ?? "No audio input selected"
        return "Video: \(cam)\nAudio: \(mic)\n\(session.streaming.stats.status)"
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

                HStack {
                    Text("Resolution")
                    Spacer()
                    Text("1920 x 1080")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Frame rate")
                    Spacer()
                    Text("60 fps")
                        .foregroundStyle(.secondary)
                }

                Button("Refresh Devices") {
                    Task { await session.devices.refresh() }
                }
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

            Section("Notes") {
                Text("Capture card input: 1080p60 (Apple Silicon). YouTube control and RTMPS encoder wiring are next.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            } else {
                Text(footerStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if session.isLive {
                Button("End Stream") {
                    Task { await session.endStream() }
                }
                .buttonStyle(.bordered)
                .tint(.red)
            } else {
                Button("Go Live") {
                    Task { await session.goLive() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(session.youtube.currentBroadcast == nil || session.phase == .creating)
            }
        }
        .padding(16)
    }

    private var footerStatus: String {
        switch session.phase {
        case .idle:
            return "Sign-in flow is in place. Click New Broadcast to create a live room broadcast."
        case .ready:
            return "Broadcast ready. Configure input/output, then Go Live."
        case .live:
            return "Live. Streaming engine is currently a placeholder until RTMPS encoder is wired."
        case .ended:
            return "Stream ended. Create a new broadcast for the next session."
        default:
            return session.phase.rawValue
        }
    }
}
