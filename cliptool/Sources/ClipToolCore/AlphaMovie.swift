import AVFoundation
import CoreGraphics

/// A bounded, frame-clocked writer for transparent movies.
public enum AlphaMovie {
    @MainActor public static func write(
        to url: URL, size: CGSize, fps: Int, count: Int,
        frame: (Int) async throws -> CGImage
    ) async throws {
        let w = Int(size.width)
        let h = Int(size.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: w, AVVideoHeightKey: h,
            ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
        guard writer.canAdd(input), count > 0 else {
            throw ClipToolError.io("Invalid movie configuration")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? ClipToolError.io("Cannot start movie")
        }
        writer.startSession(atSourceTime: .zero)
        func time(_ i: Int) -> CMTime { CMTime(value: Int64(i), timescale: Int32(fps)) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        for i in 0..<count {
            try Task.checkCancellation()
            let image = try await frame(i)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else {
                    throw writer.error ?? ClipToolError.io("Encoding stopped")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            try autoreleasepool {
                var raw: CVPixelBuffer?
                guard let pool = adapter.pixelBufferPool,
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &raw) == kCVReturnSuccess,
                    let buffer = raw
                else { throw ClipToolError.io("Cannot allocate frame") }
                CVPixelBufferLockBaseAddress(buffer, [])
                do {
                    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                    guard
                        let ctx = CGContext(
                            data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h,
                            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
                    else { throw ClipToolError.io("Cannot draw frame") }
                    ctx.setBlendMode(.copy)
                    ctx.draw(image, in: CGRect(origin: .zero, size: size))
                }
                guard adapter.append(buffer, withPresentationTime: time(i)) else {
                    throw writer.error ?? ClipToolError.io("Cannot append frame")
                }
            }
        }
        writer.endSession(atSourceTime: time(count))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? ClipToolError.io("Cannot finish movie")
        }
    }
}
