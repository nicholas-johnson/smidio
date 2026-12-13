import SwiftUI
import ClipToolCore

/// Where the second lane's split starts, ends, and animates, in timeline points. It follows a drag in progress.
struct SplitLaneMetrics {
    /// Where the split starts.
    var startX: CGFloat
    /// Where the second lane's last clip ends. Equal to `startX` while the lane is empty.
    var endX: CGFloat
    /// Width of the gap after the second lane, where the main clip has the frame back.
    var trailing: CGFloat
    /// Width of the slide in. Zero for a cut, or when the split opens the timeline.
    var entrance: CGFloat
    /// Width of the slide out. Zero for a cut, or when the split runs to the end.
    var exit: CGFloat
    /// The second pane arrives after the timeline starts, so it can slide in.
    var canEnter: Bool
    /// The second pane leaves before the timeline ends, so it can slide out.
    var canExit: Bool
    var entranceSeconds: Double
    var exitSeconds: Double

    @MainActor
    init?(model: EditorModel) {
        guard let timeline = model.timelineWithPendingSplit, timeline.layout == .split else { return nil }
        let fps = timeline.preset.fps
        let scale = model.pixelsPerSecond
        startX = CGFloat(max(0, timeline.splitStart) * scale)
        guard let window = timeline.splitWindow else {
            endX = startX
            trailing = 0
            entrance = 0
            exit = 0
            canEnter = false
            canExit = false
            entranceSeconds = 0
            exitSeconds = 0
            return
        }
        let total = Timebase.frames(timeline.duration, fps: fps)
        startX = CGFloat(Timebase.seconds(window.start, fps: fps) * scale)
        endX = CGFloat(Timebase.seconds(window.end, fps: fps) * scale)
        trailing = CGFloat(Timebase.seconds(max(0, total - window.end), fps: fps) * scale)
        entranceSeconds = Timebase.seconds(window.entrance, fps: fps)
        exitSeconds = Timebase.seconds(window.exit, fps: fps)
        entrance = CGFloat(entranceSeconds * scale)
        exit = CGFloat(exitSeconds * scale)
        canEnter = window.start > 0
        canExit = window.end < total
    }
}

/// Behind the second lane's clips: hatching wherever the main clip has the whole frame.
struct SplitLaneBackdrop: View {
    @Bindable var model: EditorModel

    var body: some View {
        if let metrics = SplitLaneMetrics(model: model) {
            ZStack(alignment: .leading) {
                if metrics.startX >= 1 {
                    FullFrameGap(width: metrics.startX)
                }
                if metrics.trailing >= 1 {
                    FullFrameGap(width: metrics.trailing)
                        .offset(x: metrics.endX)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .allowsHitTesting(false)
        }
    }
}

/// A stretch of the second lane with nothing in it, so the frame is not split there.
private struct FullFrameGap: View {
    var width: CGFloat

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 9
            }
            context.stroke(path, with: .color(.white.opacity(0.09)), lineWidth: 1)
        }
        .frame(width: width, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if width >= 84 {
                Text("Full frame")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .padding(.leading, 8)
            }
        }
    }
}

/// In front of the second lane's clips: the Split in handle, and a ramp at each end showing how long the pane takes to slide.
struct SplitLaneControls: View {
    @Bindable var model: EditorModel
    @State private var startBase: Double?
    @State private var transitionBase: Double?

    private static let tabWidth: CGFloat = 12
    private static let labelWidth: CGFloat = 46
    private static let knobSize: CGFloat = 12

