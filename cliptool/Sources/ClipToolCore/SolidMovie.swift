import AudioToolbox
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

public enum SolidMovie {
    /// AVAssetWriter calls have to stay on one queue.
    private static let writerQueue = DispatchQueue(label: "clip-tool.movie-writer")

    /// Writes a short solid-color movie. Pass `audio: true` for a silent stereo track of the same length.
    public static func write(
        url: URL,
        size: CGSize,
        seconds: Double,
        fps: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        audio: Bool
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writerQueue.async {
                do {
                    try writeOnWriterQueue(
                        url: url,
                        size: size,
                        seconds: seconds,
                        fps: fps,
                        red: red,
                        green: green,
                        blue: blue,
                        audio: audio
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func writeOnWriterQueue(
        url: URL,
        size: CGSize,
        seconds: Double,
        fps: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        audio: Bool
    ) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let width = Int(size.width)
        let height = Int(size.height)
        let frameCount = max(1, Int((seconds * Double(fps)).rounded()))
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let bufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: bufferAttributes
        )
        guard writer.canAdd(videoInput) else {
            throw ClipToolError.exportFailed("Could not add a video track.")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else {
                throw ClipToolError.exportFailed("Could not add an audio track.")
            }
            writer.add(input)
            audioInput = input
        }

        guard writer.startWriting() else {
            throw ClipToolError.exportFailed(writer.error?.localizedDescription ?? "Could not start writing.")
        }
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<frameCount {
            try waitUntilReady(videoInput)
            guard let pixel = pixelBuffer(width: width, height: height, adaptor: adaptor, red: red, green: green, blue: blue) else {
                throw ClipToolError.exportFailed("Could not allocate a frame.")
            }
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            if !adaptor.append(pixel, withPresentationTime: time) {
                throw ClipToolError.exportFailed(writer.error?.localizedDescription ?? "Could not append a frame.")
            }
        }
        if let audioInput {
            try waitUntilReady(audioInput)
            let sampleCount = AVAudioFrameCount((44_100 * seconds).rounded())
            guard let sample = silenceSampleBuffer(frames: sampleCount, presentation: .zero) else {
                throw ClipToolError.exportFailed("Could not build a silent audio buffer.")
            }
            if !audioInput.append(sample) {
                throw ClipToolError.exportFailed(writer.error?.localizedDescription ?? "Could not append audio.")
            }
        }

        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finished.signal()
        }
        finished.wait()
        if writer.status != .completed {
            throw ClipToolError.exportFailed(writer.error?.localizedDescription ?? "Could not finish the movie.")
        }
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput) throws {
        var spins = 0
        while !input.isReadyForMoreMediaData {
            spins += 1
            if spins > 2000 {
                throw ClipToolError.exportFailed("The encoder stalled.")
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private static func pixelBuffer(
        width: Int,
        height: Int,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) -> CVPixelBuffer? {
        var pixel: CVPixelBuffer?
        let status: CVReturn
        if let pool = adaptor.pixelBufferPool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixel)
        } else {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &pixel
            )
        }
        guard status == kCVReturnSuccess, let pixel else { return nil }
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { return nil }
        let context = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        context?.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return pixel
    }

    /// Interleaved 16-bit stereo silence, matching the writer input.
    private static func silenceSampleBuffer(frames: AVAudioFrameCount, presentation: CMTime) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDescription: CMAudioFormatDescription?
        var status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let formatDescription else { return nil }
        let dataSize = Int(frames) * 4
        var block: CMBlockBuffer?
        status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataSize,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataSize,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        )
        guard status == noErr, let block else { return nil }
        status = CMBlockBufferFillDataBytes(
            with: 0,
            blockBuffer: block,
            offsetIntoDestination: 0,
            dataLength: dataSize
        )
        guard status == noErr else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 44_100),
            presentationTimeStamp: presentation,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: CMItemCount(frames),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sample
        )
        guard status == noErr else { return nil }
        return sample
    }
}

enum PlaceholderMovie {
    private static let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-blank-v3.mov")

    static func load() async throws -> (asset: AVURLAsset, video: AVAssetTrack, audio: AVAssetTrack, duration: CMTime) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try await SolidMovie.write(
                url: url,
                size: CGSize(width: 64, height: 64),
                seconds: 1,
                fps: 30,
                red: 0,
                green: 0,
                blue: 0,
                audio: true
            )
        }
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let video = videoTracks.first, let audio = audioTracks.first else {
            try? FileManager.default.removeItem(at: url)
            throw ClipToolError.exportFailed("The blank movie is missing tracks.")
        }
        let duration = try await asset.load(.duration)
        return (asset, video, audio, duration)
    }
}
