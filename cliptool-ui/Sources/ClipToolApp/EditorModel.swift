import AVFoundation
import AppKit
import Foundation
import ClipToolCore

/// The open project, the player, and the selection. Clip edits go through `ProjectStore` and register undo. The project folder is watched, so a command's save reloads the preview.
struct SoundSelection: Equatable {
    var id: String
    var muted: Bool
    var gain: Double
    /// Nil on a detached or imported audio clip. Move that clip instead of slipping it.
    var slip: Double?
}

@MainActor
@Observable
final class EditorModel {
    var project: Project?
    var stills: [StillPlacement] = []
    var pixelsPerSecond: Double = 80
    var selectedID: String?
    var destinationTrack: Track = .video
    var overlayLane: Int = 0
    /// Where the split start is being dragged to, before the drag is saved.
    var pendingSplitStart: Double?
    /// The split animation length being dragged to, before the drag is saved.
    var pendingSplitTransition: Double?
    var currentTime: Double = 0
    var isPlaying = false
    var isScrubbing = false
    var isExporting = false
    var status = ""
    var errorMessage: String?
    var undoManager: UndoManager?

    let player = AVPlayer()

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var watchSources: [String: DispatchSourceFileSystemObject] = [:]
    private var reloadWork: DispatchWorkItem?
    private var lastSaved: Data?
    private var lastActive: String?
    private var buildToken = 0
    private var observersInstalled = false

    var duration: Double {
        project?.timeline.duration ?? 0
    }

