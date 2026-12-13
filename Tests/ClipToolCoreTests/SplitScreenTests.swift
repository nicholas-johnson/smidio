import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolCore

final class SplitScreenTests: XCTestCase {
    /// A three second main clip with a second lane of `split` seconds that begins at `start`.
    private func timeline(
        split: Double,
        start: Double,
        transition: Double = 0.4,
        preset: Preset = .youtube
    ) -> Timeline {
        Timeline(
            name: "Cut",
            preset: preset,
            layout: .split,
            video: [VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 3)],
            split: [VideoClip(id: "c2", media: "media/b.mp4", sourceIn: 0, sourceOut: split)],
            splitStart: start,
            splitTransition: transition
        )
    }

    func testSplitLaneStartsAtSplitStart() async throws {
        let media = SplitCatalog(items: ["media/b.mp4": .video(duration: 4, hasAudio: false)])
        var timeline = timeline(split: 1.5, start: 1)
        let first = try XCTUnwrap(timeline.span(id: "c2"))
        XCTAssertEqual(first.start, 1, accuracy: 0.0001)
        XCTAssertEqual(first.end, 2.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.span(id: "c1")?.start, 0)
        XCTAssertEqual(timeline.duration, 3, accuracy: 0.0001)

        let added = try await TimelineEditor.apply(
            .add(track: .split, media: "media/b.mp4", sourceIn: nil, sourceOut: nil, duration: 1, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        let second = try XCTUnwrap(timeline.span(id: try XCTUnwrap(added.createdIDs.first)))
        XCTAssertEqual(second.start, 2.5, accuracy: 0.0001, "The second lane stays packed after its start.")
        XCTAssertEqual(timeline.duration, 3.5, accuracy: 0.0001)

        _ = try await TimelineEditor.apply(.setLayout(.single), to: &timeline, media: media)
        XCTAssertEqual(timeline.duration, 3, accuracy: 0.0001)
        XCTAssertNil(timeline.splitWindow)
        XCTAssertEqual(timeline.splitStart, 1, "One frame keeps the stored start for the next time.")
    }

    func testProgressEasesInHoldsAndEasesOut() {
        let timeline = timeline(split: 1.5, start: 1)
        XCTAssertEqual(timeline.splitWindow, SplitWindow(start: 30, end: 75, entrance: 12, exit: 12))

        XCTAssertEqual(timeline.splitProgress(atFrame: 0), 0)
        XCTAssertEqual(timeline.splitProgress(atFrame: 29), 0)
        XCTAssertEqual(timeline.splitProgress(atFrame: 30), 0, "The pane starts arriving on the lane's first frame.")
        XCTAssertEqual(timeline.splitProgress(atFrame: 36), 0.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.splitProgress(atFrame: 42), 1)
        XCTAssertEqual(timeline.splitProgress(atFrame: 63), 1)
        XCTAssertEqual(timeline.splitProgress(atFrame: 69), 0.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.splitProgress(atFrame: 75), 0, "The pane is gone when the lane ends.")
        XCTAssertEqual(timeline.splitProgress(atFrame: 89), 0)
        XCTAssertEqual(timeline.splitProgress(at: 1.2), 0.5, accuracy: 0.0001)

        var last = 0.0
        for frame in 30...42 {
            let value = timeline.splitProgress(atFrame: frame)
            XCTAssertGreaterThanOrEqual(value, last)
            last = value
        }
        let early = timeline.splitProgress(atFrame: 31)
        let middle = timeline.splitProgress(atFrame: 36) - timeline.splitProgress(atFrame: 35)
        XCTAssertLessThan(early, middle, "The slide eases in: it moves less in its first frame than at its midpoint.")
    }

    func testNoEntranceAtTheStartAndNoExitAtTheEnd() {
        let whole = timeline(split: 3, start: 0)
        XCTAssertEqual(whole.splitWindow, SplitWindow(start: 0, end: 90, entrance: 0, exit: 0))
        XCTAssertEqual(whole.splitProgress(atFrame: 0), 1)
        XCTAssertEqual(whole.splitProgress(atFrame: 89), 1)

        let late = timeline(split: 2, start: 1)
        XCTAssertEqual(late.splitWindow, SplitWindow(start: 30, end: 90, entrance: 12, exit: 0))
        XCTAssertEqual(late.splitProgress(atFrame: 89), 1)

        let early = timeline(split: 2, start: 0)
        XCTAssertEqual(early.splitWindow, SplitWindow(start: 0, end: 60, entrance: 0, exit: 12))
        XCTAssertEqual(early.splitProgress(atFrame: 0), 1)
        XCTAssertEqual(early.splitProgress(atFrame: 54), 0.5, accuracy: 0.0001)
        XCTAssertEqual(early.splitProgress(atFrame: 60), 0, "The main clip gets the whole frame back.")
    }

    func testLaneShorterThanTwoTransitionsMeetsInTheMiddle() throws {
        let timeline = timeline(split: 0.5, start: 1)
        let window = try XCTUnwrap(timeline.splitWindow)
        XCTAssertEqual(window.start, 30)
        XCTAssertEqual(window.end, 45)
        XCTAssertEqual(window.entrance + window.exit, 15, "The two slides share the lane and do not overlap.")
        XCTAssertEqual(timeline.splitProgress(atFrame: window.start + window.entrance), 1)
        for frame in 31..<45 {
            let value = timeline.splitProgress(atFrame: frame)
            XCTAssertGreaterThan(value, 0)
            XCTAssertLessThanOrEqual(value, 1)
        }
        XCTAssertEqual(timeline.splitProgress(atFrame: 45), 0)
    }

    func testZeroTransitionCuts() {
        let timeline = timeline(split: 1.5, start: 1, transition: 0)
        XCTAssertEqual(timeline.splitWindow, SplitWindow(start: 30, end: 75, entrance: 0, exit: 0))
        XCTAssertEqual(timeline.splitProgress(atFrame: 29), 0)
        XCTAssertEqual(timeline.splitProgress(atFrame: 30), 1)
        XCTAssertEqual(timeline.splitProgress(atFrame: 74), 1)
        XCTAssertEqual(timeline.splitProgress(atFrame: 75), 0)
    }

    func testEmptySecondLaneLeavesTheFrameWhole() {
        var timeline = timeline(split: 1.5, start: 1)
        timeline.split = []
        XCTAssertNil(timeline.splitWindow)
        XCTAssertEqual(timeline.splitProgress(atFrame: 40), 0)
        XCTAssertEqual(timeline.paneRect(.primary, progress: timeline.splitProgress(atFrame: 40)), .full)
    }

    func testTimelinesSavedBeforeSplitTimingDecodeAsBefore() throws {
        let json = """
        {"version":1,"name":"Main","preset":"youtube","layout":"split",
         "video":[{"id":"c1","media":"media/a.mp4","in":0,"out":2}],
         "split":[{"id":"c2","media":"media/b.mp4","in":0,"out":2}],
         "overlay":[]}
        """
        let timeline = try TimelineJSON.decode(Data(json.utf8))
        XCTAssertEqual(timeline.splitStart, 0)
        XCTAssertEqual(timeline.splitTransition, 0.4)
        XCTAssertEqual(timeline.span(id: "c2")?.start, 0)
        XCTAssertEqual(timeline.duration, 2, accuracy: 0.0001)
        for frame in 0..<60 {
            XCTAssertEqual(timeline.splitProgress(atFrame: frame), 1, "Frame \(frame) should be a settled split.")
        }

        var moved = timeline
        moved.splitStart = 1.5
        moved.splitTransition = 0.2
        let decoded = try TimelineJSON.decode(TimelineJSON.data(moved))
        XCTAssertEqual(decoded, moved)
    }

    func testSetSplitSnapsAndClamps() async throws {
        let media = SplitCatalog(items: [:])
        var timeline = timeline(split: 1.5, start: 0)
        _ = try await TimelineEditor.apply(.setSplit(start: 1.02, transition: nil), to: &timeline, media: media)
        XCTAssertEqual(timeline.splitStart, Timebase.seconds(31, fps: 30))
        XCTAssertEqual(timeline.splitTransition, 0.4, "An omitted transition is left alone.")

        _ = try await TimelineEditor.apply(.setSplit(start: nil, transition: 0.25), to: &timeline, media: media)
        XCTAssertEqual(timeline.splitStart, Timebase.seconds(31, fps: 30), "An omitted start is left alone.")
        XCTAssertEqual(timeline.splitTransition, Timebase.seconds(8, fps: 30))

        _ = try await TimelineEditor.apply(.setSplit(start: -3, transition: 99), to: &timeline, media: media)
        XCTAssertEqual(timeline.splitStart, 0)
        XCTAssertEqual(timeline.splitTransition, Timeline.maxSplitTransition)

        do {
            _ = try await TimelineEditor.apply(.setSplit(start: .nan, transition: nil), to: &timeline, media: media)
            XCTFail("A start that is not a number should fail.")
        } catch ClipToolError.io {
        }
        XCTAssertEqual(timeline.layout, .split)
    }

    func testPanesFollowProgress() {
        let landscape = Preset.youtube.pixelSize
        let whole = Geometry.panes(layout: .split, canvas: landscape, progress: 0)
        XCTAssertEqual(whole.primary, .full)
        XCTAssertEqual(whole.secondary, NormalizedRect(x: 1, y: 0, width: 0.5, height: 1), "The second pane waits off the right edge.")
        let half = Geometry.panes(layout: .split, canvas: landscape, progress: 0.5)
        XCTAssertEqual(half.primary, NormalizedRect(x: 0, y: 0, width: 0.75, height: 1))
        XCTAssertEqual(half.secondary, NormalizedRect(x: 0.75, y: 0, width: 0.5, height: 1))
        let settled = Geometry.panes(layout: .split, canvas: landscape, progress: 1)
        XCTAssertEqual(settled.primary, Geometry.panes(layout: .split, canvas: landscape).primary)
        XCTAssertEqual(settled.secondary, NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1))

        let portrait = Preset.shorts.pixelSize
        let stacked = Geometry.panes(layout: .split, canvas: portrait, progress: 0.5)
        XCTAssertEqual(stacked.primary, NormalizedRect(x: 0, y: 0, width: 1, height: 0.75))
        XCTAssertEqual(stacked.secondary, NormalizedRect(x: 0, y: 0.75, width: 1, height: 0.5), "Portrait pushes up from the bottom.")

        let odd = Geometry.panes(layout: .split, canvas: landscape, progress: 0.3331)
        let seam = odd.primary.width * 1920
        XCTAssertEqual(seam, seam.rounded(), accuracy: 0.000001, "The seam sits on a whole pixel.")
        XCTAssertEqual(odd.secondary?.x, odd.primary.width)

        let single = Geometry.panes(layout: .single, canvas: landscape, progress: 0.5)
        XCTAssertEqual(single.primary, .full)
        XCTAssertNil(single.secondary)
    }
}

