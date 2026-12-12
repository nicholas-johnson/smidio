import SwiftUI
import SmidioCore

struct TimelineView: View {
    @Bindable var model: EditorModel
    @State private var zoomBase: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Timeline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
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
                ScrollView(.horizontal) {
                    let width = contentWidth(minimum: geo.size.width)
                    VStack(spacing: 6) {
                        ruler
                            .frame(width: width, height: 28)
                            .contentShape(Rectangle())
                            .gesture(seekGesture)
                        lane(title: "Overlay", track: .overlay, width: width)
                        lane(title: laneTitle(.video), track: .video, width: width)
                        if model.project?.timeline.layout == .split {
                            lane(title: laneTitle(.split), track: .split, width: width)
                        }
                        lane(title: "Audio", track: .audio, width: width)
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
            }
            .background(Color(red: 0.08, green: 0.08, blue: 0.09))
            .gesture(zoomGesture)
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

    private func lane(title: String, track: Track, width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            model.destinationTrack == track && track != .overlay && track != .audio
                                ? Color.white.opacity(0.45)
                                : Color.clear,
                            lineWidth: 1
                        )
                )
                .contentShape(Rectangle())
                .gesture(seek(on: track))
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
                .padding(.leading, 6)
            ForEach(spans(track), id: \.id) { span in
                clipView(span)
                    .offset(x: CGFloat(span.start) * model.pixelsPerSecond)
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
                if span.track == .video || span.track == .split {
                    model.destinationTrack = span.track
                }
            },
            onMove: { delta in commitMove(span, delta: delta) },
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

    private func seek(on track: Track) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if track == .video || track == .split {
                    model.destinationTrack = track
                }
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

    private func spans(_ track: Track) -> [ClipSpan] {
        model.project?.timeline.spans().filter { $0.track == track } ?? []
    }

    private func contentWidth(minimum: CGFloat) -> CGFloat {
        let seconds = max(model.duration, 8)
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

    private func commitMove(_ span: ClipSpan, delta: CGFloat) {
        let seconds = delta / model.pixelsPerSecond
        if span.track == .audio {
            Task {
                await model.perform(.shift(id: span.id, start: span.start + seconds, duration: nil), name: "Move")
            }
            return
        }
        if span.track == .overlay {
            Task {
                await model.perform(.shift(id: span.id, start: span.start + seconds, duration: nil), name: "Move")
            }
            return
        }
        let video = spans(span.track)
        let mid = (span.start + span.end) / 2 * model.pixelsPerSecond + delta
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
                let length = span.end - span.start
                Task {
                    await model.perform(
                        .shift(id: span.id, start: span.start + seconds, duration: length - seconds),
                        name: "Trim"
                    )
                }
            case .trailing:
                let length = span.end - span.start
                Task {
                    await model.perform(
                        .shift(id: span.id, start: span.start, duration: length + seconds),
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
    var onMove: (CGFloat) -> Void
    var onTrimLeading: (CGFloat) -> Void
    var onTrimTrailing: (CGFloat) -> Void

    @State private var offset: CGFloat = 0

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
        .offset(x: offset)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { offset = $0.translation.width }
                .onEnded { value in
                    offset = 0
                    onMove(value.translation.width)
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
