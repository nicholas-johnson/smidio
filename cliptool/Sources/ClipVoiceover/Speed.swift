import ArgumentParser
import AVFoundation
import ClipToolCore
import Foundation

struct SpeechSpeed {
    static let range = 0.5...2.0
    let multiplier: Double
    private let executable: URL?

    // Check before making a billable request. Normal speed needs no external tool.
    init(_ speed: Double) throws {
        guard Self.range.contains(speed) else {
            throw ClipToolError.io("Speed must be between 0.5 and 2.")
        }
        multiplier = speed
        if speed == 1 {
            executable = nil
            return
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let folders = path.components(separatedBy: ":") + ["/opt/homebrew/bin", "/usr/local/bin"]
        guard let tool = folders.filter({ $0.hasPrefix("/") })
            .map({ URL(fileURLWithPath: $0).appendingPathComponent("ffmpeg") })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw ClipToolError.io("Install FFmpeg to change narration speed.")
        }
        executable = tool
    }

    func process(_ input: URL, in directory: URL) throws -> URL {
        guard let executable else { return input }
        let output = directory.appendingPathComponent("voiceover-speed.wav")
        let task = Process()
        task.executableURL = executable
        task.arguments = ["-nostdin", "-v", "error", "-i", input.path, "-vn",
                          "-af", "atempo=\(multiplier)", "-c:a", "pcm_s16le", output.path]
        task.standardOutput = FileHandle.standardError
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw ClipToolError.io("Could not change narration speed.") }
        return output
    }
}

struct Retime: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Change an existing WAV take's speed locally without regenerating speech.")
    @Option(help: "Clip Tool project folder.") var project = "."
    @Option(help: "Path to the original WAV.") var input: String
    @Option(help: "Pitch-preserving speed multiplier (0.5 to 2).") var speed: Double

    func run() throws {
        let project = try ProjectStore.open(at: URL(fileURLWithPath: project))
        let source = URL(fileURLWithPath: input)
        guard source.pathExtension.lowercased() == "wav" else { throw ClipToolError.io("Expected a WAV take.") }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let file = try SpeechSpeed(speed).process(source, in: directory)
        let audio = try AVAudioFile(forReading: file)
        guard audio.length > 0 else { throw ClipToolError.io("Empty voiceover.") }
        let media = try ProjectStore.importMedia(from: file, into: project)
        let data = try JSONSerialization.data(withJSONObject: ["ok": true, "media": media, "speed": speed,
            "duration": Double(audio.length) / audio.fileFormat.sampleRate], options: [.withoutEscapingSlashes])
        print(String(decoding: data, as: UTF8.self))
    }
}
