import SwiftUI

struct LiveRoomView: View {
    @EnvironmentObject private var session: AppSession
    @State private var moveStartOffset: CGSize = .zero
    @State private var resizeStartScale: Double = 1.0
    @State private var cropStart: CropState = .init()
    @State private var activeDrag: DragKind?

    enum DragKind { case move, resize, cropLeft, cropRight, cropTop, cropBottom, cropTL, cropTR, cropBL, cropBR }

    struct CropState {
        var centerX: Double = 0.5
        var centerY: Double = 0.5
        var width: Double = 1.0
        var height: Double = 1.0
    }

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
                        sourceLayer(canvasW: fitW, canvasH: fitH)
                    } else {
                        Text("Select a capture card to preview")
                            .foregroundStyle(.gray)
                    }
                }
                .frame(width: fitW, height: fitH)
                .clipped()
                .overlay(alignment: .topLeading) {
                    Text("Drag inside green box = move • white corner = resize • yellow handles = crop")
                        .font(.caption2)
                        .padding(6)
                        .background(.black.opacity(0.45))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text("Black canvas (OBS-like). Crop/transform applies to stream output.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .padding(16)
    }

    @ViewBuilder
    private func sourceLayer(canvasW: CGFloat, canvasH: CGFloat) -> some View {
        let sourceAspect = sourceAspectRatio()
        let baseW = min(canvasW, canvasH * sourceAspect)
        let baseH = baseW / sourceAspect
        let w = baseW * session.settings.scale
        let h = baseH * session.settings.scale
        let x = (canvasW - w) / 2 + CGFloat(session.settings.offsetX) * canvasW
        let y = (canvasH - h) / 2 + CGFloat(session.settings.offsetY) * canvasH

        let cropW = CGFloat(session.settings.cropWidth) * w
        let cropH = CGFloat(session.settings.cropHeight) * h
        let cropX = CGFloat(session.settings.cropCenterX - session.settings.cropWidth / 2) * w
        let cropY = CGFloat(session.settings.cropCenterY - session.settings.cropHeight / 2) * h

        ZStack(alignment: .topLeading) {
            // Single preview layer (avoid duplicate AVCaptureVideoPreviewLayer glitches)
            CapturePreviewView(
                session: session.preview.session,
                rotation: session.settings.rotation,
                flipHorizontal: session.settings.flipHorizontal,
                flipVertical: session.settings.flipVertical
            )
            .frame(width: w, height: h)

            // Dim outside crop area
            CropOverlay(cropRect: CGRect(x: cropX, y: cropY, width: cropW, height: cropH), size: CGSize(width: w, height: h))
                .frame(width: w, height: h)
                .allowsHitTesting(false)

            // Crop border
            Rectangle()
                .stroke(Color.green, lineWidth: 2)
                .frame(width: cropW, height: cropH)
                .offset(x: cropX, y: cropY)
                .allowsHitTesting(false)

            // Move handle (inside crop box)
            Color.white.opacity(0.001)
                .frame(width: max(24, cropW - 28), height: max(24, cropH - 28))
                .offset(x: cropX + 14, y: cropY + 14)
                .contentShape(Rectangle())
                .gesture(moveGesture(canvasW: canvasW, canvasH: canvasH))

            // Resize handle (bottom-right of crop box)
            handle(color: .white, size: 16)
                .offset(x: cropX + cropW - 8, y: cropY + cropH - 8)
                .highPriorityGesture(resizeGesture())

            // Crop handles (edges + corners)
            handle(color: .yellow, size: 14).offset(x: cropX + cropW/2 - 7, y: cropY - 7)
                .highPriorityGesture(cropGesture(kind: .cropTop, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX + cropW/2 - 7, y: cropY + cropH - 7)
                .highPriorityGesture(cropGesture(kind: .cropBottom, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX - 7, y: cropY + cropH/2 - 7)
                .highPriorityGesture(cropGesture(kind: .cropLeft, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX + cropW - 7, y: cropY + cropH/2 - 7)
                .highPriorityGesture(cropGesture(kind: .cropRight, sourceW: w, sourceH: h))

            handle(color: .yellow, size: 14).offset(x: cropX - 7, y: cropY - 7)
                .highPriorityGesture(cropGesture(kind: .cropTL, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX + cropW - 7, y: cropY - 7)
                .highPriorityGesture(cropGesture(kind: .cropTR, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX - 7, y: cropY + cropH - 7)
                .highPriorityGesture(cropGesture(kind: .cropBL, sourceW: w, sourceH: h))
            handle(color: .yellow, size: 14).offset(x: cropX + cropW - 7, y: cropY + cropH - 7)
                .highPriorityGesture(cropGesture(kind: .cropBR, sourceW: w, sourceH: h))
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .position(x: x + w / 2, y: y + h / 2)
    }

    private func handle(color: Color, size: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Rectangle().stroke(Color.black.opacity(0.7), lineWidth: 1))
            .contentShape(Rectangle())
    }

    private func moveGesture(canvasW: CGFloat, canvasH: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if activeDrag == nil {
                    activeDrag = .move
                    moveStartOffset = CGSize(width: session.settings.offsetX, height: session.settings.offsetY)
                }
                guard activeDrag == .move else { return }
                let dx = Double(value.translation.width / max(1, canvasW))
                let dy = Double(value.translation.height / max(1, canvasH))
                session.settings.offsetX = clamp(Double(moveStartOffset.width) + dx, -2.0, 2.0)
                session.settings.offsetY = clamp(Double(moveStartOffset.height) + dy, -2.0, 2.0)
            }
            .onEnded { _ in if activeDrag == .move { activeDrag = nil } }
    }

    private func resizeGesture() -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if activeDrag == nil {
                    activeDrag = .resize
                    resizeStartScale = session.settings.scale
                }
                guard activeDrag == .resize else { return }
                // Smooth: 300px drag ~= +1.0 scale
                let delta = Double((value.translation.width + value.translation.height) / 600.0)
                session.settings.scale = clamp(resizeStartScale + delta, 0.2, 3.0)
            }
            .onEnded { _ in if activeDrag == .resize { activeDrag = nil } }
    }

    private func cropGesture(kind: DragKind, sourceW: CGFloat, sourceH: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if activeDrag == nil {
                    activeDrag = kind
                    cropStart = CropState(centerX: session.settings.cropCenterX, centerY: session.settings.cropCenterY, width: session.settings.cropWidth, height: session.settings.cropHeight)
                }
                guard activeDrag == kind else { return }
                let dx = Double(value.translation.width / max(1, sourceW))
                let dy = Double(value.translation.height / max(1, sourceH))
                var left = cropStart.centerX - cropStart.width / 2
                var right = cropStart.centerX + cropStart.width / 2
                var top = cropStart.centerY - cropStart.height / 2
                var bottom = cropStart.centerY + cropStart.height / 2
                let minSize = 0.15
                switch kind {
                case .cropLeft: left = clamp(left + dx, 0.0, right - minSize)
                case .cropRight: right = clamp(right + dx, left + minSize, 1.0)
                case .cropTop: top = clamp(top + dy, 0.0, bottom - minSize)
                case .cropBottom: bottom = clamp(bottom + dy, top + minSize, 1.0)
                case .cropTL:
                    left = clamp(left + dx, 0.0, right - minSize)
                    top = clamp(top + dy, 0.0, bottom - minSize)
                case .cropTR:
                    right = clamp(right + dx, left + minSize, 1.0)
                    top = clamp(top + dy, 0.0, bottom - minSize)
                case .cropBL:
                    left = clamp(left + dx, 0.0, right - minSize)
                    bottom = clamp(bottom + dy, top + minSize, 1.0)
                case .cropBR:
                    right = clamp(right + dx, left + minSize, 1.0)
                    bottom = clamp(bottom + dy, top + minSize, 1.0)
                default: break
                }
                session.settings.cropWidth = clamp(right - left, minSize, 1.0)
                session.settings.cropHeight = clamp(bottom - top, minSize, 1.0)
                session.settings.cropCenterX = left + session.settings.cropWidth / 2
                session.settings.cropCenterY = top + session.settings.cropHeight / 2
            }
            .onEnded { _ in if activeDrag == kind { activeDrag = nil } }
    }

    private func clamp(_ v: Double, _ minV: Double, _ maxV: Double) -> Double {
        min(max(v, minV), maxV)
    }

    private func sourceAspectRatio() -> CGFloat {
        let base: CGFloat = 16.0 / 9.0
        switch session.settings.rotation {
        case .deg90, .deg270: return 1.0 / base
        case .deg0, .deg180: return base
        }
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

                Button("Reset position/size/crop") { session.settings.resetTransform() }

                Text("Move: drag inside green box. Resize: white corner. Crop: yellow handles. 90° turns 16:9 into 9:16 (no auto-crop).")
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

private struct CropOverlay: View {
    let cropRect: CGRect
    let size: CGSize

    var body: some View {
        Canvas { context, _ in
            let full = CGRect(origin: .zero, size: size)
            context.fill(Path(full), with: .color(.black.opacity(0.45)))
            context.blendMode = .clear
            context.fill(Path(cropRect), with: .color(.black))
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }
}
