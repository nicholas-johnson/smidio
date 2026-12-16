import AVFoundation
import Foundation
import ClipToolCore
import Speech

/// Apple Speech, the default engine. Recognition runs in a small app launched by Launch Services.
/// Calling Speech inside `clip-tool-mcp` aborts under Cursor, because the responsible process has no usage description.
public enum NativeSpeech {
    static let workerFlag = "--clip-tool-speech-worker"

    public static var isWorker: Bool {
        CommandLine.arguments.contains(workerFlag)
    }

    /// Entry point for the helper app. Writes a result file and exits.
    public static func runWorker() async {
        let output = workerOutputURL()
        do {
            let job = try workerJob()
            let segments = try await NativeRecognizer.transcribe(url: job.audio, language: job.language)
            try SpeechResultFile.write(segments: segments, to: job.output)
            exit(0)
        } catch {
            let message = (error as? ClipToolError)?.description ?? error.localizedDescription
            if let output {
                try? SpeechResultFile.writeFailure(message, to: output)
            }
            FileHandle.standardError.write(Data("\(message)\n".utf8))
            exit(1)
        }
    }

    /// Extracts audio, asks the helper for words, then snaps edges to the waveform.
    static func transcribe(url: URL, language: String?) async throws -> [SpokenSegment] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("clip-tool-native-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let audio = directory.appendingPathComponent("speech.m4a")
        let output = directory.appendingPathComponent("words.json")
        try await AudioExtract.writeM4A(from: url, to: audio)
        try SpeechHost.launch(audio: audio, output: output, language: language, logs: directory)
        let segments = try SpeechResultFile.read(from: output)
        let samples = try SpeechSamples.load(from: audio)
        return SpeechEdges.refine(segments: segments, samples: samples.buffer, sampleRate: samples.rate)
    }

    private static func workerOutputURL() -> URL? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--out"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }

    private static func workerJob() throws -> (audio: URL, output: URL, language: String?) {
        let args = CommandLine.arguments
        func value(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
            return args[index + 1]
        }
        guard let audio = value("--audio"), let output = value("--out") else {
            throw ClipToolError.io("The speech helper was started without an audio file.")
        }
        let language = value("--language")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = (language?.isEmpty == false) ? language : nil
        return (URL(fileURLWithPath: audio), URL(fileURLWithPath: output), spoken)
    }
}

/// Installs `ClipToolSpeech.app` and opens it so Speech permission belongs to Clip Tool.
enum SpeechHost {
    static func launch(audio: URL, output: URL, language: String?, logs: URL) throws {
        let app = try SpeechBundle.install()
        let stdout = logs.appendingPathComponent("helper-out.txt")
        let stderr = logs.appendingPathComponent("helper-err.txt")
        FileManager.default.createFile(atPath: stdout.path, contents: nil)
        FileManager.default.createFile(atPath: stderr.path, contents: nil)
        var arguments = [
            "-n", "-W",
            "--stdout", stdout.path,
            "--stderr", stderr.path,
            app.path,
            "--args",
            NativeSpeech.workerFlag,
            "--audio", audio.path,
            "--out", output.path,
        ]
        if let language {
            arguments.append("--language")
            arguments.append(language)
        }
        let status = try run("/usr/bin/open", arguments, capture: false)
        if FileManager.default.fileExists(atPath: output.path) { return }
        let note = (try? String(contentsOf: stderr, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if note.isEmpty {
            throw ClipToolError.io("Native transcription did not start (open exited \(status)).")
        }
        throw ClipToolError.io(note)
    }

    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String], capture: Bool) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        if capture {
            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = Pipe()
            try process.run()
            process.waitUntilExit()
            let errorText = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if process.terminationStatus != 0 {
                let detail = errorText.isEmpty ? "exit \(process.terminationStatus)" : errorText
                throw ClipToolError.io("Could not prepare speech recognition: \(detail)")
            }
        } else {
            try process.run()
            process.waitUntilExit()
        }
        return process.terminationStatus
    }
}

enum SpeechBundle {
    private static let executableName = "ClipToolSpeech"

