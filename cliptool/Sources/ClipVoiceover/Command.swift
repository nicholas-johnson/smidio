import ArgumentParser
import AVFoundation
import ClipToolCore
import Foundation

enum Provider: String, ExpressibleByArgument, CaseIterable {
    case native, openai
}

struct Take: Encodable {
    let ok = true
    let media: String
    let duration: Double
    let provider: String
    let voice: String
    let model: String?
    let speed: Double
}

@main
struct Voiceover: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clip-tool-voiceover",
        abstract: "Generate a WAV take in project media without editing the timeline.",
        subcommands: [Generate.self, Retime.self, Voices.self, MCP.self]
    )
}

struct Voices: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List local and OpenAI voices.")

    static func native() throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "?"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ClipToolError.io("Cannot list macOS voices.") }
        // Each row ends with a locale and a # sample. Voice names can contain spaces.
        return String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap { line in
            let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            return fields.count > 1 ? fields.dropLast().joined(separator: " ") : nil
        }
    }

    func run() throws {
        let data = try JSONEncoder().encode(["native": try Self.native(), "openai": OpenAI.voices])
        print(String(decoding: data, as: UTF8.self))
    }
}

struct Generate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Render a script from text, a file or stdin.")
    @Option(help: "Clip Tool project folder.") var project = "."
    @Option(help: "Use local macOS speech or send the script to OpenAI with OPENAI_API_KEY.")
    var provider: Provider = .native
    @Option(help: "Narration script.") var text: String?
    @Option(help: "UTF-8 script path, or - for stdin.") var file: String?
    @Option(help: "macOS voice from say -v '?' or OpenAI voice (default marin).") var voice: String?
    @Option(help: "OpenAI delivery instructions.") var instructions: String?

    @Option(help: "Pitch-preserving speed multiplier (0.5 to 2, requires FFmpeg when changed).")
    var speed: Double = 1

    func generate() async throws -> Take {
        guard (text == nil) != (file == nil) else {
            throw ClipToolError.io("Provide exactly one of --text or --file.")
        }
        let project = try ProjectStore.open(at: URL(fileURLWithPath: project))
        let script: String
        if let file {
            let data = file == "-" ? FileHandle.standardInput.readDataToEndOfFile() : try Data(contentsOf: URL(fileURLWithPath: file))
            guard let value = String(data: data, encoding: .utf8) else {
                throw ClipToolError.io("Expected a UTF-8 script.")
            }
            script = value
        } else {
            script = text ?? ""
        }
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClipToolError.io("The script is empty.")
        }
        let tempo = try SpeechSpeed(speed)
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let output = directory.appendingPathComponent("voiceover.wav")
        let selected: String
        switch provider {
        case .native:
            guard instructions == nil else { throw ClipToolError.io("--instructions requires --provider openai.") }
            if let voice, try !Voices.native().contains(voice) {
                throw ClipToolError.io("Unknown macOS voice. Run clip-tool-voiceover voices.")
            }
            selected = voice ?? "system default"
            let input = directory.appendingPathComponent("script.txt")
            try script.write(to: input, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = ["-f", input.path, "-o", output.path, "--data-format=LEI16@24000"]
                + (voice.map { ["-v", $0] } ?? [])
            process.standardOutput = FileHandle.standardError
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw ClipToolError.io("macOS speech failed. Check available voices with say -v '?'.")
            }
        case .openai:
            selected = voice ?? "marin"
            try await OpenAI.render(text: script, voice: selected, instructions: instructions, to: output)
        }
        let rendered = try tempo.process(output, in: directory)
        let audio = try AVAudioFile(forReading: rendered)
        guard audio.length > 0 else { throw ClipToolError.io("Empty voiceover.") }
        let media = try ProjectStore.importMedia(from: rendered, into: project)
        return Take(media: media, duration: Double(audio.length) / audio.fileFormat.sampleRate,
                    provider: provider.rawValue, voice: selected, model: provider == .openai ? OpenAI.model : nil, speed: speed)
    }

    func result() async throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(await generate()), as: UTF8.self)
    }

    mutating func run() async throws {
        do {
            print(try await result())
        } catch {
            let data = try JSONSerialization.data(withJSONObject: ["ok": false, "error": error.localizedDescription])
            print(String(decoding: data, as: UTF8.self))
            throw ExitCode.failure
        }
    }
}
