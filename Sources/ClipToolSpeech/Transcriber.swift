import AVFoundation
import Foundation
import ClipToolCore
import WhisperKit

/// Transcribes a project's speech with WhisperKit and returns words placed on the timeline.
public enum TranscriptService {
    /// Transcribes the requested clip or file. The first call for a model downloads it. Silent videos are skipped.
    public static func transcribe(
        project: Project,
        clipID: String?,
        media: String?,
        model: String?,
        language: String?,
        engine: String? = nil
    ) async throws -> Transcript {
        let selected = try TranscriptEngine.parse(engine)
        let targets = try Transcripts.targets(in: project.timeline, clipID: clipID, media: media)
        let modelName = Transcripts.modelName(model)
        let languageCode = language?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spokenLanguage = (languageCode?.isEmpty == false) ? languageCode : nil
        var parts: [(target: TranscriptTarget, segments: [SpokenSegment])] = []
        var silent = 0
        for target in targets {
            let url = try MediaPaths.resolve(target.media, root: project.root)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ClipToolError.mediaNotFound(target.media)
            }
            let kind = try await DiskMediaCatalog(root: project.root).kind(of: target.media)
            switch kind {
            case .image:
                throw ClipToolError.io("\(target.media) is an image and has no speech.")
            case .video(_, let hasAudio) where !hasAudio:
                silent += 1
                continue
            case .video, .audio:
                break
            }
            let segments: [SpokenSegment]
            if selected == .native {
                segments = try await NativeSpeech.transcribe(url: url, language: spokenLanguage)
            } else {
                segments = try await SpeechEngine.shared.transcribe(
                    url: url,
                    model: modelName,
                    language: spokenLanguage
                )
            }
            parts.append((target, segments))
        }
        if parts.isEmpty, silent == targets.count {
            throw ClipToolError.io("Those clips have no audio to transcribe.")
        }
        return Transcripts.assemble(timeline: project.timeline, parts: parts, engine: selected)
    }
}

private actor SpeechEngine {
    static let shared = SpeechEngine()

    private var pipe: WhisperKit?
    private var loadedModel: String?

    func transcribe(url: URL, model: String, language: String?) async throws -> [SpokenSegment] {
        let pipe = try await pipeline(model: model)
        let audio = FileManager.default.temporaryDirectory
            .appendingPathComponent("clip-tool-speech-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        try await AudioExtract.writeM4A(from: url, to: audio)
        let options = DecodingOptions(
            language: language,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            wordTimestamps: true,
            concurrentWorkerCount: 4,
            chunkingStrategy: .vad
        )
        let results: [TranscriptionResult]
        do {
            results = try await pipe.transcribe(audioPath: audio.path, decodeOptions: options)
        } catch let error as ClipToolError {
            throw error
        } catch {
            throw ClipToolError.io("Transcription failed: \(error.localizedDescription)")
        }
        let spoken = try segments(from: results)
        let samples = try SpeechSamples.load(from: audio)
        return SpeechEdges.refine(segments: spoken, samples: samples.buffer, sampleRate: samples.rate)
    }

    private func pipeline(model: String) async throws -> WhisperKit {
        if let pipe, loadedModel == model { return pipe }
        Logging.updateLogLevel(.none)
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipTool/WhisperKit", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        } catch {
            throw ClipToolError.io("Could not create \(cache.path): \(error.localizedDescription)")
        }
        let config = WhisperKitConfig(
            model: model,
            downloadBase: cache,
            verbose: false,
            logLevel: Logging.LogLevel.none,
            prewarm: false,
            load: true,
            download: true
        )
        let loaded: WhisperKit
        do {
            loaded = try await WhisperKit(config)
        } catch {
            throw ClipToolError.io("Could not load speech model \(model): \(error.localizedDescription)")
        }
        pipe = loaded
        loadedModel = model
        return loaded
    }

    private func segments(from results: [TranscriptionResult]) throws -> [SpokenSegment] {
        var spoken: [SpokenSegment] = []
        var missingWordTimes = false
        for result in results {
            for segment in result.segments {
                let timings = segment.words ?? []
                if timings.isEmpty {
                    if !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        missingWordTimes = true
                    }
                    continue
                }
                let words = timings.compactMap { timing -> SpokenWord? in
                    let text = timing.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, !text.hasPrefix("<|") else { return nil }
                    let start = Double(timing.start)
                    let end = Double(timing.end)
                    guard start.isFinite, end.isFinite else { return nil }
                    return SpokenWord(
                        text: text,
                        start: start,
                        end: end,
                        confidence: Double(timing.probability)
                    )
                }
                if !words.isEmpty {
                    spoken.append(SpokenSegment(words: words))
                }
            }
        }
        if spoken.isEmpty, missingWordTimes {
            throw ClipToolError.io("The speech model did not return word timings. Try a larger model such as small.")
        }
        return spoken
    }

}

enum SpeechSamples {
    static func load(from url: URL) throws -> (buffer: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            return ([], format.sampleRate)
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { return ([], format.sampleRate) }
        let count = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: count)
        if channelCount == 0 { return (mono, format.sampleRate) }
        for index in 0..<count {
            var sum: Float = 0
            for channel in 0..<channelCount {
                sum += channels[channel][index]
            }
            mono[index] = sum / Float(channelCount)
        }
        return (mono, format.sampleRate)
    }
}
