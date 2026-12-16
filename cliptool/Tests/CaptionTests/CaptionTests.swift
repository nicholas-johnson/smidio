import AVFoundation
import ClipToolCore
import XCTest

@testable import clip_captions_tool

final class CaptionTests: XCTestCase {
    func testGroupingAndRepeatedAudio() throws {
        let media = "media/narration.wav"
        let timeline = Timeline(
            name: "Cut", preset: .youtube,
            audio: [
                AudioClip(id: "a1", media: media, sourceIn: 1, sourceOut: 4, start: 0),
                AudioClip(id: "a2", media: media, sourceIn: 1, sourceOut: 3, start: 0.5),
            ])
        let target = try XCTUnwrap(Transcripts.targets(in: timeline, clipID: nil, media: nil).first)
        let words = ["One.", "Two", "Three", "Four"].enumerated().map { index, text in
            let start = [1.0, 1.3, 1.6, 3.2][index]
            return SpokenWord(text: text, start: start, end: start + 0.2, confidence: 1)
        }
        let placed = Transcripts.assemble(
            timeline: timeline, parts: [(target, [SpokenSegment(words: words)])])
        let groups = groupWords(placed.words, settings: Settings())
        XCTAssertEqual(groups.map(\.start), [0, 0.3, 0.5, 0.8, 2.2])
        XCTAssertEqual(groups.map(\.words.count), [1, 2, 1, 2, 1])
        let fixed = groupWords(placed.words, settings: Settings(mode: "fixed", maxWords: 2))
        XCTAssertEqual(fixed.first?.words.count, 2)
    }

    func testSharedEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try ProjectStore.create(at: root, preset: .youtube)
        let first = try Workspace(root.path)
        let media = "media/test.mov"
        let word = try XCTUnwrap(
            first.edit(["media": media, "action": "insert", "text": "old", "start": "1", "end": "2"])
                .first)
        try ProjectStore.addTimeline(named: "Second", preset: .shorts, to: &project)
        let second = try Workspace(root.path)
        _ = try second.edit([
            "media": media, "action": "update", "id": word.id, "text": "corrected", "start": "1.5",
        ])
        XCTAssertEqual(try first.edit(["media": media]).first?.text, "corrected")
        XCTAssertThrowsError(
            try first.edit(["media": media, "action": "update", "id": word.id, "end": "0"]))
        XCTAssertTrue(try second.edit(["media": media, "action": "delete", "id": word.id]).isEmpty)
    }

    @MainActor func testTransparentMovieAndPreview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try ProjectStore.create(at: root, preset: .youtube)
        let media = "media/base.mov"
        try await SolidMovie.write(
            url: root.appendingPathComponent(media), size: CGSize(width: 320, height: 180), seconds: 1,
            fps: 30, red: 0, green: 0, blue: 1, audio: true)
        _ = try await ProjectStore.apply(
            .add(
                track: .video, media: media, sourceIn: nil, sourceOut: nil, duration: nil, index: nil,
                start: nil), to: &project)
        let w = try Workspace(root.path)
        _ = try w.edit([
            "media": media, "action": "insert", "text": "<Hello>", "start": "0", "end": "0.8",
        ])
        let preview = try await w.render(["at": "0.1"], preview: true)
        XCTAssertEqual(preview["status"] as? String, "missing")
        XCTAssertEqual(try ProjectStore.open(at: root).timeline, project.timeline)
        let output = try await w.render([:], preview: false)
        let movie = try XCTUnwrap(output["media"] as? String)
        let asset = AVURLAsset(url: root.appendingPathComponent(movie))
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.001)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let image = try await generator.image(at: CMTime(value: 3, timescale: 30)).image
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 1280,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        let bytes = UnsafeBufferPointer<UInt8>(
            start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 320 * 180 * 4)
        let alpha = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
        XCTAssertEqual(alpha.first, 0)
        XCTAssertGreaterThan(alpha.max() ?? 0, 200)
        _ = try await ProjectStore.apply(
            .add(
                track: .overlay, media: movie, sourceIn: nil, sourceOut: nil, duration: nil, index: nil,
                start: nil), to: &project)
        let updated = try Workspace(root.path)
        XCTAssertTrue(updated.project.timeline.overlay.isEmpty)
        let groups = try await updated.groups([:], generate: false)
        XCTAssertEqual(updated.status(try updated.signature(groups)), "current")
        try "body { color:red }".write(to: updated.styleURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(updated.status(try updated.signature(groups)), "stale")
    }
}
