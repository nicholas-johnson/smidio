import Foundation

/// Which speech engine transcribes a project. Apple Speech is the default.
public enum TranscriptEngine: String, Equatable, Sendable {
    case whisper
    case native

    /// Empty selects Apple Speech. `whisper` selects the Whisper model.
    public static func parse(_ raw: String?) throws -> TranscriptEngine {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if trimmed.isEmpty || trimmed == "native" || trimmed == "apple" || trimmed == "speech" { return .native }
        if trimmed == "whisper" || trimmed == "whisperkit" { return .whisper }
        throw ClipToolError.io("engine must be native or whisper.")
    }
}

/// Splits long recordings into pieces Apple Speech will accept, then drops words the overlap would repeat.
public enum SpeechChunks {
    /// Apple's URL request stops being reliable around a minute, so each piece stays under that.
    public static let length = 45.0
    /// Seconds shared with the next piece so a word on the boundary is not cut in half.
    public static let overlap = 2.0

    /// One range covering the whole file when it is short. Otherwise 45 second pieces stepping forward by 43.
    public static func ranges(duration: Double) -> [(start: Double, end: Double)] {
        guard duration.isFinite, duration > 0 else { return [(0, 0)] }
        if duration <= length + 1 { return [(0, duration)] }
        var ranges: [(start: Double, end: Double)] = []
        var start = 0.0
        let step = length - overlap
        while start < duration - 0.05 {
            let end = min(duration, start + length)
            ranges.append((start, end))
            if end >= duration - 0.05 { break }
            start += step
        }
        return ranges
    }

    /// Word times in each chunk are relative to that chunk. A word is kept by the chunk where it starts.
    /// A later chunk's fragment that still overlaps the previous word is dropped.
    public static func merge(_ chunks: [(start: Double, words: [SpokenWord])]) -> [SpokenWord] {
        let ordered = chunks.sorted { $0.start < $1.start }
        var kept: [SpokenWord] = []
        for (index, chunk) in ordered.enumerated() {
            let limit = index + 1 < ordered.count ? ordered[index + 1].start : Double.infinity
            for word in chunk.words {
                let start = word.start + chunk.start
                var end = word.end + chunk.start
                if end < start { end = start }
                guard start >= chunk.start - 0.001, start < limit else { continue }
                if let previous = kept.last, start < previous.end - 0.05 { continue }
                kept.append(SpokenWord(text: word.text, start: start, end: end, confidence: word.confidence))
            }
        }
        return kept
    }
}

/// The speech helper writes this file. The parent reads it, so the helper's stdout never mixes with MCP.
public enum SpeechResultFile {
    public static func write(segments: [SpokenSegment], to url: URL) throws {
        try write(ok: true, error: nil, segments: segments, to: url)
    }

    public static func writeFailure(_ message: String, to url: URL) throws {
        try write(ok: false, error: message, segments: [], to: url)
    }

    public static func read(from url: URL) throws -> [SpokenSegment] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ClipToolError.io("Native transcription did not return a result.")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClipToolError.io("Native transcription returned an unreadable result.")
        }
        if object["ok"] as? Bool != true {
            let message = object["error"] as? String ?? "Native transcription failed."
            throw ClipToolError.io(message)
        }
        guard let segments = object["segments"] as? [[String: Any]] else { return [] }
        return try segments.map { segment in
            let words = segment["words"] as? [[String: Any]] ?? []
            return SpokenSegment(words: try words.map(word(from:)))
        }
    }

    private static func write(ok: Bool, error: String?, segments: [SpokenSegment], to url: URL) throws {
        var object: [String: Any] = [
            "ok": ok,
            "segments": segments.map { segment in
                [
                    "words": segment.words.map { word in
                        [
                            "confidence": word.confidence,
                            "end": word.end,
                            "start": word.start,
                            "text": word.text,
                        ]
                    },
                ]
            },
        ]
        if let error { object["error"] = error }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func word(from object: [String: Any]) throws -> SpokenWord {
        guard let text = object["text"] as? String,
              let start = number(object["start"]),
              let end = number(object["end"])
        else {
            throw ClipToolError.io("Native transcription returned a word without times.")
        }
        let confidence = number(object["confidence"]) ?? 0
        return SpokenWord(text: text, start: start, end: end, confidence: confidence)
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}
