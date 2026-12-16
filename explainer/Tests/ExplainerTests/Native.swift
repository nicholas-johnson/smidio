import AVFoundation
import AppKit
import XCTest

@testable import ExplainerCore

final class NativeTests: XCTestCase {
    @MainActor func testCapture() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data(
            """
            <style>body{margin:0}div{width:160px;height:180px;background:rgba(255,0,0,.5)}</style>
            <div></div><script src="a.js"></script>
            """.utf8
        ).write(to: root.appendingPathComponent("index.html"))
        try Data(
            "window.render = s => document.querySelector('div').style.marginLeft = (160*s.progress)+'px'"
                .utf8
        ).write(to: root.appendingPathComponent("a.js"))
        for transparent in [true, false] {
            let s = Settings(width: 320, height: 180, fps: 30, frames: 6, transparent: transparent)
            let scene = Scene(root: root, settings: s)
            defer { scene.close() }
            try await scene.open()
            let url = root.appendingPathComponent("\(transparent).mov")
            try await Encoder(s, to: url).write(scene)
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var count = 0
            while let sample = output.copyNextSampleBuffer() {
                let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                let offset = 80 * CVPixelBufferGetBytesPerRow(buffer) + 4 * (80 + count * 32)
                XCTAssertEqual(Int(bytes[offset + 3]), transparent ? 128 : 255, accuracy: 8)
                XCTAssertEqual(Int(bytes[offset + 1]), transparent ? 0 : 127, accuracy: 12)
                if transparent {
                    // Compare the premultiplied colour over black and white.
                    let alpha = Int(bytes[offset + 3])
                    let red = Int(bytes[offset + 2])
                    let green = Int(bytes[offset + 1])
                    XCTAssertEqual(red, 128, accuracy: 15)
                    XCTAssertEqual(red + 255 - alpha, 255, accuracy: 15)
                    XCTAssertEqual(green + 255 - alpha, 127, accuracy: 15)
                    let clearX = count < 3 ? 300 : 20
                    let clear = 80 * CVPixelBufferGetBytesPerRow(buffer) + 4 * clearX
                    XCTAssertLessThan(Int(bytes[clear + 3]), 8)
                } else {
                    XCTAssertEqual(Int(bytes[offset + 2]), 255, accuracy: 15)
                }
                count += 1
            }
            XCTAssertEqual(count, 6)
        }
    }
}