@MainActor
final class SplitScreenExportTests: XCTestCase {
    private enum Source {
        case still
        case movie(CGSize)
    }

    private enum Expect {
        case green
        case red
        case notRed
    }

    func testLateSplitLaneLeavesNoHoleInTheComposition() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Gap"), preset: .youtube)
        let movie = scratch.appendingPathComponent("green.mov")
        let image = scratch.appendingPathComponent("red.png")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: true
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .split, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 1, index: nil, start: nil),
            to: &project
        )
        // The main clip ends at one second. The second lane does not start until two.
        _ = try await ProjectStore.apply(.setSplit(start: 2, transition: nil), to: &project)

        let build = try await CompositionBuilder.build(project)
        XCTAssertEqual(build.duration, 3, accuracy: 0.001)
        let duration = try await build.composition.load(.duration).seconds
        XCTAssertEqual(duration, 3, accuracy: 0.05)
        var cursor = CMTime.zero
        for instruction in build.videoComposition.instructions {
            XCTAssertEqual(instruction.timeRange.start.seconds, cursor.seconds, accuracy: 0.0001, "Instructions should run back to back.")
            cursor = instruction.timeRange.end
        }
        XCTAssertEqual(cursor.seconds, 3, accuracy: 0.0001)
        let still = try XCTUnwrap(build.stills.first { $0.role == .base })
        XCTAssertEqual(still.start, 2, accuracy: 0.0001)

        let generator = AVAssetImageGenerator(asset: build.composition)
        generator.videoComposition = build.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let hole = try await generator.image(at: CMTime(value: 45, timescale: 30)).image
        let center = sample(hole, xFraction: 0.5, yFraction: 0.5)
        XCTAssertLessThan(Int(center.r) + Int(center.g) + Int(center.b), 60, "The stretch between the lanes should be black.")
    }

    func testLandscapeVideoGivesWayToAStill() async throws {
        try await assertAnimatedSplit(
            preset: .youtube,
            primary: .movie(CGSize(width: 320, height: 240)),
            secondary: .still
        )
    }

    func testLandscapeStillGivesWayToAVideo() async throws {
        try await assertAnimatedSplit(
            preset: .youtube,
            primary: .still,
            secondary: .movie(CGSize(width: 320, height: 240))
        )
    }

    func testPortraitFillStaysInsideItsPane() async throws {
        // A tall main clip fills the top pane and would spill into the bottom one without a crop.
        try await assertAnimatedSplit(
            preset: .shorts,
            primary: .movie(CGSize(width: 240, height: 320)),
            secondary: .movie(CGSize(width: 320, height: 240))
        )
    }

    /// Three seconds of green. Red joins at one second for a second and a half, sliding in and out over 0.4 seconds.
    private func assertAnimatedSplit(preset: Preset, primary: Source, secondary: Source) async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Split"), preset: preset)
        let primaryMedia = try await add(primary, named: "green", red: 0, green: 1, seconds: 3, in: scratch, to: project)
        let secondaryMedia = try await add(secondary, named: "red", red: 1, green: 0, seconds: 2, in: scratch, to: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: primaryMedia, sourceIn: nil, sourceOut: nil, duration: 3, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .split, media: secondaryMedia, sourceIn: nil, sourceOut: nil, duration: 1.5, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(.setSplit(start: 1, transition: 0.4), to: &project)
        XCTAssertEqual(project.timeline.splitWindow, SplitWindow(start: 30, end: 75, entrance: 12, exit: 12))

        let build = try await CompositionBuilder.build(project)
        XCTAssertEqual(build.duration, 3, accuracy: 0.001)
        if case .movie = secondary {
            let name = URL(fileURLWithPath: secondaryMedia).lastPathComponent
            let segments: [AVCompositionTrackSegment] = build.composition.tracks(withMediaType: .video)
                .flatMap { $0.segments ?? [] }
            let placed = segments.first { $0.sourceURL?.lastPathComponent == name }
            XCTAssertEqual(placed?.timeMapping.target.start.seconds ?? -1, 1, accuracy: 0.001, "The second lane's video starts at the split start.")
        }
        let landscape = preset.orientation == .landscape
        for still in build.stills where still.role == .base {
            let isPrimary = still.start < 0.5
            let before = still.rect(at: 0.5)
            let middle = still.rect(at: 1.2)
            let settled = still.rect(at: 1.8)
            if isPrimary {
                XCTAssertEqual(before, .full)
                XCTAssertEqual(landscape ? middle.width : middle.height, 0.75, accuracy: 0.001)
                XCTAssertEqual(landscape ? settled.width : settled.height, 0.5, accuracy: 0.001)
                XCTAssertEqual(still.rect(at: 2.7), .full)
            } else {
                XCTAssertEqual(landscape ? middle.x : middle.y, 0.75, accuracy: 0.001)
                XCTAssertEqual(landscape ? settled.x : settled.y, 0.5, accuracy: 0.001)
            }
        }

        let output = try await Exporter.export(project: project)
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 3, accuracy: 0.15)

        // near and far sit either side of the seam at the midpoint of the slide.
        let near = landscape ? (0.6, 0.5) : (0.5, 0.6)
        let far = landscape ? (0.9, 0.5) : (0.5, 0.9)
        let first = landscape ? (0.25, 0.5) : (0.5, 0.25)
        let second = landscape ? (0.75, 0.5) : (0.5, 0.75)

        let before = try await frame(asset, at: 15)
        expect(before, near, .green, "Before the split, the main clip has the frame.")
        expect(before, far, .notRed, "Before the split, the second pane is off screen.")

        let entering = try await frame(asset, at: 36)
        expect(entering, near, .green, "Halfway in, the main clip still covers three quarters.")
        expect(entering, far, .red, "Halfway in, the second pane covers the last quarter.")

        let settled = try await frame(asset, at: 55)
        expect(settled, first, .green, "Settled, the first pane is the main clip.")
        expect(settled, second, .red, "Settled, the second pane is the second lane.")
        expect(settled, near, .red, "Settled, the main clip stays out of the second pane.")

        let leaving = try await frame(asset, at: 69)
        expect(leaving, near, .green, "Halfway out, the main clip covers three quarters again.")
        expect(leaving, far, .red, "Halfway out, the second pane is still leaving.")

        let after = try await frame(asset, at: 82)
        expect(after, near, .green, "After the split, the main clip has the frame back.")
        expect(after, far, .notRed, "After the split, the second pane is gone.")
    }

    private func add(
        _ source: Source,
        named name: String,
        red: CGFloat,
        green: CGFloat,
        seconds: Double,
        in scratch: URL,
        to project: Project
    ) async throws -> String {
        switch source {
        case .still:
            let url = scratch.appendingPathComponent("\(name).png")
            try writePNG(url, red: red, green: green, blue: 0)
            return try ProjectStore.importMedia(from: url, into: project)
        case .movie(let size):
            let url = scratch.appendingPathComponent("\(name).mov")
            try await SolidMovie.write(
                url: url,
                size: size,
                seconds: seconds,
                fps: 30,
                red: red,
                green: green,
                blue: 0,
                audio: false
            )
            return try ProjectStore.importMedia(from: url, into: project)
        }
    }

    private func expect(
        _ image: CGImage,
        _ point: (Double, Double),
        _ expected: Expect,
        _ message: String,
        line: UInt = #line
    ) {
        let color = sample(image, xFraction: point.0, yFraction: point.1)
        let report = "\(message) Got rgb \(color.r) \(color.g) \(color.b) at \(point.0), \(point.1)."
        switch expected {
        case .green:
            XCTAssertGreaterThan(color.g, 150, report, line: line)
            XCTAssertLessThan(color.r, 80, report, line: line)
        case .red:
            XCTAssertGreaterThan(color.r, 180, report, line: line)
            XCTAssertLessThan(color.g, 80, report, line: line)
        case .notRed:
            XCTAssertLessThan(color.r, 80, report, line: line)
        }
    }

    private func makeScratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writePNG(_ url: URL, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
        guard let context = CGContext(
            data: nil,
            width: 80,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create an image context.")
            return
        }
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        let image = try XCTUnwrap(context.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func frame(_ asset: AVAsset, at frameIndex: Int) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = try await generator.image(at: CMTime(value: CMTimeValue(frameIndex), timescale: 30))
        return result.image
    }

    private func sample(_ image: CGImage, xFraction: Double, yFraction: Double) -> (r: UInt8, g: UInt8, b: UInt8) {
        guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let channels = max(image.bitsPerPixel / 8, 4)
        let x = min(image.width - 1, max(0, Int(Double(image.width) * xFraction)))
        let y = min(image.height - 1, max(0, Int(Double(image.height) * yFraction)))
        let index = y * image.bytesPerRow + x * channels
        // AVAssetImageGenerator returns little-endian BGRA.
        return (ptr[index + 2], ptr[index + 1], ptr[index])
    }
}

private struct SplitCatalog: MediaCatalog {
    var items: [String: MediaKind]

    func kind(of relativePath: String) async throws -> MediaKind {
        guard let kind = items[relativePath] else { throw ClipToolError.mediaNotFound(relativePath) }
        return kind
    }
}
