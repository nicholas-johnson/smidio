import AVFoundation
import AVKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ClipToolCore

/// Mac editor for a Clip Tool folder. It previews the active timeline and writes the same files as `clip-tool`.
@main
struct ClipToolApp: App {
    @State private var model = EditorModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        AppIcon.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandMenu("Clip") {
                Button("Split at Playhead") {
                    Task { await model.splitAtPlayhead() }
                }
                .keyboardShortcut("s", modifiers: [])
                .disabled(model.project == nil)
                Button("Detach Audio") {
                    Task { await model.detachSelectedAudio() }
                }
                .keyboardShortcut("d", modifiers: [])
                .disabled(!model.canDetachAudio)
                Button("Add Overlay Track") {
                    Task { await model.addOverlayLane() }
                }
                .disabled(model.project == nil || (model.project?.timeline.overlayLanes ?? 1) >= Timeline.maxOverlayLanes)
                Button("Start Split Screen at Playhead") {
                    Task { await model.startSplitAtPlayhead() }
                }
                .disabled(model.project == nil)
                Button("Delete Clip") {
                    Task { await model.deleteSelected() }
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(model.selectedClipID == nil)
            }
            CommandMenu("Playback") {
                Button("Play or Pause") {
                    model.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(model.project == nil)
            }
        }
    }
}

struct RootView: View {
    @Bindable var model: EditorModel

    var body: some View {
        Group {
            if model.project == nil {
                WelcomeView(model: model)
            } else {
                EditorView(model: model)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.installObservers() }
    }
}

struct WelcomeView: View {
    @Bindable var model: EditorModel
    @State private var parent: URL?
    @State private var name = "Untitled"
    @State private var naming = false
    @State private var connecting = false
    @State private var connectNote = ""
    @State private var installed: Set<AssistantClient> = []