    var body: some View {
        if let metrics = SplitLaneMetrics(model: model) {
            ZStack(alignment: .leading) {
                if metrics.entrance >= 1 {
                    SplitRamp(rising: true)
                        .frame(width: metrics.entrance, height: 48)
                        .offset(x: metrics.startX)
                        .allowsHitTesting(false)
                }
                if metrics.exit >= 1 {
                    SplitRamp(rising: false)
                        .frame(width: metrics.exit, height: 48)
                        .offset(x: metrics.endX - metrics.exit)
                        .allowsHitTesting(false)
                }
                if metrics.canEnter {
                    knob(base: metrics.entranceSeconds, direction: 1)
                        .offset(x: metrics.startX + metrics.entrance - Self.knobSize / 2)
                }
                if metrics.canExit {
                    knob(base: metrics.exitSeconds, direction: -1)
                        .offset(x: metrics.endX - metrics.exit - Self.knobSize / 2)
                }
                handle(metrics)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var selected: Bool {
        model.selectedID == EditorModel.splitHandleID
    }

    private var startSeconds: Double {
        model.timelineWithPendingSplit?.splitStart ?? 0
    }

    /// The flag at the split start. It sits in the gap before the split, or at the top corner when the split opens the timeline.
    private func handle(_ metrics: SplitLaneMetrics) -> some View {
        let inGap = metrics.startX >= Self.tabWidth
        let labeled = metrics.startX >= 150
        let width = Self.tabWidth + (labeled ? Self.labelWidth : 0)
        return HStack(spacing: 0) {
            if labeled {
                Text("Split in")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(selected ? 0.95 : 0.7))
                    .lineLimit(1)
                    .frame(width: Self.labelWidth - 4, alignment: .trailing)
                    .padding(.trailing, 4)
            }
            ZStack {
                UnevenRoundedRectangle(
                    topLeadingRadius: 4,
                    bottomLeadingRadius: inGap ? 4 : 0,
                    bottomTrailingRadius: inGap ? 0 : 4,
                    topTrailingRadius: 0
                )
                .fill(selected ? Color.white : Color(red: 0.55, green: 0.9, blue: 0.86))
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.black.opacity(0.7))
            }
            .frame(width: Self.tabWidth, height: inGap ? 48 : 16)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let base = startBase ?? model.project?.timeline.splitStart ?? 0
                    startBase = base
                    model.selectSplitHandle()
                    model.pendingSplitStart = model.snappedSplitStart(
                        base + Double(value.translation.width) / model.pixelsPerSecond
                    )
                }
                .onEnded { _ in
                    startBase = nil
                    guard let landed = model.pendingSplitStart else { return }
                    Task { await model.commitSplitStart(landed) }
                }
        )
        .onTapGesture { model.selectSplitHandle() }
        .help("Split in at \(formatClock(startSeconds)). Drag to move where the split screen starts. It snaps to the playhead and to cuts.")
        // Only the flag takes clicks. The rest of the lane's height stays with the clip underneath.
        .frame(width: width, height: 48, alignment: .top)
        .offset(x: inGap ? metrics.startX - width : 0)
    }

    /// The grip on a ramp's inner edge. Dragging it away from the lane's end makes the slide longer.
    private func knob(base: Double, direction: Double) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
            .frame(width: Self.knobSize - 3, height: Self.knobSize - 3)
            .frame(width: Self.knobSize, height: Self.knobSize + 2)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = transitionBase ?? base
                        transitionBase = start
                        model.selectSplitHandle()
                        model.pendingSplitTransition = model.snappedSplitTransition(
                            start + direction * Double(value.translation.width) / model.pixelsPerSecond
                        )
                    }
                    .onEnded { _ in
                        transitionBase = nil
                        guard let landed = model.pendingSplitTransition else { return }
                        Task { await model.commitSplitTransition(landed) }
                    }
            )
            .onTapGesture { model.selectSplitHandle() }
            .help("How long the second pane takes to slide. Drag to change it. Drag it to the edge for a cut.")
            // Only the grip takes clicks. It sits under the ramp's inner edge.
            .frame(width: Self.knobSize, height: 48, alignment: .bottom)
    }
}

/// The wedge over a clip's edge that shows the pane sliding in or out.
private struct SplitRamp: View {
    var rising: Bool

    var body: some View {
        Canvas { context, size in
            let low = CGPoint(x: rising ? 0 : size.width, y: size.height)
            let high = CGPoint(x: rising ? size.width : 0, y: 0)
            var wedge = Path()
            wedge.move(to: low)
            wedge.addLine(to: high)
            wedge.addLine(to: CGPoint(x: high.x, y: size.height))
            wedge.closeSubpath()
            context.fill(wedge, with: .color(.white.opacity(0.2)))
            var edge = Path()
            edge.move(to: low)
            edge.addLine(to: high)
            edge.addLine(to: CGPoint(x: high.x, y: size.height))
            context.stroke(edge, with: .color(.white.opacity(0.75)), lineWidth: 1)
        }
    }
}
