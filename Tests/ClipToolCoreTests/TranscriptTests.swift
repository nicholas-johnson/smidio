import AVFoundation
import CoreGraphics
import XCTest

@testable import ClipToolCore

final class TranscriptTests: XCTestCase {
    func testQuietAudioKeepsTheRecognizerTimes() {
        let segments = [
            SpokenSegment(words: [SpokenWord(text: "hi", start: 0.2, end: 0.4, confidence: 1)]),
        ]
        let silent = SpeechEdges.refine(
            segments: segments,
            samples: [Float](repeating: 0, count: 16_000),
            sampleRate: 16_000
        )
        let short = SpeechEdges.refine(segments: segments, samples: [0.8], sampleRate: 16_000)
        XCTAssertEqual(silent, segments)
        XCTAssertEqual(short, segments)
    }

    func testWordEdgesSnapToTheAudioEnvelope() {
        let rate = 16_000.0
        let samples = tone(rate: rate, pieces: [
            (0.5, false),
            (0.4, true),
            (0.5, false),
            (0.4, true),
            (0.2, false),
        ])
        let segments = [
            SpokenSegment(words: [
                SpokenWord(text: "one", start: 0.3, end: 0.7, confidence: 1),
                SpokenWord(text: "two", start: 1.2, end: 1.6, confidence: 1),
            ]),
        ]
        let refined = SpeechEdges.refine(segments: segments, samples: samples, sampleRate: rate)
        let words = refined[0].words
        XCTAssertEqual(words[0].start, 0.5, accuracy: 0.02)
        XCTAssertEqual(words[0].end, 0.9, accuracy: 0.02)
        XCTAssertEqual(words[1].start, 1.4, accuracy: 0.02)
        XCTAssertEqual(words[1].end, 1.8, accuracy: 0.02)
    }

    func testTimecodeUsesTheEditorFrameGrid() {
        XCTAssertEqual(Transcripts.timecode(0, fps: 30), "00:00:00:00")
        XCTAssertEqual(Transcripts.timecode(1.5, fps: 30), "00:00:01:15")
        XCTAssertEqual(Transcripts.timecode(90.5, fps: 30), "00:01:30:15")
        XCTAssertEqual(Transcripts.modelName(nil), "openai_whisper-base")
        XCTAssertEqual(Transcripts.modelName(" small.en "), "openai_whisper-small.en")
        XCTAssertEqual(Transcripts.modelName("openai_whisper-tiny"), "openai_whisper-tiny")
    }

    func testWordsLandOnTheTimelineAndTheSource() throws {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [
                VideoClip(id: "c0", media: "media/other.mp4", sourceIn: 0, sourceOut: 5),
                VideoClip(id: "c1", media: "media/talk.mp4", sourceIn: 10, sourceOut: 20),
            ]
        )
        let transcript = Transcripts.assemble(
            timeline: timeline,
            parts: [
                (
                    TranscriptTarget(media: "media/talk.mp4", clipID: nil, sourceOnly: false),
                    [
                        SpokenSegment(words: [
                            SpokenWord(text: " hello ", start: 12.5, end: 13.25, confidence: 0.9567),
                            SpokenWord(text: "there", start: 13.25, end: 14, confidence: 0.9),
                            SpokenWord(text: "nope", start: 0.2, end: 0.4, confidence: 1),
                            SpokenWord(text: " edge", start: 9.5, end: 10.4, confidence: 0.5),
                        ]),
                    ]
                ),
            ]
        )
        XCTAssertEqual(transcript.words.map(\.text), ["edge", "hello", "there"])
        let hello = try XCTUnwrap(transcript.words.first { $0.text == "hello" })
        XCTAssertEqual(hello.clip, "c1")
        XCTAssertEqual(hello.track, .video)
        XCTAssertEqual(hello.start, 7.5)
        XCTAssertEqual(hello.end, 8.25)
        XCTAssertEqual(hello.timecode, "00:00:07:15")
        XCTAssertEqual(hello.endTimecode, "00:00:08:08")
        XCTAssertEqual(hello.sourceIn, 12.5)
        XCTAssertEqual(hello.sourceOut, 13.25)
        XCTAssertEqual(hello.confidence, 0.957)
        let edge = try XCTUnwrap(transcript.words.first { $0.text == "edge" })
        XCTAssertEqual(edge.sourceIn, 10)
        XCTAssertEqual(edge.sourceOut, 10.4)
        XCTAssertEqual(edge.start, 5)
        XCTAssertEqual(edge.timecode, "00:00:05:00")
        XCTAssertEqual(edge.endTimecode, "00:00:05:12")
        XCTAssertEqual(transcript.utterances.map(\.text), ["edge", "hello there"])
        XCTAssertEqual(transcript.text, "edge hello there")

