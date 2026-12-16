import SwiftUI
import ClipToolCore

/// The lane view: video, split, overlays, and detached audio. Tapping a lane name chooses where the next import lands.
struct TimelineView: View {
    @Bindable var model: EditorModel
    @State private var zoomBase: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Timeline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Button("Add Overlay") {
                    Task { await model.addOverlayLane() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled((model.project?.timeline.overlayLanes ?? 1) >= Timeline.maxOverlayLanes)
                .help("Add an overlay track. Higher tracks draw in front.")
                Slider(value: $model.pixelsPerSecond, in: 24...360)
                    .frame(width: 160)
                Text("\(Int(model.pixelsPerSecond)) px/s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            GeometryReader { geo in
                let labelWidth: CGFloat = 120
                HStack(alignment: .top, spacing: 0) {
                    labels
                        .frame(width: labelWidth)
                    ScrollView(.horizontal) {
                        timeline(width: contentWidth(minimum: max(0, geo.size.width - labelWidth)))
                    }
                    .frame(width: max(0, geo.size.width - labelWidth))
                }
            }
            .background(Color(red: 0.08, green: 0.08, blue: 0.09))
            .gesture(zoomGesture)
        }
    }

    private var overlayLaneOrder: [Int] {
        let count = max(1, model.project?.timeline.overlayLanes ?? 1)
        return Array((0..<count).reversed())
    }

    private var labels: some View {
        VStack(spacing: 6) {
            Color.clear.frame(height: 28)
            ForEach(overlayLaneOrder, id: \.self) { lane in
                trackLabel(
                    title: overlayTitle(lane),
                    track: .overlay,
                    lane: lane,
                    removable: overlayLaneOrder.count > 1 && overlayIsEmpty(lane)
                )
            }
            trackLabel(title: laneTitle(.video), track: .video, lane: 0, removable: false)
            if model.project?.timeline.layout == .split {
                trackLabel(title: laneTitle(.split), track: .split, lane: 0, removable: false)
            }
            trackLabel(title: "Audio", track: .audio, lane: 0, removable: false)
        }
        .padding(.leading, 8)
    }

    private func timeline(width: CGFloat) -> some View {
        VStack(spacing: 6) {
            ruler
                .frame(width: width, height: 28)
                .contentShape(Rectangle())
                .gesture(seekGesture)
            ForEach(overlayLaneOrder, id: \.self) { lane in
                laneView(track: .overlay, lane: lane, width: width)
            }
            laneView(track: .video, lane: 0, width: width)
            if model.project?.timeline.layout == .split {
                laneView(track: .split, lane: 0, width: width)
            }
            laneView(track: .audio, lane: 0, width: width)
        }
        .frame(width: width, alignment: .leading)
        .overlay(alignment: .topLeading) {
            Rectangle()
                .fill(Color(red: 0.95, green: 0.33, blue: 0.31))
                .frame(width: 1)
                .padding(.top, 18)
                .offset(x: CGFloat(model.currentTime) * model.pixelsPerSecond)
                .allowsHitTesting(false)
        }
    }