    static func install() throws -> URL {
        guard let source = Bundle.main.executableURL else {
            throw ClipToolError.io("Could not find the Clip Tool executable to run speech recognition.")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clip Tool", isDirectory: true)
        let app = support.appendingPathComponent("ClipToolSpeech.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        let destination = macOS.appendingPathComponent(executableName)
        let plist = contents.appendingPathComponent("Info.plist")
        let stamp = support.appendingPathComponent("ClipToolSpeech.stamp")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let sourceStamp = try stampText(for: source)
        let installed = (try? String(contentsOf: stamp, encoding: .utf8)) ?? ""
        if installed != sourceStamp || !FileManager.default.fileExists(atPath: destination.path) {
            if FileManager.default.fileExists(atPath: app.path) {
                try FileManager.default.removeItem(at: app)
            }
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
            try Data(infoPlist.utf8).write(to: plist, options: .atomic)
            try SpeechHost.run(
                "/usr/bin/codesign",
                ["--force", "--sign", "-", app.path],
                capture: true
            )
            try Data(sourceStamp.utf8).write(to: stamp, options: .atomic)
        }
        return app
    }

    private static func stampText(for url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values.fileSize ?? 0
        let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)\n\(size)\n\(modified)\n"
    }

    private static let infoPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key>
      <string>com.clip-tool.speech</string>
      <key>CFBundleName</key>
      <string>Clip Tool</string>
      <key>CFBundleDisplayName</key>
      <string>Clip Tool</string>
      <key>CFBundleExecutable</key>
      <string>ClipToolSpeech</string>
      <key>CFBundlePackageType</key>
      <string>APPL</string>
      <key>CFBundleShortVersionString</key>
      <string>1.0</string>
      <key>CFBundleVersion</key>
      <string>1</string>
      <key>CFBundleInfoDictionaryVersion</key>
      <string>6.0</string>
      <key>LSMinimumSystemVersion</key>
      <string>15.0</string>
      <key>NSSpeechRecognitionUsageDescription</key>
      <string>Clip Tool transcribes speech in your videos so edits can land on words.</string>
    </dict>
    </plist>
    """
}

/// On-device Apple Speech. Long files are split so the URL request stays under a minute.
private enum NativeRecognizer {
    static func transcribe(url: URL, language: String?) async throws -> [SpokenSegment] {
        try await authorize()
        let recognizer = try makeRecognizer(language: language)
        guard recognizer.supportsOnDeviceRecognition else {
            throw ClipToolError.io(
                "On-device speech recognition is not available for \(recognizer.locale.identifier). Download the language in System Settings, then try engine native again."
            )
        }
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let ranges = SpeechChunks.ranges(duration: duration)
        if ranges.count <= 1 {
            let words = try await recognize(url: url, recognizer: recognizer, timeout: timeout(for: duration))
            return words.isEmpty ? [] : [SpokenSegment(words: words)]
        }
        let directory = url.deletingLastPathComponent().appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var chunks: [(start: Double, words: [SpokenWord])] = []
        for (index, range) in ranges.enumerated() {
            let chunk = directory.appendingPathComponent("chunk-\(index).m4a")
            try await AudioExtract.writeM4A(from: url, to: chunk, start: range.start, end: range.end)
            let words = try await recognize(
                url: chunk,
                recognizer: recognizer,
                timeout: timeout(for: range.end - range.start)
            )
            chunks.append((range.start, words))
        }
        let merged = SpeechChunks.merge(chunks)
        return merged.isEmpty ? [] : [SpokenSegment(words: merged)]
    }

    private static func timeout(for duration: Double) -> Double {
        let seconds = duration.isFinite ? duration : 30
        return max(45, seconds * 4)
    }

    private static func authorize() async throws {
        let current = SFSpeechRecognizer.authorizationStatus()
        let status: SFSpeechRecognizerAuthorizationStatus
        if current == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        } else {
            status = current
        }
        switch status {
        case .authorized:
            return
        case .denied, .restricted, .notDetermined:
            throw ClipToolError.io(
                "Speech recognition is turned off for Clip Tool. Enable it in System Settings > Privacy & Security > Speech Recognition."
            )
        @unknown default:
            throw ClipToolError.io("Speech recognition is not available.")
        }
    }

    private static func makeRecognizer(language: String?) throws -> SFSpeechRecognizer {
        var locales: [Locale] = []
        if let language, !language.isEmpty {
            let identifier = language.replacingOccurrences(of: "_", with: "-")
            if identifier.contains("-") {
                locales.append(Locale(identifier: identifier))
            } else {
                let matches = SFSpeechRecognizer.supportedLocales().filter {
                    $0.identifier.lowercased().hasPrefix(identifier.lowercased())
                }
                locales.append(contentsOf: matches.sorted { $0.identifier < $1.identifier })
                locales.append(Locale(identifier: identifier))
            }
        } else {
            locales.append(Locale.current)
            locales.append(Locale(identifier: "en-US"))
        }
        for locale in locales {
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable {
                recognizer.defaultTaskHint = .dictation
                return recognizer
            }
        }
        let name = language ?? Locale.current.identifier
        throw ClipToolError.io(
            "Native speech recognition is not available for \(name). Download the language in System Settings, or pass a language such as en-US."
        )
    }

    /// File recognition finishes on the main run loop. A background queue delivers partial words and then waits out the timeout.
    private static func recognize(url: URL, recognizer: SFSpeechRecognizer, timeout: Double) async throws -> [SpokenWord] {
        try await withCheckedThrowingContinuation { continuation in
            let job = MainSpeechJob(url: url, recognizer: recognizer, timeout: timeout, continuation: continuation)
            if Thread.isMainThread {
                recognizeOnMain(job)
            } else {
                DispatchQueue.main.async {
                    recognizeOnMain(job)
                }
            }
        }
    }

    private static func recognizeOnMain(_ job: MainSpeechJob) {
        let request = SFSpeechURLRecognitionRequest(url: job.url)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true
        job.recognizer.queue = OperationQueue.main
        let handle = RecognitionHandle()
        let task = job.recognizer.recognitionTask(with: request) { result, error in
            if let result {
                handle.store(closeOpenEnds(result.bestTranscription.segments.map(word(from:))))
                if result.isFinal { handle.markDone(error: nil) }
            }
            if let error { handle.markDone(error: error) }
        }
        let deadline = Date().addingTimeInterval(job.timeout)
        while !handle.isFinished {
            if task.state == .completed {
                handle.markDone(error: task.error)
                break
            }
            if Date() >= deadline {
                task.cancel()
                handle.markDone(error: ClipToolError.io("Native transcription timed out."))
                break
            }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }
        handle.resume(job.continuation)
    }

    private static func word(from segment: SFTranscriptionSegment) -> SpokenWord {
        let start = segment.timestamp
        var end = start + segment.duration
        if end < start { end = start }
        return SpokenWord(
            text: segment.substring.trimmingCharacters(in: .whitespacesAndNewlines),
            start: start,
            end: end,
            confidence: Double(segment.confidence)
        )
    }

    /// A zero duration means the next word starts here, or a short hold when this is the last word.
    private static func closeOpenEnds(_ words: [SpokenWord]) -> [SpokenWord] {
        var result: [SpokenWord] = []
        for (index, word) in words.enumerated() {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            var end = word.end
            if end <= word.start {
                if index + 1 < words.count {
                    end = words[index + 1].start
                }
                if end <= word.start {
                    end = word.start + 0.02
                }
            }
            result.append(SpokenWord(text: text, start: word.start, end: end, confidence: word.confidence))
        }
        return result
    }
}

private final class MainSpeechJob: @unchecked Sendable {
    let url: URL
    let recognizer: SFSpeechRecognizer
    let timeout: Double
    let continuation: CheckedContinuation<[SpokenWord], Error>

    init(
        url: URL,
        recognizer: SFSpeechRecognizer,
        timeout: Double,
        continuation: CheckedContinuation<[SpokenWord], Error>
    ) {
        self.url = url
        self.recognizer = recognizer
        self.timeout = timeout
        self.continuation = continuation
    }
}

private final class RecognitionHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: [SpokenWord] = []
    private var finished = false
    private var failure: Error?

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func store(_ words: [SpokenWord]) {
        lock.lock()
        latest = words
        lock.unlock()
    }

    func markDone(error: Error?) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        if let error { failure = error }
        lock.unlock()
        CFRunLoopStop(CFRunLoopGetMain())
    }

    func resume(_ continuation: CheckedContinuation<[SpokenWord], Error>) {
        lock.lock()
        let words = latest
        let failure = self.failure
        finished = true
        lock.unlock()
        if let failure, words.isEmpty {
            continuation.resume(throwing: speechError(failure))
        } else {
            continuation.resume(returning: words)
        }
    }
}

private func speechError(_ error: Error) -> Error {
    let ns = error as NSError
    let message = error.localizedDescription
    if ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1700 || ns.code == 1107) {
        return ClipToolError.io(
            "\(message) Download the speech language in System Settings, then try engine native again."
        )
    }
    if message.lowercased().contains("not authorized") || message.lowercased().contains("denied") {
        return ClipToolError.io(
            "Speech recognition is turned off for Clip Tool. Enable it in System Settings > Privacy & Security > Speech Recognition."
        )
    }
    return ClipToolError.io("Native transcription failed: \(message)")
}
