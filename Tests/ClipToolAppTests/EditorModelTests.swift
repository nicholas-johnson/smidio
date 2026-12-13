import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolApp
@testable import ClipToolCore

@MainActor
final class EditorModelTests: XCTestCase {
    func testThePreviewFitsTheFrame() {
        XCTAssertEqual(fittedSize(CGSize(width: 200, height: 100), aspect: 1), CGSize(width: 100, height: 100))
        XCTAssertEqual(fittedSize(CGSize(width: 100, height: 200), aspect: 1), CGSize(width: 100, height: 100))
        XCTAssertEqual(fittedSize(CGSize(width: 1920, height: 1080), aspect: 16.0 / 9.0), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(fittedSize(CGSize(width: 320, height: 180), aspect: 0), CGSize(width: 320, height: 180))
        XCTAssertEqual(fittedSize(.zero, aspect: 1.6), .zero)
    }

    func testTheClockCountsDownTheMinute() {
        XCTAssertEqual(formatClock(0), "0:00")
        XCTAssertEqual(formatClock(65.9), "1:05")
        XCTAssertEqual(formatClock(59.9), "0:59")
        XCTAssertEqual(formatClock(3600), "60:00")
        XCTAssertEqual(formatClock(-4), "0:00")
        XCTAssertEqual(formatClock(.nan), "0:00")
    }

    func testAStillOnAnEmptyTimelineBecomesThePicture() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.importFiles([fixture.image])
        let video = try XCTUnwrap(fixture.model.project?.timeline.video)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(video[0].sourceOut, 5)
        XCTAssertTrue(fixture.model.project?.timeline.overlay.isEmpty == true)
        XCTAssertFalse(fixture.model.canDetachAudio)
        XCTAssertEqual(fixture.model.selectedID, video[0].id)
    }

    func testALaterStillFollowsTheChosenOverlayLane() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.importFiles([fixture.movie])
        fixture.model.destinationTrack = .overlay
        fixture.model.overlayLane = 0
        fixture.model.currentTime = 0.4
        await fixture.model.importFiles([fixture.image])
        let overlay = try XCTUnwrap(fixture.model.project?.timeline.overlay.first)
        XCTAssertEqual(overlay.start, 0.4)
        XCTAssertEqual(overlay.lane, 0)
        XCTAssertEqual(fixture.model.project?.timeline.video.count, 1)

        fixture.model.destinationTrack = .video
        fixture.model.currentTime = 0.4
        await fixture.model.importFiles([fixture.image])
        let parked = try XCTUnwrap(fixture.model.project?.timeline.overlay.last)
        XCTAssertEqual(parked.start, 0)
    }

    func testSplitAtThePlayheadAndDelete() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.importFiles([fixture.movie])
        fixture.model.currentTime = 0
        await fixture.model.splitAtPlayhead()
        XCTAssertEqual(fixture.model.errorMessage, ClipToolError.splitNotInsideClip.description)
        XCTAssertEqual(fixture.model.project?.timeline.video.count, 1)

        fixture.model.errorMessage = nil
        fixture.model.currentTime = 0.5
        await fixture.model.splitAtPlayhead()
        XCTAssertNil(fixture.model.errorMessage)
        XCTAssertEqual(fixture.model.project?.timeline.video.count, 2)

        await fixture.model.deleteSelected()
        XCTAssertNil(fixture.model.selectedID)
        XCTAssertEqual(fixture.model.project?.timeline.video.count, 1)
    }

    func testDetachAudioClearsTheCommand() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.importFiles([fixture.movie])
        XCTAssertTrue(fixture.model.canDetachAudio)
        await fixture.model.detachSelectedAudio()
        XCTAssertEqual(fixture.model.project?.timeline.audio.count, 1)
        XCTAssertFalse(fixture.model.project?.timeline.video[0].attached == true)
        XCTAssertFalse(fixture.model.canDetachAudio)
    }

    func testOverlayLanesFollowTheSelection() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.addOverlayLane()
        XCTAssertEqual(fixture.model.project?.timeline.overlayLanes, 2)
        XCTAssertEqual(fixture.model.overlayLane, 1)
        XCTAssertEqual(fixture.model.destinationTrack, .overlay)
        await fixture.model.removeOverlayLane(1)
        XCTAssertEqual(fixture.model.project?.timeline.overlayLanes, 1)
        XCTAssertEqual(fixture.model.overlayLane, 0)
    }

    func testSeekAndPlayStayInsideTheTimeline() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        fixture.model.togglePlay()
        XCTAssertFalse(fixture.model.isPlaying)

        await fixture.model.importFiles([fixture.image])
        fixture.model.seek(-3)
        XCTAssertEqual(fixture.model.currentTime, 0)
        fixture.model.seek(40)
        XCTAssertEqual(fixture.model.currentTime, 5)
        fixture.model.togglePlay()
        XCTAssertTrue(fixture.model.isPlaying)
        fixture.model.togglePlay()
        XCTAssertFalse(fixture.model.isPlaying)
    }

    func testSwitchingTimelinesResetsThePlayhead() async throws {
        let fixture = try await Fixture()
        defer { fixture.close() }
        await fixture.model.importFiles([fixture.movie])
        fixture.model.currentTime = 0.4
        fixture.model.selectedID = "c1"
        await fixture.model.addTimeline(name: "Shorts", preset: .shorts)
        XCTAssertEqual(fixture.model.project?.active, "Shorts")
        XCTAssertEqual(fixture.model.project?.timeline.preset, .shorts)
        XCTAssertEqual(fixture.model.currentTime, 0)
        XCTAssertNil(fixture.model.selectedID)
        XCTAssertEqual(fixture.model.destinationTrack, .video)

        await fixture.model.useTimeline("Edit")
        XCTAssertEqual(fixture.model.project?.timeline.preset, .youtube)
        XCTAssertEqual(fixture.model.project?.timeline.video.count, 1)
    }

    func testClosingDropsTheProject() async throws {
        let fixture = try await Fixture()
        await fixture.model.importFiles([fixture.movie])
        fixture.model.closeProject()
        XCTAssertNil(fixture.model.project)
        XCTAssertNil(fixture.model.selectedID)
        XCTAssertEqual(fixture.model.currentTime, 0)
        XCTAssertFalse(fixture.model.isPlaying)
        try? FileManager.default.removeItem(at: fixture.scratch)
    }
}

@MainActor
private final class Fixture {
    let scratch: URL
    let model = EditorModel()
    let movie: URL
    let image: URL

    init() async throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        movie = scratch.appendingPathComponent("tone.mov")
        image = scratch.appendingPathComponent("slide.png")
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
        try writePNG(image)
        model.newProject(parent: scratch, name: "Edit")
        if model.project == nil {
            throw model.errorMessage.map { NSError(domain: $0, code: 1) } ?? NSError(domain: "EditorModelTests", code: 1)
        }
    }

    func close() {
        model.closeProject()
        try? FileManager.default.removeItem(at: scratch)
    }

    private func writePNG(_ url: URL) throws {
        guard let context = CGContext(
            data: nil,
            width: 40,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "EditorModelTests", code: 2)
        }
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        guard let image = context.makeImage() else { throw NSError(domain: "EditorModelTests", code: 3) }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "EditorModelTests", code: 4)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "EditorModelTests", code: 5) }
    }
}
