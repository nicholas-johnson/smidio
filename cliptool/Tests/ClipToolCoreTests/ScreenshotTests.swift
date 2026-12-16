import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolCore

final class ScreenshotTests: XCTestCase {
    func testFramesSpreadAcrossTheTimeline() throws {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 2)]
        )
        let times = try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: nil, times: [], count: nil)
        XCTAssertEqual(times, [seconds(7), seconds(22), seconds(37), seconds(52)])

        let midpoint = try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: nil, times: [], count: 1)
        XCTAssertEqual(midpoint, [1])

        let packed = try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: nil, times: [], count: 100)
        XCTAssertEqual(packed.count, ScreenshotPlan.maxCount)
        XCTAssertEqual(packed, packed.sorted())
        XCTAssertEqual(Set(packed).count, packed.count)

        let oneFrame = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 1.0 / 30)]
        )
        let every = try ScreenshotPlan.times(timeline: oneFrame, clipID: nil, at: nil, times: [], count: 8)
        XCTAssertEqual(every, [0])
    }

    func testAClipLimitsTheWindowAndExplicitTimesWin() throws {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [
                VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 1),
                VideoClip(id: "c2", media: "media/b.mp4", sourceIn: 0, sourceOut: 1),
            ]
        )
        let inside = try ScreenshotPlan.times(timeline: timeline, clipID: "c2", at: nil, times: [], count: 1)
        XCTAssertEqual(inside, [1.5])

        let asked = try ScreenshotPlan.times(
            timeline: timeline,
            clipID: nil,
            at: 1,
            times: [0.016, 0.02, 0.02],
            count: 4
        )
        XCTAssertEqual(asked, [0, seconds(1)])

        let one = try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: 0.4, times: [], count: nil)
        XCTAssertEqual(one, [0.4])

        XCTAssertThrowsError(
            try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: 2, times: [], count: nil)
        ) { error in
            XCTAssertEqual(error as? ClipToolError, .timeOutOfRange)
        }
        XCTAssertThrowsError(
            try ScreenshotPlan.times(timeline: timeline, clipID: "missing", at: nil, times: [], count: nil)
        ) { error in
            XCTAssertEqual(error as? ClipToolError, .clipNotFound("missing"))
        }
        XCTAssertThrowsError(
            try ScreenshotPlan.times(
                timeline: Timeline(name: "Empty", preset: .youtube),
                clipID: nil,
                at: nil,
                times: [],
                count: nil
            )
        ) { error in
            XCTAssertEqual(error as? ClipToolError, .emptyTimeline)
        }
        let tooMany = Array(repeating: 0.1, count: ScreenshotPlan.maxExplicit + 1)
        XCTAssertThrowsError(
            try ScreenshotPlan.times(timeline: timeline, clipID: nil, at: nil, times: tooMany, count: nil)
        )
    }

    func testVisibleClipsSkipDetachedAudio() {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 2)],
            overlay: [
                OverlayClip(
                    id: "o1",
                    media: "media/logo.png",
                    start: 0.5,
                    duration: 1,
                    x: 0,
                    y: 0,
                    width: 0.25,
                    height: 0.25
                ),
            ],
            audio: [AudioClip(id: "a1", media: "media/a.mp4", sourceIn: 0, sourceOut: 2, start: 0)]
        )
        XCTAssertEqual(
            ScreenshotPlan.visible(timeline: timeline, at: 0.2).map(\.id),
            ["c1"]
        )
        XCTAssertEqual(
            ScreenshotPlan.visible(timeline: timeline, at: 0.7).map(\.id),
            ["c1", "o1"]
        )
        XCTAssertTrue(ScreenshotPlan.visible(timeline: timeline, at: 2).isEmpty)
    }

    func testJSONShortensLongTimes() throws {
        let shots = ScreenshotSet(fps: 30, frames: [
            ScreenshotFrame(
                time: 7.0 / 30.0,
                timecode: "00:00:00:07",
                file: "screenshots/00-00-00-07.jpg",
                path: "/tmp/00-00-00-07.jpg",
                clips: [ScreenshotCue(id: "c1", track: .video)],
                jpeg: Data()
            ),
        ])
        let json = try shots.json()
        XCTAssertTrue(json.contains("\"time\" : 0.233"))
        XCTAssertFalse(json.contains("0.233333"))
        XCTAssertTrue(json.contains("\"ok\" : true"))
        XCTAssertTrue(json.contains("00:00:00:07"))
    }

    func testCaptureBakesTheOverlayIntoTheTopLeft() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Cut"), preset: .youtube)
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
            audio: false
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        let added = try await ProjectStore.apply(
            .add(track: .overlay, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 0.5, index: nil, start: 0.5),
            to: &project
        )
        let overlayID = try XCTUnwrap(added.createdIDs.first)
        _ = try await ProjectStore.apply(
            .place(id: overlayID, x: 0, y: 0, width: 0.25, height: 0.25),
            to: &project
        )

        let shots = try await Screenshots.capture(project: project, clipID: nil, at: nil, times: [0.2, 0.7], count: nil)
        XCTAssertEqual(shots.frames.map(\.time), [0.2, 0.7])
        XCTAssertEqual(shots.frames.map(\.timecode), ["00:00:00:06", "00:00:00:21"])
        XCTAssertEqual(shots.frames[0].clips.map(\.id), ["c1"])
        XCTAssertEqual(shots.frames[1].clips.map(\.id), ["c1", overlayID])

        let early = try sampleJPEG(shots.frames[0].jpeg, xFraction: 0.5, yFraction: 0.5)
        let lateCorner = try sampleJPEG(shots.frames[1].jpeg, xFraction: 0.05, yFraction: 0.05)
        let earlyCorner = try sampleJPEG(shots.frames[0].jpeg, xFraction: 0.05, yFraction: 0.05)
        XCTAssertGreaterThan(early.g, 150, "The base video should stay green. \(early)")
        XCTAssertLessThan(early.r, 80)
        XCTAssertGreaterThan(lateCorner.r, 180, "Top-left of the late frame should be the red overlay. \(lateCorner)")
        XCTAssertLessThan(lateCorner.g, 80)
        XCTAssertLessThan(earlyCorner.r, 80, "The overlay should not be visible yet. \(earlyCorner)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shots.frames[0].path))

        let source = try XCTUnwrap(CGImageSourceCreateWithData(shots.frames[0].jpeg as CFData, nil))
        let imageSize = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(Double(imageSize.width) / Double(imageSize.height), 16.0 / 9.0, accuracy: 0.02)
    }

    private func seconds(_ frames: Int) -> Double {
        Timebase.seconds(frames, fps: 30)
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

    private func sampleJPEG(_ data: Data, xFraction: Double, yFraction: Double) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create an image context.")
            return (0, 0, 0)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let x = min(width - 1, max(0, Int(Double(width) * xFraction)))
        let y = min(height - 1, max(0, Int(Double(height) * yFraction)))
        let index = y * bytesPerRow + x * 4
        return (pixels[index], pixels[index + 1], pixels[index + 2])
    }
}
