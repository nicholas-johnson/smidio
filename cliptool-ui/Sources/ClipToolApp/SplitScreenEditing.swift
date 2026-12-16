import Foundation
import ClipToolCore

/// Starting, moving, and timing the split screen from the editor.
extension EditorModel {
    /// `selectedID` while the Split in handle is selected. It is not a clip.
    static let splitHandleID = "split-in"

    /// How close, in points, a dragged split start has to be to the playhead or a cut to land on it.
    static let splitSnapDistance = 8.0

    /// The selected clip. Nil while the Split in handle is selected.
    var selectedClipID: String? {
        selectedID == Self.splitHandleID ? nil : selectedID
    }

    /// The timeline as it will be once the drag in progress is saved.
    var timelineWithPendingSplit: Timeline? {
        guard var timeline = project?.timeline else { return nil }
        if let pendingSplitStart { timeline.splitStart = pendingSplitStart }
        if let pendingSplitTransition { timeline.splitTransition = pendingSplitTransition }
        return timeline
    }

    /// The frame the player is showing, which the split divider and sliding stills have to match.
    var previewFrame: Int {
        guard let timeline = project?.timeline, currentTime.isFinite else { return 0 }
        let fps = Double(timeline.preset.fps)
        let last = max(0, Timebase.frames(timeline.duration, fps: timeline.preset.fps) - 1)
        return min(max(0, Int((currentTime * fps + 0.001).rounded(.down))), last)
    }

    /// Shown in place of the clip id while the Split in handle is selected.
    var splitReadout: String? {
        guard selectedID == Self.splitHandleID,
              let timeline = timelineWithPendingSplit,
              timeline.layout == .split
        else { return nil }
        let timing = timeline.splitTransition > 0 ? Self.secondsLabel(timeline.splitTransition) : "cut"
        return "Split in · \(formatClock(timeline.splitStart)) · \(timing)"
    }

    /// Split Screen in the toolbar. An empty second lane starts at the playhead and takes the next import.
    func toggleSplitScreen() async {
        guard let timeline = project?.timeline else { return }
        if timeline.layout == .split {
            await perform(.setLayout(.single), name: "One Frame")
            guard project?.timeline.layout == .single else { return }
            if selectedID == Self.splitHandleID { selectedID = nil }
            if destinationTrack == .split { destinationTrack = .video }
            return
        }
        var edits: [Edit] = [.setLayout(.split)]
        if timeline.split.isEmpty {
            edits.append(.setSplit(start: currentTime, transition: nil))
        }
        await perform(edits, name: "Split Screen")
        guard project?.timeline.layout == .split else { return }
        destinationTrack = .split
    }

    /// Clip > Start Split Screen at Playhead. Moves the second lane even when it already has clips.
    func startSplitAtPlayhead() async {
        guard project != nil else { return }
        await perform(
            [.setLayout(.split), .setSplit(start: currentTime, transition: nil)],
            name: "Start Split Screen"
        )
        guard project?.timeline.layout == .split else { return }
        destinationTrack = .split
        selectedID = Self.splitHandleID
    }

    func selectSplitHandle() {
        selectedID = Self.splitHandleID
        destinationTrack = .split
    }

    /// Saves a dragged split start.
    func commitSplitStart(_ seconds: Double) async {
        defer { pendingSplitStart = nil }
        guard let timeline = project?.timeline else { return }
        let snapped = Timebase.snap(max(0, seconds), fps: timeline.preset.fps)
        guard snapped != timeline.splitStart else { return }
        await perform(.setSplit(start: snapped, transition: nil), name: "Move Split")
    }

    /// Saves a dragged animation length. Zero is a cut.
    func commitSplitTransition(_ seconds: Double) async {
        defer { pendingSplitTransition = nil }
        guard let timeline = project?.timeline else { return }
        let snapped = Timebase.snap(
            min(max(0, seconds), Timeline.maxSplitTransition),
            fps: timeline.preset.fps
        )
        guard snapped != timeline.splitTransition else { return }
        await perform(.setSplit(start: nil, transition: snapped), name: "Split Timing")
    }

    /// A dragged split start, pulled onto the playhead or a cut on the main lane when it is close.
    func snappedSplitStart(_ seconds: Double) -> Double {
        guard let timeline = project?.timeline else { return max(0, seconds) }
        let wanted = max(0, seconds)
        let reach = Self.splitSnapDistance / max(pixelsPerSecond, 1)
        var targets = [0, currentTime]
        for span in timeline.spans() where span.track == .video {
            targets.append(span.start)
            targets.append(span.end)
        }
        let nearest = targets.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
        let landed = abs(nearest - wanted) <= reach ? nearest : wanted
        return Timebase.snap(landed, fps: timeline.preset.fps)
    }

    /// A dragged animation length, kept to what the second lane has room for. Close to nothing is a cut.
    func snappedSplitTransition(_ seconds: Double) -> Double {
        guard let timeline = project?.timeline else { return max(0, seconds) }
        let fps = timeline.preset.fps
        var room = Timeline.maxSplitTransition
        if let window = timeline.splitWindow {
            // With an entrance and an exit, each can take half the lane.
            let moving = window.start > 0 && window.end < Timebase.frames(timeline.duration, fps: fps)
            let frames = moving ? (window.end - window.start) / 2 : window.end - window.start
            room = min(room, Timebase.seconds(frames, fps: fps))
        }
        let wanted = min(max(0, seconds), room)
        let cut = Self.splitSnapDistance / max(pixelsPerSecond, 1)
        return wanted < min(cut, 0.1) ? 0 : Timebase.snap(wanted, fps: fps)
    }

    static func secondsLabel(_ seconds: Double) -> String {
        let hundredths = (seconds * 100).rounded() / 100
        let text = String(format: "%.2f", hundredths)
        let trimmed = text.hasSuffix("0") ? String(text.dropLast()) : text
        return "\(trimmed)s"
    }
}
