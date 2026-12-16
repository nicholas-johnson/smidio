import AVFoundation
import ClipToolCore
import XCTest
@testable import clip_tool_voiceover

final class VoiceoverTests: XCTestCase, @unchecked Sendable {
    func testNativeTakesAndPlacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try ProjectStore.create(at: root, preset: .youtube)
        let script = root.appendingPathComponent("test.txt")
        try "Here is the first test.".write(to: script, atomically: false, encoding: .utf8)
        let first = try await Generate.parse(["--project", root.path, "--file", script.path]).generate()
        XCTAssertGreaterThan(first.duration, 0)
        let result = try await MCP.call(["name": "voiceover_generate", "arguments": [
            "project": root.path, "text": "This is the second take.",
        ]])
        XCTAssertTrue(result.contains("voiceover-2.wav"))
        XCTAssertEqual(try ProjectStore.open(at: root).timeline, project.timeline)
        _ = try await ProjectStore.apply(.add(track: .audio, media: first.media, sourceIn: nil,
            sourceOut: nil, duration: nil, index: nil, start: 1), to: &project)
        XCTAssertEqual(project.timeline.audio.first?.start, 1)
    }

    func testInvalidInputsLeaveNoMedia() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try ProjectStore.create(at: root, preset: .youtube)
        for args in [[], ["--text", " "], ["--text", "x", "--file", "-"],
                     ["--text", "x", "--voice", "No such voice"], ["--text", "x", "--instructions", "slow"]] {
            let command = try Generate.parse(["--project", root.path] + args)
            do {
                _ = try await command.generate()
                XCTFail("Accepted invalid options")
            } catch is ClipToolError {}
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("media").path).isEmpty)
    }

    func testSpeedAndNumericMCPOption() async throws {
        XCTAssertThrowsError(try SpeechSpeed(.nan))
        XCTAssertThrowsError(try SpeechSpeed(0.49))
        XCTAssertThrowsError(try SpeechSpeed(2.1))
        let speed = try Generate.parse(["--text", "Test"]).speed
        XCTAssertEqual(speed, 1)
        guard (try? SpeechSpeed(1.5)) != nil else { throw XCTSkip("FFmpeg unavailable") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try ProjectStore.create(at: root, preset: .youtube)
        let text = "This is a test of the speed of narration."
        let first = try await Generate.parse(["--project", root.path, "--text", text]).generate()
        let result = try await MCP.call(["name": "voiceover_generate", "arguments": [
            "project": root.path, "text": text, "speed": 1.5,
        ] as [String: Any]])
        let json = try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any]
        XCTAssertEqual(json?["speed"] as? Double, 1.5)
        let duration = try XCTUnwrap(json?["duration"] as? Double)
        XCTAssertEqual(duration, first.duration / 1.5, accuracy: 0.15)
        for value: Any in [true, "1.5"] {
            do {
                _ = try await MCP.call(["name": "voiceover_generate", "arguments": [
                    "project": root.path, "text": text, "speed": value,
                ] as [String: Any]])
                XCTFail("Accepted a nonnumeric speed")
            } catch is ClipToolError {}
        }
    }

    func testOpenAIRequest() throws {
        XCTAssertThrowsError(try OpenAI.request(key: " "))
        let request = try OpenAI.request(key: "test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
        XCTAssertEqual(request.url?.host, "api.openai.com")
        let event = try OpenAI.event(text: "Hello!", voice: "cedar", instructions: "Quietly")
        let json = try JSONSerialization.jsonObject(with: Data(event.utf8)) as? [String: Any]
        XCTAssertEqual(json?["type"] as? String, "response.create")
        XCTAssertTrue(event.contains("Hello!"))
        XCTAssertTrue(event.contains("cedar"))
        XCTAssertTrue(event.contains("Quietly"))
        XCTAssertThrowsError(try OpenAI.event(text: "Hello", voice: "invalid", instructions: nil))
    }

    func testStreamToWAV() throws {
        var stream = SpeechStream()
        func consume(_ json: String) throws -> Bool {
            try stream.consume(JSONDecoder().decode(SpeechStream.Event.self, from: Data(json.utf8)))
        }
        let done = #"{"type":"response.done","response":{"status":"completed"}}"#
        XCTAssertThrowsError(try consume(done))
        XCTAssertThrowsError(try consume(#"{"type":"error","error":{"code":"invalid_request"}}"#))
        for _ in 0..<2 {
            XCTAssertFalse(try consume(#"{"type":"response.output_audio.delta","delta":"AAABAA=="}"#))
        }
        XCTAssertThrowsError(try consume(#"{"type":"response.done","response":{"status":"incomplete"}}"#))
        XCTAssertTrue(try consume(done))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try stream.write(to: url)
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.length, 4)
        XCTAssertEqual(audio.fileFormat.sampleRate, 24000)
    }
}