    private func trackLabel(title: String, track: Track, lane: Int, removable: Bool) -> some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(isTarget(track: track, lane: lane) ? Color.white : Color.white.opacity(0.45))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { select(track: track, lane: lane) }
            if removable {
                Button {
                    Task { await model.removeOverlayLane(lane) }
                } label: {
                    Image(systemName: "minus")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.45))
                .help("Remove this empty overlay")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isTarget(track: track, lane: lane) ? Color.white.opacity(0.08) : Color.clear)
        )
    }

    private func overlayTitle(_ lane: Int) -> String {
        if overlayLaneOrder.count == 1 { return "Overlay" }
        return "Overlay \(lane + 1)"
    }

    private func overlayIsEmpty(_ lane: Int) -> Bool {
        guard let overlay = model.project?.timeline.overlay else { return true }
        return !overlay.contains { $0.lane == lane }
    }

    private func isTarget(track: Track, lane: Int) -> Bool {
        switch track {
        case .overlay:
            model.destinationTrack == .overlay && model.overlayLane == lane
        case .audio:
            false
        case .video, .split:
            model.destinationTrack == track
        }
    }

    private func select(track: Track, lane: Int) {
        guard track != .audio else { return }
        model.destinationTrack = track
        if track == .overlay {
            model.overlayLane = lane
        }
    }

    private var ruler: some View {
        Canvas { context, size in
            let step = tickStep
            var time = 0.0
            let last = max(model.duration, 1)
            while time <= last + 0.001 {
                let x = time * model.pixelsPerSecond
                var path = Path()
                path.move(to: CGPoint(x: x, y: 16))
                path.addLine(to: CGPoint(x: x, y: 28))
                context.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 1)
                context.draw(
                    Text(formatClock(time))
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.7)),
                    at: CGPoint(x: x + 4, y: 8),
                    anchor: .leading
                )
                time += step
            }
        }
    }

    private func laneView(track: Track, lane: Int, width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            isTarget(track: track, lane: lane) ? Color.white.opacity(0.45) : Color.clear,
                            lineWidth: 1
                        )
                )
                .contentShape(Rectangle())
                .gesture(seek(on: track, lane: lane))
            if track == .split {
                SplitLaneBackdrop(model: model)
            }
            ForEach(spans(track, lane: lane), id: \.id) { span in
                clipView(span)
                    .offset(x: CGFloat(span.start) * model.pixelsPerSecond)
            }
            if track == .split {
                SplitLaneControls(model: model)
            }
        }
        .frame(width: width, height: 52)
    }

    private func clipView(_ span: ClipSpan) -> some View {
        let width = max(CGFloat(span.end - span.start) * model.pixelsPerSecond, 14)
        let media = mediaName(span.id)
        return ClipBlock(
            title: media,
            width: width,
            color: clipColor(span.track),
            selected: model.selectedID == span.id,
            onSelect: {
                model.selectedID = span.id
                select(track: span.track, lane: span.lane)
            },
            onMove: { translation in commitMove(span, translation: translation) },
            onTrimLeading: { delta in commitTrim(span, edge: .leading, delta: delta) },
            onTrimTrailing: { delta in commitTrim(span, edge: .trailing, delta: delta) }
        )
    }

    private var seekGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                model.seek(Double(value.location.x) / model.pixelsPerSecond)
            }
    }

    private func seek(on track: Track, lane: Int) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                select(track: track, lane: lane)
                model.seek(Double(value.location.x) / model.pixelsPerSecond)
            }
    }

    private func laneTitle(_ track: Track) -> String {
        let split = model.project?.timeline.layout == .split
        let portrait = model.project?.timeline.preset.orientation == .portrait
        switch track {
        case .overlay:
            return "Overlay"
        case .video:
            if !split { return "Video" }
            return portrait ? "Top" : "Left"
        case .split:
            return portrait ? "Bottom" : "Right"
        case .audio:
            return "Audio"
        }
    }

    private func clipColor(_ track: Track) -> Color {
        switch track {
        case .video:
            Color(red: 0.29, green: 0.47, blue: 0.82)
        case .split:
            Color(red: 0.18, green: 0.62, blue: 0.58)
        case .overlay:
            Color(red: 0.86, green: 0.55, blue: 0.22)
        case .audio:
            Color(red: 0.52, green: 0.38, blue: 0.78)
        }
    }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if zoomBase == nil { zoomBase = model.pixelsPerSecond }
                let next = (zoomBase ?? model.pixelsPerSecond) * value
                model.pixelsPerSecond = min(360, max(24, next))
            }
            .onEnded { _ in
                zoomBase = nil
            }
    }

    private func spans(_ track: Track, lane: Int) -> [ClipSpan] {
        // The second lane follows its split start while that is being dragged.
        let timeline = track == .split ? model.timelineWithPendingSplit : model.project?.timeline
        return timeline?.spans().filter { span in
            span.track == track && (track != .overlay || span.lane == lane)
        } ?? []
    }

    private func contentWidth(minimum: CGFloat) -> CGFloat {
        let seconds = max(model.duration, model.timelineWithPendingSplit?.duration ?? 0, 8)
        return max(minimum, CGFloat(seconds) * model.pixelsPerSecond + 48)
    }

    private var tickStep: Double {
        if model.pixelsPerSecond >= 140 { return 1 }
        if model.pixelsPerSecond >= 60 { return 2 }
        return 5
    }

    private func mediaName(_ id: String) -> String {
        guard let path = model.project?.timeline.mediaPath(id: id) else { return id }
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func commitMove(_ span: ClipSpan, translation: CGSize) {
        let seconds = translation.width / model.pixelsPerSecond
        if span.track == .audio {
            Task {
                await model.perform(.shift(id: span.id, start: span.start + seconds, duration: nil, lane: nil), name: "Move")
            }
            return
        }
        if span.track == .overlay {
            let rowDelta = Int((translation.height / 58).rounded())
            let laneCount = model.project?.timeline.overlayLanes ?? 1
            let lane = min(max(0, span.lane - rowDelta), max(0, laneCount - 1))
            Task {
                await model.perform(
                    .shift(
                        id: span.id,
                        start: span.start + seconds,
                        duration: nil,
                        lane: lane == span.lane ? nil : lane
                    ),
                    name: "Move"
                )
            }
            return
        }
        let video = spans(span.track, lane: 0)
        let mid = (span.start + span.end) / 2 * model.pixelsPerSecond + translation.width
        var index = 0
        for other in video where other.id != span.id {
            let otherMid = (other.start + other.end) / 2 * model.pixelsPerSecond
            if mid > otherMid { index += 1 }
        }
        let current = video.firstIndex { $0.id == span.id } ?? index
        guard index != current else { return }
        Task { await model.perform(.reorder(id: span.id, index: index), name: "Reorder") }
    }

    private enum Edge { case leading, trailing }

    private func commitTrim(_ span: ClipSpan, edge: Edge, delta: CGFloat) {
        let seconds = delta / model.pixelsPerSecond
        if span.track == .audio {
            guard let clip = model.project?.timeline.audio.first(where: { $0.id == span.id }) else { return }
            switch edge {
            case .leading:
                Task {
                    await model.perform(
                        .trim(id: clip.id, sourceIn: clip.sourceIn + seconds, sourceOut: nil, duration: nil),
                        name: "Trim"
                    )
                }
            case .trailing:
                Task {
                    await model.perform(
                        .trim(id: clip.id, sourceIn: nil, sourceOut: clip.sourceOut + seconds, duration: nil),
                        name: "Trim"
                    )
                }
            }
            return
        }
        if span.track == .overlay {
            switch edge {
            case .leading:
                if let movie = model.project?.timeline.overlay.first(where: { $0.id == span.id && $0.isMovie }) {
                    let delta = max(seconds, -min(movie.sourceIn, span.start))
                    Task {
                        await model.perform([
                            .trim(id: span.id, sourceIn: movie.sourceIn + delta, sourceOut: nil, duration: nil),
                            .shift(id: span.id, start: span.start + delta, duration: nil, lane: nil)
                        ], name: "Trim")
                    }
                    return
                }
                let length = span.end - span.start
                Task {
                    await model.perform(
                        .shift(id: span.id, start: span.start + seconds, duration: length - seconds, lane: nil),
                        name: "Trim"
                    )
                }
            case .trailing:
                let length = span.end - span.start
                Task {
                    await model.perform(
                        .shift(id: span.id, start: span.start, duration: length + seconds, lane: nil),
                        name: "Trim"
                    )
                }
            }
            return
        }
        let clips = span.track == .split ? model.project?.timeline.split : model.project?.timeline.video
        guard let clip = clips?.first(where: { $0.id == span.id }) else { return }
        switch edge {
        case .leading:
            Task {
                await model.perform(
                    .trim(id: clip.id, sourceIn: clip.sourceIn + seconds, sourceOut: nil, duration: nil),
                    name: "Trim"
                )
            }
        case .trailing:
            Task {
                await model.perform(
                    .trim(id: clip.id, sourceIn: nil, sourceOut: clip.sourceOut + seconds, duration: nil),
                    name: "Trim"
                )
            }
        }
    }
}

private struct ClipBlock: View {
    var title: String
    var width: CGFloat
    var color: Color
    var selected: Bool
    var onSelect: () -> Void
    var onMove: (CGSize) -> Void
    var onTrimLeading: (CGFloat) -> Void
    var onTrimTrailing: (CGFloat) -> Void

    @State private var offset: CGSize = .zero

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(color)
            Text(title)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
        }
        .frame(width: width, height: 48)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(selected ? Color.white : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
        )
        .offset(offset)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { offset = $0.translation }
                .onEnded { value in
                    offset = .zero
                    onMove(value.translation)
                }
        )
        .onTapGesture { onSelect() }
        .overlay(alignment: .leading) { handle(onTrimLeading) }
        .overlay(alignment: .trailing) { handle(onTrimTrailing) }
    }

    private func handle(_ action: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .frame(width: 10, height: 48)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onEnded { action($0.translation.width) }
            )
    }
}
