import CoreGraphics
import Foundation

/// Which half of a split screen a lane plays in.
public enum Pane: String, Sendable, Equatable {
    case primary
    case secondary
}

/// When the second lane is on screen, in frames. The screen is split exactly while that lane has clips.
public struct SplitWindow: Equatable, Sendable {
    /// First frame of the second lane.
    public var start: Int
    /// The frame after the second lane's last.
    public var end: Int
    /// Frames the second pane takes to arrive. Zero when the split opens the timeline, or cuts in.
    public var entrance: Int
    /// Frames the second pane takes to leave. Zero when the split runs to the end of the timeline, or cuts out.
    public var exit: Int

    public init(start: Int, end: Int, entrance: Int, exit: Int) {
        self.start = start
        self.end = end
        self.entrance = entrance
        self.exit = exit
    }

    /// 0 is one full frame. 1 is a settled split. Eased in between.
    public func progress(atFrame frame: Double) -> Double {
        guard frame >= Double(start), frame < Double(end) else { return 0 }
        if entrance > 0, frame < Double(start + entrance) {
            return SplitWindow.ease((frame - Double(start)) / Double(entrance))
        }
        if exit > 0, frame > Double(end - exit) {
            return SplitWindow.ease((Double(end) - frame) / Double(exit))
        }
        return 1
    }

    /// Frame ranges in which the panes are moving.
    public var transitions: [Range<Int>] {
        var result: [Range<Int>] = []
        if entrance > 0 { result.append(start..<(start + entrance)) }
        if exit > 0 { result.append((end - exit)..<end) }
        return result
    }

    static func ease(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// One step of a still's path across the frame.
public struct RectKeyframe: Equatable, Sendable {
    /// Timeline seconds.
    public var time: Double
    public var rect: NormalizedRect

    public init(time: Double, rect: NormalizedRect) {
        self.time = time
        self.rect = rect
    }
}

extension Timeline {
    public static let defaultSplitTransition = 0.4
    public static let maxSplitTransition = 3.0

    /// Nil while the frame is never split: a single layout, or an empty second lane.
    public var splitWindow: SplitWindow? {
        guard layout == .split else { return nil }
        let fps = preset.fps
        var length = 0
        for clip in split {
            length += max(0, Timebase.frames(clip.sourceOut, fps: fps) - Timebase.frames(clip.sourceIn, fps: fps))
        }
        guard length > 0 else { return nil }
        let start = max(0, Timebase.frames(splitStart, fps: fps))
        let end = start + length
        let total = Timebase.frames(duration, fps: fps)
        let wanted = max(0, Timebase.frames(splitTransition, fps: fps))
        var entrance = start > 0 ? wanted : 0
        var exit = end < total ? wanted : 0
        if entrance > 0, exit > 0 {
            // A lane shorter than two transitions meets in the middle.
            entrance = min(entrance, length / 2)
            exit = min(exit, length - entrance)
        } else {
            entrance = min(entrance, length)
            exit = min(exit, length)
        }
        return SplitWindow(start: start, end: end, entrance: entrance, exit: exit)
    }

    /// How far the frame is split on this frame, from 0 to 1.
    public func splitProgress(atFrame frame: Int) -> Double {
        splitWindow?.progress(atFrame: Double(frame)) ?? 0
    }

    /// How far the frame is split at this time, from 0 to 1.
    public func splitProgress(at seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        return splitWindow?.progress(atFrame: seconds * Double(preset.fps)) ?? 0
    }

    /// Where a pane sits for a given amount of split.
    public func paneRect(_ pane: Pane, progress: Double) -> NormalizedRect {
        guard layout == .split else {
            return pane == .primary ? .full : NormalizedRect(x: 1, y: 0, width: 0, height: 1)
        }
        let panes = Geometry.panes(layout: .split, canvas: preset.pixelSize, progress: progress)
        switch pane {
        case .primary:
            return panes.primary
        case .secondary:
            return panes.secondary ?? .full
        }
    }

    /// The path a pane takes between two frames. Empty when it does not move.
    func paneKeyframes(_ pane: Pane, from first: Int, to last: Int) -> [RectKeyframe] {
        guard let window = splitWindow, last > first else { return [] }
        let fps = preset.fps
        // One frame of lead-in, so a cut reads as a step and not a slide.
        let ranges = [
            (window.start - 1)...(window.start + window.entrance),
            (window.end - window.exit - 1)...window.end,
        ]
        var frames: Set<Int> = []
        for range in ranges {
            let low = max(range.lowerBound, first)
            let high = min(range.upperBound, last)
            guard low <= high else { continue }
            for frame in low...high { frames.insert(frame) }
        }
        let keys = frames.sorted().map { frame in
            RectKeyframe(
                time: Timebase.seconds(frame, fps: fps),
                rect: paneRect(pane, progress: window.progress(atFrame: Double(frame)))
            )
        }
        guard let rest = keys.first?.rect, keys.contains(where: { $0.rect != rest }) else { return [] }
        return keys
    }
}

extension ProjectStore {
    /// Applies several edits as one change and saves once. Nothing is saved unless every edit succeeds.
    public static func apply(_ edits: [Edit], to project: inout Project) async throws -> ApplyResult {
        let catalog = DiskMediaCatalog(root: project.root)
        var next = project
        var created: [String] = []
        for edit in edits {
            created += try await TimelineEditor.apply(edit, to: &next.timeline, media: catalog).createdIDs
        }
        _ = try save(&next)
        project = next
        return ApplyResult(createdIDs: created)
    }
}

extension StillPlacement {
    /// Where the still sits at a timeline time. A still in a split pane moves with the pane.
    ///
    /// The path holds each keyframe until the next one, the way the video holds each frame.
    public func rect(at time: Double) -> NormalizedRect {
        guard let first = keyframes.first else { return rect }
        var current = first.rect
        for key in keyframes {
            guard time >= key.time - 0.0001 else { break }
            current = key.rect
        }
        return current
    }
}