    var body: some View {
        VStack(spacing: 18) {
            Image("AppIcon", bundle: .module)
                .resizable()
                .scaledToFit()
                .frame(width: 176, height: 132)
                .scaleEffect(4.0 / 3.0)
                .accessibilityHidden(true)
            Text("Clip Tool")
                .font(.system(size: 42, weight: .semibold))
            Text("Create a project or open an existing folder. You can edit here or connect an assistant to work on the same timeline.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            HStack(spacing: 12) {
                Button("New Project") { chooseParent() }
                    .keyboardShortcut(.defaultAction)
                Button("Open Folder") { openFolder() }
            }
            connectControl
            if !connectNote.isEmpty {
                Text(connectNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(editorBackground)
        .onAppear { installed = MCPConnector.installedClients() }
        .sheet(isPresented: $naming) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Project name")
                    .font(.headline)
                TextField("Untitled", text: $name)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Cancel") { naming = false }
                    Spacer()
                    Button("Create") { create() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 340)
        }
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where to put the project folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        parent = url
        name = "Untitled"
        naming = true
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parent, !trimmed.isEmpty, !trimmed.contains("/") else { return }
        naming = false
        model.newProject(parent: parent, name: trimmed)
    }

    private func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.open(url: url)
    }

    private var connectControl: some View {
        HStack(spacing: 6) {
            Button(connecting ? "Connecting…" : "Connect to Claude") {
                Task { await connect(.claude) }
            }
            .buttonStyle(.bordered)
            .disabled(connecting)

            Menu {
                connectItem(.grok, title: "Add to Grok")
                connectItem(.chatgpt, title: "Add to ChatGPT")
                connectItem(.cursor, title: "Add to Cursor")
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 14)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(connecting)
        }
        .help("Add Clip Tool so an assistant can edit a project.")
    }

    private func connectItem(_ client: AssistantClient, title: String) -> some View {
        Button {
            Task { await connect(client) }
        } label: {
            if installed.contains(client) {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private func connect(_ client: AssistantClient) async {
        guard !connecting else { return }
        connecting = true
        connectNote = ""
        defer { connecting = false }
        do {
            _ = try await MCPConnector.connect(client)
            installed = MCPConnector.installedClients()
            connectNote = "Clip Tool is connected to \(client.title). Quit \(client.title) and open it again."
        } catch {
            connectNote = (error as? ClipToolError)?.description ?? error.localizedDescription
        }
    }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    @Environment(\.undoManager) private var undoManager
    @State private var namingTimeline = false
    @State private var confirmDelete = false
    @State private var timelineName = ""
    @State private var timelinePreset: Preset = .shorts

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if !model.status.isEmpty {
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
            PreviewPane(model: model)
            transport
            if let sound = model.soundSelection {
                SoundBar(model: model, selection: sound)
            }
            TimelineView(model: model)
                .frame(height: timelineHeight)
        }
        .background(editorBackground)
        .navigationTitle(windowTitle)
        .onAppear { model.undoManager = undoManager }
        .alert("Clip Tool", isPresented: errorPresented) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("Delete this timeline?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                let name = model.project?.active ?? ""
                Task { await model.deleteTimeline(name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(model.project?.active ?? "This timeline") will be removed. The other timelines stay.")
        }
        .sheet(isPresented: $namingTimeline) {
            VStack(alignment: .leading, spacing: 12) {
                Text("New timeline")
                    .font(.headline)
                TextField("Name", text: $timelineName)
                    .textFieldStyle(.roundedBorder)
                Picker("Preset", selection: $timelinePreset) {
                    ForEach(Preset.allCases, id: \.self) { item in
                        Text(presetLabel(item)).tag(item)
                    }
                }
                HStack {
                    Button("Cancel") { namingTimeline = false }
                    Spacer()
                    Button("Create") { createTimeline() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    private var timelineHeight: CGFloat {
        let extra = CGFloat(max(0, (model.project?.timeline.overlayLanes ?? 1) - 1))
        let split = model.project?.timeline.layout == .split
        return min(560, (split ? 364 : 300) + extra * 58)
    }

    private var windowTitle: String {
        let folder = model.project?.root.lastPathComponent ?? "Clip Tool"
        let name = model.project?.timeline.name ?? ""
        if name.isEmpty { return folder }
        return "\(folder) — \(name)"
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button("Close") { model.closeProject() }
            timelineMenu
            Button("Import") { importMedia() }
            Button("Split") { Task { await model.splitAtPlayhead() } }
            Button("Detach Audio") { Task { await model.detachSelectedAudio() } }
                .disabled(!model.canDetachAudio)
                .help("Pull this clip's sound onto the audio lane.")
            Button(model.project?.timeline.layout == .split ? "One Frame" : "Split Screen") {
                Task { await model.toggleSplitScreen() }
            }
            .help(
                model.project?.timeline.layout == .split
                    ? "Go back to one frame."
                    : "Start a split screen at the playhead. The next import lands in the second pane."
            )
            Picker("Preset", selection: preset) {
                ForEach(Preset.allCases, id: \.self) { item in
                    Text(item.rawValue.capitalized).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
            Text(model.project?.timeline.preset.orientation == .portrait ? "Portrait" : "Landscape")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button(model.isExporting ? "Exporting…" : "Export") {
                Task { await model.export() }
            }
            .disabled(model.isExporting || model.duration <= 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var timelineMenu: some View {
        Menu(model.project?.active ?? "Timeline") {
            ForEach(model.project?.timelines ?? [], id: \.name) { item in
                Button {
                    Task { await model.useTimeline(item.name) }
                } label: {
                    if item.name == model.project?.active {
                        Label("\(item.name) · \(presetLabel(item.preset))", systemImage: "checkmark")
                    } else {
                        Text("\(item.name) · \(presetLabel(item.preset))")
                    }
                }
            }
            Divider()
            Button("New Timeline…") { beginNewTimeline() }
            Button("Delete Timeline") { confirmDelete = true }
                .disabled((model.project?.timelines.count ?? 0) < 2)
        }
        .frame(minWidth: 88)
    }

    private func presetLabel(_ preset: Preset) -> String {
        let shape = preset.orientation == .portrait ? "Portrait" : "Landscape"
        return "\(preset.rawValue.capitalized) · \(shape)"
    }

    private func beginNewTimeline() {
        let current = model.project?.timeline.preset ?? .youtube
        timelinePreset = current.orientation == .landscape ? .shorts : .youtube
        let count = (model.project?.timelines.count ?? 0) + 1
        timelineName = "Timeline \(count)"
        namingTimeline = true
    }

    private func createTimeline() {
        let name = timelineName.trimmingCharacters(in: .whitespacesAndNewlines)
        namingTimeline = false
        guard !name.isEmpty else { return }
        Task { await model.addTimeline(name: name, preset: timelinePreset) }
    }

    private var transport: some View {
        HStack(spacing: 10) {
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                .frame(width: 64)
            Text(formatClock(model.currentTime))
                .font(.system(.body, design: .monospaced))
                .frame(width: 72, alignment: .leading)
            Slider(
                value: Binding(
                    get: { model.currentTime },
                    set: { model.seek($0) }
                ),
                in: 0...max(model.duration, 0.001),
                onEditingChanged: { model.isScrubbing = $0 }
            )
            if let readout = model.splitReadout {
                Text(readout)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else if let selectedID = model.selectedClipID {
                Text(selectedID)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var preset: Binding<Preset> {
        Binding(
            get: { model.project?.timeline.preset ?? .youtube },
            set: { value in
                Task { await model.setPreset(value) }
            }
        )
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { presented in
                if !presented { model.errorMessage = nil }
            }
        )
    }

    private func importMedia() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            .movie, .video, .mpeg4Movie, .quickTimeMovie, .audio, .mp3, .wav, .aiff, .mpeg4Audio,
            .image, .png, .jpeg, .heic, .gif, .tiff, .webP,
        ]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await model.importFiles(urls) }
    }
}

struct SoundBar: View {
    @Bindable var model: EditorModel
    var selection: SoundSelection
    @State private var gain: Double = 1
    @State private var slip: Double = 0

    var body: some View {
        HStack(spacing: 12) {
            Toggle(
                "Mute",
                isOn: Binding(
                    get: { selection.muted },
                    set: { value in
                        Task { await model.setSound(id: selection.id, muted: value) }
                    }
                )
            )
            .toggleStyle(.checkbox)
            Text("Level")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(
                value: $gain,
                in: 0...2,
                onEditingChanged: { editing in
                    if !editing {
                        Task { await model.setSound(id: selection.id, gain: gain) }
                    }
                }
            )
            .frame(width: 120)
            Text("\(Int((gain * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
            if selection.slip != nil {
                Text("Slip")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(
                    value: $slip,
                    in: -2...2,
                    onEditingChanged: { editing in
                        if !editing {
                            Task { await model.setSound(id: selection.id, slip: slip) }
                        }
                    }
                )
                .frame(width: 140)
                .help("Positive plays the sound later. Negative plays it sooner.")
                Text(slipReadout)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .leading)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .onAppear { pull() }
        .onChange(of: selection) { _, _ in pull() }
    }

    private var slipReadout: String {
        let milliseconds = Int((slip * 1000).rounded())
        if milliseconds > 0 { return "+\(milliseconds) ms" }
        return "\(milliseconds) ms"
    }

    private func pull() {
        gain = selection.gain
        slip = selection.slip ?? 0
    }
}

struct PreviewPane: View {
    @Bindable var model: EditorModel

    var body: some View {
        GeometryReader { geo in
            let canvas = model.project?.timeline.preset.pixelSize ?? CGSize(width: 16, height: 9)
            let box = fittedSize(geo.size, aspect: canvas.width / max(canvas.height, 1))
            ZStack {
                PlayerHost(player: model.player)
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
                ForEach(visible, id: \.id) { still in
                    if still.role == .base {
                        // A still in a split pane slides with the pane.
                        let rect = still.rect(at: frameTime)
                        stillImage(still)
                            .frame(
                                width: max(1, rect.width * box.width),
                                height: max(1, rect.height * box.height)
                            )
                            .position(
                                x: (rect.x + rect.width / 2) * box.width,
                                y: (rect.y + rect.height / 2) * box.height
                            )
                            .allowsHitTesting(false)
                    } else {
                        OverlayPicture(
                            still: still,
                            composited: model.stills.isEmpty,
                            box: box,
                            selected: model.selectedID == still.id,
                            onSelect: { model.selectedID = still.id },
                            onPlace: { x, y, width, height in
                                Task {
                                    await model.perform(
                                        .place(id: still.id, x: x, y: y, width: width, height: height),
                                        name: "Place"
                                    )
                                }
                            }
                        )
                    }
                }
                if let seam = splitSeam {
                    splitDivider(
                        box: box,
                        portrait: model.project?.timeline.preset.orientation == .portrait,
                        seam: seam
                    )
                }
            }
            .frame(width: box.width, height: box.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// The divider sits on the edge between the panes, which moves while the split slides in or out.
    private func splitDivider(box: CGSize, portrait: Bool, seam: Double) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.55))
            .frame(width: portrait ? box.width : 1, height: portrait ? 1 : box.height)
            .position(
                x: portrait ? box.width / 2 : box.width * seam,
                y: portrait ? box.height * seam : box.height / 2
            )
            .allowsHitTesting(false)
    }

    /// Where the panes meet on the frame showing, from 0 to 1. Nil while the frame is whole.
    private var splitSeam: Double? {
        guard let timeline = model.project?.timeline, timeline.layout == .split else { return nil }
        let progress = timeline.splitProgress(atFrame: model.previewFrame)
        guard progress > 0.001 else { return nil }
        let pane = timeline.paneRect(.primary, progress: progress)
        return timeline.preset.orientation == .portrait ? pane.height : pane.width
    }

    /// The start of the frame showing. Stills step with the video, one frame at a time.
    private var frameTime: Double {
        guard let fps = model.project?.timeline.preset.fps else { return model.currentTime }
        return Timebase.seconds(model.previewFrame, fps: fps)
    }

    private var visible: [StillPlacement] {
        if let project = model.project, project.timeline.overlay.contains(where: { $0.isMovie }) {
            // AVFoundation already drew these layers. Only add interactive handles.
            return project.timeline.overlay.sorted { $0.lane < $1.lane }.map {
                StillPlacement(id: $0.id, url: project.root.appendingPathComponent($0.media),
                    start: $0.start, duration: $0.duration, rect: $0.rect, role: .overlay, lane: $0.lane)
            }.filter { $0.contains(model.currentTime) }
        }
        return model.stills.filter { $0.contains(model.currentTime) }
    }

    @ViewBuilder
    private func stillImage(_ still: StillPlacement) -> some View {
        if let image = NSImage(contentsOf: still.url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        } else {
            Color.black
        }
    }
}

struct OverlayPicture: View {
    var still: StillPlacement
    var composited: Bool
    var box: CGSize
    var selected: Bool
    var onSelect: () -> Void
    var onPlace: (Double, Double, Double, Double) -> Void

    @State private var drag = CGSize.zero
    @State private var scale: CGFloat = 1

    var body: some View {
        let width = max(12, still.rect.width * box.width * scale)
        let height = max(12, still.rect.height * box.height * scale)
        let centerX = (still.rect.x + still.rect.width / 2) * box.width + drag.width
        let centerY = (still.rect.y + still.rect.height / 2) * box.height + drag.height
        ZStack(alignment: .bottomTrailing) {
            picture
                .frame(width: width, height: height)
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(selected ? Color.white : Color.white.opacity(0.01), lineWidth: selected ? 2 : 0)
                )
            if selected {
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(radius: 1)
                    .highPriorityGesture(scaleGesture)
            }
        }
        .position(x: centerX, y: centerY)
        .gesture(moveGesture)
        .onTapGesture { onSelect() }
    }

    @ViewBuilder
    private var picture: some View {
        if composited {
            Color.clear.contentShape(Rectangle())
        } else if let image = NSImage(contentsOf: still.url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        } else {
            Color.orange.opacity(0.8)
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                drag = value.translation
            }
            .onEnded { value in
                let dx = value.translation.width / max(box.width, 1)
                let dy = value.translation.height / max(box.height, 1)
                drag = .zero
                onPlace(
                    still.rect.x + dx,
                    still.rect.y + dy,
                    still.rect.width * scale,
                    still.rect.height * scale
                )
                scale = 1
            }
    }

    private var scaleGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let base = max(still.rect.width * box.width, 12)
                scale = max(0.2, (base + value.translation.width) / base)
            }
            .onEnded { value in
                let base = max(still.rect.width * box.width, 12)
                let next = max(0.2, (base + value.translation.width) / base)
                scale = 1
                drag = .zero
                onPlace(still.rect.x, still.rect.y, still.rect.width * next, still.rect.height * next)
            }
    }
}

struct PlayerHost: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}

let editorBackground = Color(red: 0.11, green: 0.11, blue: 0.12)

func fittedSize(_ container: CGSize, aspect: CGFloat) -> CGSize {
    guard aspect > 0, container.width > 0, container.height > 0 else { return container }
    let containerAspect = container.width / container.height
    if containerAspect > aspect {
        return CGSize(width: container.height * aspect, height: container.height)
    }
    return CGSize(width: container.width, height: container.width / aspect)
}

func formatClock(_ time: Double) -> String {
    guard time.isFinite, time >= 0 else { return "0:00" }
    let total = Int(time.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
}