    func installObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                guard !self.isScrubbing else { return }
                if time.seconds.isFinite {
                    self.currentTime = time.seconds
                }
            }
        }
    }

    func newProject(parent: URL, name: String) {
        let folder = parent.appendingPathComponent(name, isDirectory: true)
        do {
            let created = try ProjectStore.create(at: folder, preset: .youtube)
            adopt(created)
        } catch {
            errorMessage = describe(error)
        }
    }

    func open(url: URL) {
        do {
            adopt(try ProjectStore.open(at: url))
        } catch {
            errorMessage = describe(error)
        }
    }

    func closeProject() {
        player.pause()
        isPlaying = false
        stopWatching()
        project = nil
        stills = []
        selectedID = nil
        destinationTrack = .video
        overlayLane = 0
        currentTime = 0
        status = ""
        player.replaceCurrentItem(with: nil)
    }

    func importFiles(_ urls: [URL]) async {
        guard var current = project else { return }
        for url in urls {
            do {
                let media = try ProjectStore.importMedia(from: url, into: current)
                let kind = try await DiskMediaCatalog(root: current.root).kind(of: media)
                let lane: Track = destinationTrack == .split && current.timeline.layout == .split ? .split : .video
                let edit: Edit
                switch kind {
                case .audio:
                    edit = .add(
                        track: .audio,
                        media: media,
                        sourceIn: nil,
                        sourceOut: nil,
                        duration: nil,
                        index: nil,
                        start: currentTime
                    )
                case .video:
                    edit = .add(
                        track: destinationTrack == .overlay ? .overlay : lane,
                        media: media,
                        sourceIn: nil,
                        sourceOut: nil,
                        duration: nil,
                        index: destinationTrack == .overlay ? overlayLane : nil,
                        start: destinationTrack == .overlay ? currentTime : nil
                    )
                case .image:
                    let laneEmpty = lane == .split ? current.timeline.split.isEmpty : current.timeline.video.isEmpty
                    if destinationTrack != .overlay && laneEmpty {
                        edit = .add(
                            track: lane,
                            media: media,
                            sourceIn: nil,
                            sourceOut: nil,
                            duration: 5,
                            index: nil,
                            start: nil
                        )
                    } else {
                        let span = current.timeline.duration > 0 ? min(5, current.timeline.duration) : 5
                        let targeted = destinationTrack == .overlay
                        edit = .add(
                            track: .overlay,
                            media: media,
                            sourceIn: nil,
                            sourceOut: nil,
                            duration: max(span, 1.0 / 30),
                            index: targeted ? overlayLane : nil,
                            start: targeted ? currentTime : 0
                        )
                    }
                }
                project = current
                await perform(edit, name: "Import")
                current = project ?? current
            } catch {
                errorMessage = describe(error)
            }
        }
    }

    func perform(_ edit: Edit, name: String) async {
        await perform([edit], name: name)
    }

    /// Several edits as one save and one undo step.
    func perform(_ edits: [Edit], name: String) async {
        guard var current = project else { return }
        let before = current.timeline
        do {
            let result = try await ProjectStore.apply(edits, to: &current)
            project = current
            rememberSaved()
            if let id = result.createdIDs.last {
                selectedID = id
            }
            registerUndo(restoring: before, name: name)
            await rebuildPlayer(seekTo: currentTime)
        } catch {
            errorMessage = describe(error)
        }
    }

    func addOverlayLane() async {
        let before = project?.timeline.overlayLanes ?? 0
        await perform(.addOverlayLane, name: "Add Overlay")
        guard let lanes = project?.timeline.overlayLanes, lanes > before else { return }
        overlayLane = lanes - 1
        destinationTrack = .overlay
    }

    func removeOverlayLane(_ lane: Int) async {
        let before = project?.timeline.overlayLanes ?? 1
        await perform(.removeOverlayLane(lane), name: "Remove Overlay")
        guard let lanes = project?.timeline.overlayLanes, lanes < before else { return }
        if overlayLane == lane {
            overlayLane = min(lane, max(0, lanes - 1))
        } else if overlayLane > lane {
            overlayLane -= 1
        }
    }

    func splitAtPlayhead() async {
        guard let timeline = project?.timeline else { return }
        let fps = timeline.preset.fps
        let playhead = Timebase.frames(currentTime, fps: fps)
        let order: [Track]
        if timeline.layout == .split, destinationTrack == .split {
            order = [.split, .video]
        } else if timeline.layout == .split {
            order = [.video, .split]
        } else {
            order = [.video]
        }
        guard let span = order.compactMap({ track in
            timeline.spans().first { span in
                span.track == track
                    && playhead > Timebase.frames(span.start, fps: fps)
                    && playhead < Timebase.frames(span.end, fps: fps)
            }
        }).first else {
            errorMessage = ClipToolError.splitNotInsideClip.description
            return
        }
        await perform(.split(id: span.id, at: currentTime), name: "Split")
    }

    func deleteSelected() async {
        guard let selectedID = selectedClipID else { return }
        await perform(.remove(id: selectedID), name: "Delete")
        self.selectedID = nil
    }

    var canDetachAudio: Bool {
        guard let clip = selectedPictureClip else { return false }
        guard clip.attached else { return false }
        return !MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media))
    }

    func detachSelectedAudio() async {
        guard let id = selectedID else { return }
        await perform(.detachAudio(id: id), name: "Detach Audio")
    }

    var soundSelection: SoundSelection? {
        guard let id = selectedClipID, let timeline = project?.timeline else { return nil }
        if let clip = timeline.video.first(where: { $0.id == id }) ?? timeline.split.first(where: { $0.id == id }) {
            guard clip.attached, !MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) else { return nil }
            return SoundSelection(id: clip.id, muted: clip.sound.muted, gain: clip.sound.gain, slip: clip.sound.slip)
        }
        if let clip = timeline.overlay.first(where: { $0.id == id && $0.isMovie }) {
            return SoundSelection(id: clip.id, muted: clip.sound.muted, gain: clip.sound.gain, slip: nil)
        }
        if let clip = timeline.audio.first(where: { $0.id == id }) {
            return SoundSelection(id: clip.id, muted: clip.sound.muted, gain: clip.sound.gain, slip: nil)
        }
        return nil
    }

    func setSound(id: String, muted: Bool? = nil, gain: Double? = nil, slip: Double? = nil) async {
        await perform(.setSound(id: id, muted: muted, gain: gain, slip: slip), name: "Sound")
    }

    private var selectedPictureClip: VideoClip? {
        guard let id = selectedID, let timeline = project?.timeline else { return nil }
        return timeline.video.first { $0.id == id } ?? timeline.split.first { $0.id == id }
    }

    func addTimeline(name: String, preset: Preset) async {
        guard var current = project else { return }
        player.pause()
        isPlaying = false
        do {
            try ProjectStore.addTimeline(named: name, preset: preset, to: &current)
            project = current
            selectedID = nil
            destinationTrack = .video
            overlayLane = 0
            currentTime = 0
            undoManager?.removeAllActions()
            rememberSaved()
            status = current.root.path
            await rebuildPlayer(seekTo: 0)
        } catch {
            errorMessage = describe(error)
        }
    }

    func useTimeline(_ name: String) async {
        guard var current = project, current.active != name else { return }
        player.pause()
        isPlaying = false
        do {
            try ProjectStore.activate(name, in: &current)
            project = current
            selectedID = nil
            destinationTrack = .video
            overlayLane = 0
            currentTime = 0
            undoManager?.removeAllActions()
            rememberSaved()
            await rebuildPlayer(seekTo: 0)
        } catch {
            errorMessage = describe(error)
        }
    }

    func deleteTimeline(_ name: String) async {
        guard var current = project else { return }
        let removingActive = TimelineName.same(current.active, name)
        do {
            try ProjectStore.removeTimeline(named: name, from: &current)
            project = current
            undoManager?.removeAllActions()
            rememberSaved()
            if removingActive {
                player.pause()
                isPlaying = false
                selectedID = nil
                destinationTrack = .video
                overlayLane = 0
                currentTime = 0
                await rebuildPlayer(seekTo: 0)
            }
        } catch {
            errorMessage = describe(error)
        }
    }

    func setPreset(_ preset: Preset) async {
        guard project?.timeline.preset != preset else { return }
        await perform(.setPreset(preset), name: "Preset")
    }

    func export() async {
        guard let project else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let url = try await Exporter.export(project: project)
            status = "Exported \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = describe(error)
        }
    }

    func togglePlay() {
        guard project != nil, duration > 0 else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        if currentTime >= duration - 0.05 {
            seek(0)
        }
        player.play()
        isPlaying = true
    }

    func seek(_ time: Double) {
        let upper = max(duration, 0)
        let clamped = min(max(0, time), upper)
        currentTime = clamped
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let tolerance = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: tolerance)
    }

    private func adopt(_ project: Project) {
        player.pause()
        isPlaying = false
        self.project = project
        selectedID = nil
        destinationTrack = .video
        overlayLane = 0
        currentTime = 0
        status = project.root.path
        errorMessage = nil
        undoManager?.removeAllActions()
        rememberSaved()
        startWatching()
        Task { await rebuildPlayer(seekTo: 0) }
    }

    private func registerUndo(restoring timeline: Timeline, name: String) {
        undoManager?.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                await target.restore(timeline)
            }
        }
        undoManager?.setActionName(name)
    }

    private func restore(_ timeline: Timeline) async {
        guard var current = project else { return }
        let redo = current.timeline
        current.timeline = timeline
        do {
            lastSaved = try ProjectStore.save(&current)
            lastActive = current.active
            project = current
            registerUndo(restoring: redo, name: "Edit")
            await rebuildPlayer(seekTo: min(currentTime, timeline.duration))
        } catch {
            errorMessage = describe(error)
        }
    }

    private func rebuildPlayer(seekTo time: Double) async {
        guard let project else { return }
        buildToken += 1
        let token = buildToken
        let wasPlaying = isPlaying
        guard project.timeline.duration > 0 else {
            stills = []
            player.pause()
            isPlaying = false
            player.replaceCurrentItem(with: nil)
            return
        }
        do {
            let build = try await CompositionBuilder.build(project)
            if token != buildToken { return }
            let item = AVPlayerItem(asset: build.composition)
            item.videoComposition = build.videoComposition
            item.audioMix = build.audioMix
            stills = build.stills
            player.replaceCurrentItem(with: item)
            let target = min(max(0, time), build.duration)
            await player.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
            )
            if token != buildToken { return }
            currentTime = target
            watchEnd(of: item)
            if wasPlaying {
                player.play()
                isPlaying = true
            }
        } catch {
            if token == buildToken {
                errorMessage = describe(error)
            }
        }
    }

    private func watchEnd(of item: AVPlayerItem) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.player.pause()
                self?.isPlaying = false
            }
        }
    }

    private func rememberSaved() {
        guard let project else { return }
        lastSaved = try? TimelineJSON.data(project.timeline)
        lastActive = project.active
    }

    private func startWatching() {
        stopWatching()
        guard let root = project?.root else { return }
        watch(root)
        watch(ProjectStore.timelinesDirectory(in: root))
    }

    private func watch(_ url: URL) {
        let path = url.path
        if watchSources[path] != nil { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scheduleReload()
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()
        watchSources[path] = source
    }

    private func stopWatching() {
        for source in watchSources.values {
            source.cancel()
        }
        watchSources = [:]
        reloadWork?.cancel()
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reloadIfChanged()
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func reloadIfChanged() {
        guard let project else { return }
        guard let fresh = try? ProjectStore.open(at: project.root) else { return }
        watch(ProjectStore.timelinesDirectory(in: project.root))
        guard let data = try? TimelineJSON.data(fresh.timeline) else { return }
        if data == lastSaved, fresh.active == lastActive {
            if fresh.timelines.map(\.name) != project.timelines.map(\.name) {
                var current = project
                current.timelines = fresh.timelines
                self.project = current
            }
            return
        }
        let switched = fresh.active != project.active
        self.project = fresh
        lastSaved = data
        lastActive = fresh.active
        undoManager?.removeAllActions()
        if switched {
            selectedID = nil
            destinationTrack = .video
            overlayLane = 0
            currentTime = 0
        } else if overlayLane >= fresh.timeline.overlayLanes {
            overlayLane = max(0, fresh.timeline.overlayLanes - 1)
        }
        let time = switched ? 0 : min(currentTime, fresh.timeline.duration)
        Task { await rebuildPlayer(seekTo: time) }
    }

    private func describe(_ error: Error) -> String {
        if let error = error as? ClipToolError { return error.description }
        return error.localizedDescription
    }
}