        let json = try transcript.json()
        XCTAssertTrue(json.contains("\"timecode\" : \"00:00:07:15\""))
        XCTAssertTrue(json.contains("\"in\" : 12.5"))
        XCTAssertTrue(json.contains("\"out\" : 13.25"))
    }

    func testAWordAcrossTwoClipsIsSplitAtTheCut() {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [
                VideoClip(id: "c1", media: "media/talk.mp4", sourceIn: 0, sourceOut: 2),
                VideoClip(id: "c2", media: "media/talk.mp4", sourceIn: 2, sourceOut: 4),
            ]
        )
        let transcript = Transcripts.assemble(
            timeline: timeline,
            parts: [
                (
                    TranscriptTarget(media: "media/talk.mp4", clipID: nil, sourceOnly: false),
                    [SpokenSegment(words: [SpokenWord(text: "bridge", start: 1.5, end: 2.4, confidence: 1)])]
                ),
            ]
        )
        XCTAssertEqual(transcript.words.map(\.clip), ["c1", "c2"])
        XCTAssertEqual(transcript.words[0].sourceOut, 2)
        XCTAssertEqual(transcript.words[0].end, 2)
        XCTAssertEqual(transcript.words[1].sourceIn, 2)
        XCTAssertEqual(transcript.words[1].start, 2)
    }

    func testDetachedSoundLandsOnTheAudioClip() throws {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [
                VideoClip(id: "c1", media: "media/talk.mp4", sourceIn: 10, sourceOut: 20, attached: false),
            ],
            audio: [
                AudioClip(id: "a1", media: "media/talk.mp4", sourceIn: 10, sourceOut: 20, start: 5),
            ]
        )
        let asked = try Transcripts.targets(in: timeline, clipID: "c1", media: nil)
        XCTAssertEqual(asked[0].audioIn, 10)
        XCTAssertEqual(asked[0].audioOut, 20)
        let transcript = Transcripts.assemble(
            timeline: timeline,
            parts: [
                (
                    asked[0],
                    [SpokenSegment(words: [SpokenWord(text: "hello", start: 12.5, end: 13.25, confidence: 1)])]
                ),
            ]
        )
        XCTAssertEqual(transcript.words.map(\.clip), ["a1"])
        XCTAssertEqual(transcript.words[0].track, .audio)
        XCTAssertEqual(transcript.words[0].start, 7.5)
        XCTAssertEqual(transcript.words[0].timecode, "00:00:07:15")
        XCTAssertEqual(transcript.words[0].sourceIn, 12.5)
        let all = try Transcripts.targets(in: timeline, clipID: nil, media: nil)
        XCTAssertEqual(all.map(\.media), ["media/talk.mp4"])
    }

    func testSourceOnlyMediaKeepsFileTimes() throws {
        let timeline = Timeline(name: "Cut", preset: .youtube)
        let transcript = Transcripts.assemble(
            timeline: timeline,
            parts: [
                (
                    TranscriptTarget(media: "media/talk.mp4", clipID: nil, sourceOnly: true),
                    [SpokenSegment(words: [SpokenWord(text: "alpha", start: 1.5, end: 1.9, confidence: 0.8)])]
                ),
            ]
        )
        XCTAssertNil(transcript.words[0].clip)
        XCTAssertEqual(transcript.words[0].start, 1.5)
        XCTAssertEqual(transcript.words[0].sourceIn, 1.5)
        XCTAssertEqual(transcript.words[0].timecode, "00:00:01:15")
        let awkward = Transcripts.assemble(
            timeline: timeline,
            parts: [
                (
                    TranscriptTarget(media: "media/talk.mp4", clipID: nil, sourceOnly: true),
                    [SpokenSegment(words: [SpokenWord(text: "beta", start: 0.421, end: 0.88, confidence: 0.55)])]
                ),
            ]
        )
        let json = try awkward.json()
        XCTAssertTrue(json.contains("0.421"))
        XCTAssertFalse(json.contains("999999"))
    }

    func testTargets() throws {
        let timeline = Timeline(
            name: "Cut",
            preset: .youtube,
            video: [VideoClip(id: "c1", media: "media/a.mp4", sourceIn: 0, sourceOut: 1)],
            split: [VideoClip(id: "c2", media: "media/b.mp4", sourceIn: 0, sourceOut: 1)],
            overlay: [
                OverlayClip(
                    id: "o1",
                    media: "media/logo.png",
                    start: 0,
                    duration: 1,
                    x: 0,
                    y: 0,
                    width: 0.2,
                    height: 0.2
                ),
            ]
        )
        let all = try Transcripts.targets(in: timeline, clipID: nil, media: nil)
        XCTAssertEqual(all.map(\.media), ["media/a.mp4", "media/b.mp4"])
        let one = try Transcripts.targets(in: timeline, clipID: "c2", media: nil)
        XCTAssertEqual(one, [TranscriptTarget(media: "media/b.mp4", clipID: "c2", sourceOnly: false)])
        let loose = try Transcripts.targets(in: timeline, clipID: nil, media: "media/extra.mp4")
        XCTAssertTrue(loose[0].sourceOnly)
        XCTAssertThrowsError(try Transcripts.targets(in: timeline, clipID: "o1", media: nil))
        XCTAssertThrowsError(try Transcripts.targets(in: timeline, clipID: "c1", media: "media/a.mp4"))
        XCTAssertThrowsError(try Transcripts.targets(in: Timeline(name: "Empty", preset: .youtube), clipID: nil, media: nil))
    }

    func testExtractsAudioAndRejectsASilentPicture() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("clip.mov")
        let audio = root.appendingPathComponent("clip.m4a")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 16, height: 16),
            seconds: 0.4,
            fps: 30,
            red: 0,
            green: 0,
            blue: 0,
            audio: true
        )
        try await AudioExtract.writeM4A(from: movie, to: audio)
        let file = try AVAudioFile(forReading: audio)
        XCTAssertGreaterThan(file.length, 0)

        let silent = root.appendingPathComponent("silent.mov")
        try await SolidMovie.write(
            url: silent,
            size: CGSize(width: 16, height: 16),
            seconds: 0.2,
            fps: 30,
            red: 0,
            green: 0,
            blue: 0,
            audio: false
        )
        do {
            try await AudioExtract.writeM4A(from: silent, to: root.appendingPathComponent("silent.m4a"))
            XCTFail("A picture with no audio track should fail.")
        } catch let error as ClipToolError {
            XCTAssertTrue(error.description.contains("no audio"))
        }
    }

    func testEngineDefaultsToNative() throws {
        XCTAssertEqual(try TranscriptEngine.parse(nil), .native)
        XCTAssertEqual(try TranscriptEngine.parse(" native "), .native)
        XCTAssertEqual(try TranscriptEngine.parse("whisper"), .whisper)
        XCTAssertEqual(try TranscriptEngine.parse("apple"), .native)
        XCTAssertThrowsError(try TranscriptEngine.parse("cloud"))
    }

    func testLongSpeechIsSplitUnderAMinute() {
        let ranges = SpeechChunks.ranges(duration: 100)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0].start, 0)
        XCTAssertEqual(ranges[0].end, 45)
        XCTAssertEqual(ranges[1].start, 43)
        XCTAssertEqual(ranges[2].end, 100)
        XCTAssertEqual(SpeechChunks.ranges(duration: 20).count, 1)
    }

    func testOverlappingChunksKeepTheWordWhereItStarts() {
        let merged = SpeechChunks.merge([
            (0, [SpokenWord(text: "alpha", start: 40, end: 44, confidence: 1)]),
            (43, [
                SpokenWord(text: "alpha", start: 0, end: 1, confidence: 0.4),
                SpokenWord(text: "bravo", start: 5, end: 6, confidence: 1),
            ]),
        ])
        XCTAssertEqual(merged.map(\.text), ["alpha", "bravo"])
        XCTAssertEqual(merged[0].start, 40)
        XCTAssertEqual(merged[1].start, 48)
    }

    func testSpeechResultFileRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-speech-result.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let segments = [
            SpokenSegment(words: [SpokenWord(text: "hello", start: 1, end: 2, confidence: 1)]),
        ]
        try SpeechResultFile.write(segments: segments, to: url)
        let read = try SpeechResultFile.read(from: url)
        XCTAssertEqual(read, segments)
        try SpeechResultFile.writeFailure("Speech recognition is turned off for Clip Tool.", to: url)
        XCTAssertThrowsError(try SpeechResultFile.read(from: url)) { error in
            XCTAssertTrue(String(describing: error).contains("turned off"))
        }
    }

    private func tone(rate: Double, pieces: [(Double, Bool)]) -> [Float] {
        var samples: [Float] = []
        var phase = 0.0
        let step = 2 * Double.pi * 220 / rate
        for (seconds, voiced) in pieces {
            let count = Int((seconds * rate).rounded())
            for _ in 0..<count {
                if voiced {
                    samples.append(Float(sin(phase) * 0.5))
                    phase += step
                } else {
                    samples.append(0)
                }
            }
        }
        return samples
    }
}
