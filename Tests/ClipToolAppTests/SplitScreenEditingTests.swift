import CoreGraphics
import XCTest

@testable import ClipToolApp
@testable import ClipToolCore

@MainActor
final class SplitScreenEditingTests: XCTestCase {
    func testSplitScreenStartsAtThePlayheadAndTakesTheNextImport() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        model.currentTime = 0.5

        await model.toggleSplitScreen()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.project?.timeline.layout, .split)
        XCTAssertEqual(model.project?.timeline.splitStart, 0.5)
        XCTAssertEqual(model.destinationTrack, .split)

        await model.importFiles([fixture.movie])
        let timeline = try XCTUnwrap(model.project?.timeline)
        XCTAssertEqual(timeline.split.count, 1)
        let span = try XCTUnwrap(timeline.spans().first { $0.track == .split })
        XCTAssertEqual(span.start, 0.5, accuracy: 0.0001)
        XCTAssertEqual(span.end, 1.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.splitProgress(at: 0.25), 0, "Before the second lane, the frame is whole.")
        XCTAssertEqual(timeline.splitProgress(at: 1.2), 1, "Once the pane has arrived, the frame is split.")

        // The same edit is on disk, so the command line and an agent see it.
        let saved = try ProjectStore.open(at: try XCTUnwrap(model.project?.root))
        XCTAssertEqual(saved.timeline.splitStart, 0.5)
        XCTAssertEqual(saved.timeline.layout, .split)
    }

    func testOneFrameAndBackKeepsWhereTheSplitStarted() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        model.currentTime = 0.5
        await model.toggleSplitScreen()
        await model.importFiles([fixture.movie])
        model.selectSplitHandle()

        await model.toggleSplitScreen()
        XCTAssertEqual(model.project?.timeline.layout, .single)
        XCTAssertEqual(model.destinationTrack, .video)
        XCTAssertNil(model.selectedID)

        model.currentTime = 0.2
        await model.toggleSplitScreen()
        XCTAssertEqual(model.project?.timeline.layout, .split)
        XCTAssertEqual(model.project?.timeline.splitStart, 0.5, "A lane that has clips keeps its start.")
    }

    func testTheMenuCommandMovesTheSplitAndSelectsItsHandle() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        model.currentTime = 0.5
        await model.toggleSplitScreen()
        await model.importFiles([fixture.movie])

        model.currentTime = 0.2
        await model.startSplitAtPlayhead()
        XCTAssertEqual(model.project?.timeline.splitStart, 0.2)
        XCTAssertEqual(model.selectedID, EditorModel.splitHandleID)
        XCTAssertNil(model.selectedClipID)
        XCTAssertEqual(model.splitReadout, "Split in · 0:00 · 0.4s")

        await model.deleteSelected()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.project?.timeline.split.count, 1, "The handle is not a clip, so Delete leaves the lane alone.")
        XCTAssertEqual(model.project?.timeline.video.count, 1)
    }

    func testADraggedStartSnapsToThePlayheadAndToCuts() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        await model.toggleSplitScreen()
        await model.importFiles([fixture.movie])
        model.pixelsPerSecond = 80
        model.currentTime = 0.7

        XCTAssertEqual(model.snappedSplitStart(0.75), 0.7, accuracy: 0.0001, "Within 8 points of the playhead.")
        XCTAssertEqual(model.snappedSplitStart(0.94), 1.0, accuracy: 0.0001, "Within 8 points of the main lane's cut.")
        XCTAssertEqual(model.snappedSplitStart(0.4), 0.4, accuracy: 0.0001, "Nothing nearby.")
        XCTAssertEqual(model.snappedSplitStart(-2), 0)

        model.pendingSplitStart = 0.7
        XCTAssertEqual(model.timelineWithPendingSplit?.spans().first { $0.track == .split }?.start, 0.7)
        XCTAssertEqual(model.project?.timeline.splitStart, 0, "A drag is not saved until it ends.")
        await model.commitSplitStart(0.7)
        XCTAssertNil(model.pendingSplitStart)
        XCTAssertEqual(model.project?.timeline.splitStart, 0.7)
    }

    func testADraggedLengthFitsTheLaneAndCanBecomeACut() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        model.currentTime = 0.5
        await model.toggleSplitScreen()
        await model.importFiles([fixture.movie])
        model.pixelsPerSecond = 80

        // The lane is one second long and runs to the end, so only the entrance moves.
        XCTAssertEqual(model.snappedSplitTransition(0.3), 0.3, accuracy: 0.0001)
        XCTAssertEqual(model.snappedSplitTransition(5), 1, accuracy: 0.0001)
        XCTAssertEqual(model.snappedSplitTransition(0.03), 0)
        XCTAssertEqual(model.snappedSplitTransition(-1), 0)

        model.selectSplitHandle()
        model.pendingSplitTransition = 0
        XCTAssertEqual(model.splitReadout, "Split in · 0:00 · cut")
        await model.commitSplitTransition(0)
        XCTAssertNil(model.pendingSplitTransition)
        XCTAssertEqual(model.project?.timeline.splitTransition, 0)
        XCTAssertEqual(model.project?.timeline.splitWindow?.entrance, 0)
    }

    func testThePreviewFrameStaysOnTheLastFrameAtTheEnd() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        model.currentTime = 0.4
        XCTAssertEqual(model.previewFrame, 12)
        model.currentTime = 1
        XCTAssertEqual(model.previewFrame, 29)
        model.currentTime = -1
        XCTAssertEqual(model.previewFrame, 0)
    }

    func testTheLaneMetricsFollowTheSplitWindow() async throws {
        let fixture = try await SplitFixture()
        defer { fixture.close() }
        let model = fixture.model
        await model.importFiles([fixture.movie])
        await model.importFiles([fixture.movie])
        await model.importFiles([fixture.movie])
        XCTAssertNil(SplitLaneMetrics(model: model), "One frame has no split lane.")

        model.currentTime = 1
        await model.toggleSplitScreen()
        model.pixelsPerSecond = 100
        let empty = try XCTUnwrap(SplitLaneMetrics(model: model))
        XCTAssertEqual(empty.startX, 100, accuracy: 0.01)
        XCTAssertEqual(empty.endX, 100, accuracy: 0.01)
        XCTAssertFalse(empty.canEnter)

        await model.importFiles([fixture.movie])
        let metrics = try XCTUnwrap(SplitLaneMetrics(model: model))
        XCTAssertEqual(metrics.startX, 100, accuracy: 0.01)
        XCTAssertEqual(metrics.endX, 200, accuracy: 0.01)
        XCTAssertEqual(metrics.trailing, 100, accuracy: 0.01, "The main lane runs a second past the split.")
        XCTAssertEqual(metrics.entrance, 40, accuracy: 0.01)
        XCTAssertEqual(metrics.exit, 40, accuracy: 0.01)
        XCTAssertTrue(metrics.canEnter)
        XCTAssertTrue(metrics.canExit)
    }
}

@MainActor
private final class SplitFixture {
    let scratch: URL
    let model = EditorModel()
    let movie: URL

    init() async throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        movie = scratch.appendingPathComponent("tone.mov")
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
        model.newProject(parent: scratch, name: "Edit")
        if model.project == nil {
            throw model.errorMessage.map { NSError(domain: $0, code: 1) } ?? NSError(domain: "SplitScreenEditingTests", code: 1)
        }
    }

    func close() {
        model.closeProject()
        try? FileManager.default.removeItem(at: scratch)
    }
}
