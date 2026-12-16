import Foundation

/// One recognized word. `start` and `end` are seconds from the start of the media file.
public struct SpokenWord: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var confidence: Double

    public init(text: String, start: Double, end: Double, confidence: Double) {
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

/// Words the recognizer grouped into one phrase.
public struct SpokenSegment: Equatable, Sendable {
    public var words: [SpokenWord]

    public init(words: [SpokenWord]) {
        self.words = words
    }
}

/// Which file to transcribe, and where its words should land.
public struct TranscriptTarget: Equatable, Sendable {
    public var media: String
    /// When set, only this clip is placed. Otherwise every clip that uses `media` is placed.
    public var clipID: String?
    /// The file is not on the timeline. Times stay relative to the file.
    public var sourceOnly: Bool
    /// Set when a video clip's sound has been detached. Words land on the audio clips that overlap this source range.
    public var audioIn: Double?
    public var audioOut: Double?

    public init(
        media: String,
        clipID: String?,
        sourceOnly: Bool,
        audioIn: Double? = nil,
        audioOut: Double? = nil
    ) {
        self.media = media
        self.clipID = clipID
        self.sourceOnly = sourceOnly
        self.audioIn = audioIn
        self.audioOut = audioOut
    }
}

/// A word placed on the timeline, or on the file when the media is not in the cut.
public struct TranscriptWord: Equatable, Sendable {
    public var text: String
    public var media: String
    public var clip: String?
    public var track: Track?
    /// Timeline seconds when `clip` is set. Media seconds when it is not.
    public var start: Double
    public var end: Double
    /// Frame the editor snaps `start` to, `HH:MM:SS:FF`.
    public var timecode: String
    public var endTimecode: String
    /// Source seconds. Pass these to trim and add as `in` and `out`.
    public var sourceIn: Double
    public var sourceOut: Double
    public var confidence: Double

    func object() -> [String: Any] {
        var payload: [String: Any] = [
            "confidence": confidence,
            "end": end,
            "endTimecode": endTimecode,
            "in": sourceIn,
            "media": media,
            "out": sourceOut,
            "start": start,
            "text": text,
            "timecode": timecode,
        ]
        if let clip { payload["clip"] = clip }
        if let track { payload["track"] = track.rawValue }
        return payload
    }
}

/// Words grouped into one phrase. A gap over 0.35 seconds, or a change of clip, starts a new phrase.
public struct TranscriptUtterance: Equatable, Sendable {
    public var text: String
    public var media: String
    public var clip: String?
    public var track: Track?
    public var start: Double
    public var end: Double
    public var timecode: String
    public var endTimecode: String
    public var sourceIn: Double
    public var sourceOut: Double

    func object() -> [String: Any] {
        var payload: [String: Any] = [
            "end": end,
            "endTimecode": endTimecode,
            "in": sourceIn,
            "media": media,
            "out": sourceOut,
            "start": start,
            "text": text,
            "timecode": timecode,
        ]
        if let clip { payload["clip"] = clip }
        if let track { payload["track"] = track.rawValue }
        return payload
    }
}

/// The transcript command's JSON: `fps`, `text`, `words`, and `utterances`.
public struct Transcript: Equatable, Sendable {
    public var fps: Int
    public var engine: String
    public var text: String
    public var words: [TranscriptWord]
    public var utterances: [TranscriptUtterance]

    public func json() throws -> String {
        let object: [String: Any] = [
            "engine": engine,
            "fps": fps,
            "ok": true,
            "text": text,
            "utterances": utterances.map { $0.object() },
            "words": words.map { $0.object() },
        ]
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return Self.shortenDoubles(String(decoding: data, as: UTF8.self)) + "\n"
    }

    /// JSONSerialization prints some millisecond values with a long binary tail.
    private static func shortenDoubles(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"-?\d+\.\d{6,}"#) else { return text }
        var result = text
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result), let value = Double(result[range]) else { continue }
            var formatted = String(format: "%.3f", value)
            while formatted.hasSuffix("0") { formatted.removeLast() }
            if formatted.hasSuffix(".") { formatted.removeLast() }
            result.replaceSubrange(range, with: formatted)
        }
        return result
    }
}

/// Turns recognizer output into timeline words. `start` is a timeline second when a clip is set, and a file second when it is not. `in` and `out` are always source seconds.
public enum Transcripts {
    public static let defaultModel = "base"

    /// `base` and `openai_whisper-base` both name the same model.
    public static func modelName(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { return "openai_whisper-\(defaultModel)" }
        if trimmed.hasPrefix("openai_whisper-") { return trimmed }
        return "openai_whisper-\(trimmed)"
    }

    /// `HH:MM:SS:FF` at `fps`. The frame is the one `Timebase` snaps `seconds` to.
    public static func timecode(_ seconds: Double, fps: Int) -> String {
        let fps = max(fps, 1)
        let frames = max(0, Timebase.frames(seconds, fps: fps))
        let fractional = frames % fps
        let whole = frames / fps
        let secondsPart = whole % 60
        let minutes = (whole / 60) % 60
        let hours = whole / 3600
        return String(format: "%02d:%02d:%02d:%02d", hours, minutes, secondsPart, fractional)
    }

    /// Files to send to the recognizer. Pass a clip or a media path, not both. With neither, every file that plays sound is included.
    public static func targets(in timeline: Timeline, clipID: String?, media: String?) throws -> [TranscriptTarget] {
        if clipID != nil, media != nil {
            throw ClipToolError.io("Pass a clip or a media file, not both.")
        }
        if let clipID {
            if let clip = pictureClip(id: clipID, timeline: timeline) {
                if clip.attached {
                    return [TranscriptTarget(media: clip.media, clipID: clipID, sourceOnly: false)]
                }
                return [
                    TranscriptTarget(
                        media: clip.media,
                        clipID: nil,
                        sourceOnly: false,
                        audioIn: clip.sourceIn,
                        audioOut: clip.sourceOut
                    ),
                ]
            }
            if let clip = timeline.audio.first(where: { $0.id == clipID }) {
                return [TranscriptTarget(media: clip.media, clipID: clipID, sourceOnly: false)]
            }
            if timeline.overlay.contains(where: { $0.id == clipID && $0.isMovie }) {
                guard let clip = soundClips(timeline).first(where: { $0.id == clipID }) else {
                    throw ClipToolError.io("The overlay is muted.")
                }
                return [TranscriptTarget(media: clip.media, clipID: clipID, sourceOnly: false)]
            }
            if timeline.overlay.contains(where: { $0.id == clipID }) {
                throw ClipToolError.io("Clip \(clipID) is an overlay image and has no speech.")
            }
            throw ClipToolError.clipNotFound(clipID)
        }
        if let media {
            let path = try MediaPaths.normalize(media)
            let used = soundClips(timeline).contains { $0.media == path }
            return [TranscriptTarget(media: path, clipID: nil, sourceOnly: !used)]
        }
        var seen: [String] = []
        for clip in soundClips(timeline) where !seen.contains(clip.media) {
            seen.append(clip.media)
        }
        if seen.isEmpty {
            throw ClipToolError.io("The timeline has no speech to transcribe.")
        }
        return seen.map { TranscriptTarget(media: $0, clipID: nil, sourceOnly: false) }
    }

    /// Places words onto the clips that play each file, in timeline order.
    public static func assemble(
        timeline: Timeline,
        parts: [(target: TranscriptTarget, segments: [SpokenSegment])],
        engine: TranscriptEngine = .native
    ) -> Transcript {
        let fps = timeline.preset.fps
        var words: [TranscriptWord] = []
        var utterances: [TranscriptUtterance] = []
        for part in parts {
            let placed = place(timeline: timeline, target: part.target, segments: part.segments)
            words.append(contentsOf: placed.words)
            utterances.append(contentsOf: placed.utterances)
        }
        words.sort(by: earlier)
        utterances.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return trackRank(lhs.track) < trackRank(rhs.track)
        }
        let text = utterances.map(\.text).joined(separator: " ")
        return Transcript(fps: fps, engine: engine.rawValue, text: text, words: words, utterances: utterances)
    }

    private static func place(
        timeline: Timeline,
        target: TranscriptTarget,
        segments: [SpokenSegment]
    ) -> (words: [TranscriptWord], utterances: [TranscriptUtterance]) {
        let fps = timeline.preset.fps
        let media = target.media
        let clips: [PlacedClip]
        if target.sourceOnly {
            clips = []
        } else if let audioIn = target.audioIn, let audioOut = target.audioOut {
            clips = soundClips(timeline).filter { clip in
                clip.track == .audio && clip.media == media && clip.sourceOut > audioIn && clip.sourceIn < audioOut
            }
        } else {
            clips = soundClips(timeline).filter { clip in
                clip.media == media && (target.clipID == nil || clip.id == target.clipID)
            }
        }
        var words: [TranscriptWord] = []
        var utterances: [TranscriptUtterance] = []
        for segment in segments {
            var placedWords: [TranscriptWord] = []
            for spoken in segment.words {
                if target.sourceOnly {
                    placedWords.append(contentsOf: sourceWords(spoken, media: media, fps: fps))
                } else {
                    placedWords.append(contentsOf: clipWords(spoken, clips: clips, fps: fps))
                }
            }
            words.append(contentsOf: placedWords)
            var group: [TranscriptWord] = []
            func flush() {
                guard let utterance = utterance(from: group, fps: fps) else { return }
                utterances.append(utterance)
                group.removeAll()
            }
            for word in placedWords.sorted(by: earlier) {
                if let previous = group.last,
                   previous.clip != word.clip || previous.media != word.media || word.start - previous.end > 0.35
                {
                    flush()
                }
                group.append(word)
            }
            flush()
        }
        return (words, utterances)
    }

    private static func clipWords(_ spoken: SpokenWord, clips: [PlacedClip], fps: Int) -> [TranscriptWord] {
        guard let spoken = cleaned(spoken) else { return [] }
        var result: [TranscriptWord] = []
        for clip in clips {
            let lower = max(spoken.start, clip.sourceIn)
            let upper = min(spoken.end, clip.sourceOut)
            guard upper - lower > 0.005 else { continue }
            let sourceIn = rounded3(lower)
            var sourceOut = rounded3(upper)
            if sourceOut <= sourceIn {
                sourceOut = rounded3(min(clip.sourceOut, sourceIn + 0.02))
            }
            guard sourceOut > sourceIn else { continue }
            let start = rounded3(clip.timelineStart + (sourceIn - clip.sourceIn))
            let end = rounded3(clip.timelineStart + (sourceOut - clip.sourceIn))
            guard end > start else { continue }
            result.append(
                TranscriptWord(
                    text: spoken.text,
                    media: clip.media,
                    clip: clip.id,
                    track: clip.track,
                    start: start,
                    end: end,
                    timecode: timecode(start, fps: fps),
                    endTimecode: timecode(end, fps: fps),
                    sourceIn: sourceIn,
                    sourceOut: sourceOut,
                    confidence: rounded3(min(1, max(0, spoken.confidence)))
                )
            )
        }
        return result
    }

    private static func sourceWords(_ spoken: SpokenWord, media: String, fps: Int) -> [TranscriptWord] {
        guard let spoken = cleaned(spoken) else { return [] }
        let start = rounded3(max(0, spoken.start))
        var end = rounded3(spoken.end)
        if end <= start { end = rounded3(start + 0.02) }
        guard end > start else { return [] }
        return [
            TranscriptWord(
                text: spoken.text,
                media: media,
                clip: nil,
                track: nil,
                start: start,
                end: end,
                timecode: timecode(start, fps: fps),
                endTimecode: timecode(end, fps: fps),
                sourceIn: start,
                sourceOut: end,
                confidence: rounded3(min(1, max(0, spoken.confidence)))
            ),
        ]
    }

    private static func cleaned(_ spoken: SpokenWord) -> SpokenWord? {
        let text = spoken.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("<|") else { return nil }
        guard spoken.start.isFinite, spoken.end.isFinite else { return nil }
        var start = spoken.start
        var end = spoken.end
        if end < start { swap(&start, &end) }
        if end == start { end = start + 0.02 }
        return SpokenWord(text: text, start: start, end: end, confidence: spoken.confidence)
    }

    private static func utterance(from words: [TranscriptWord], fps: Int) -> TranscriptUtterance? {
        let ordered = words.sorted(by: earlier)
        guard let first = ordered.first else { return nil }
        let end = ordered.map(\.end).max() ?? first.end
        let sourceOut = ordered.map(\.sourceOut).max() ?? first.sourceOut
        return TranscriptUtterance(
            text: ordered.map(\.text).joined(separator: " "),
            media: first.media,
            clip: first.clip,
            track: first.track,
            start: first.start,
            end: end,
            timecode: timecode(first.start, fps: fps),
            endTimecode: timecode(end, fps: fps),
            sourceIn: first.sourceIn,
            sourceOut: sourceOut
        )
    }

    private static func earlier(_ lhs: TranscriptWord, _ rhs: TranscriptWord) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return trackRank(lhs.track) < trackRank(rhs.track)
    }

    private static func trackRank(_ track: Track?) -> Int {
        switch track {
        case .video: 0
        case .split: 1
        case .audio: 2
        case .overlay: 3
        case nil: 4
        }
    }

    public struct PlacedClip: Encodable, Sendable {
        public var id: String
        public var track: Track
        public var media: String
        public var sourceIn: Double
        public var sourceOut: Double
        public var timelineStart: Double
    }

    /// Clips that actually play sound. A detached picture stays silent; its audio clip carries the words.
    public static func soundClips(_ timeline: Timeline) -> [PlacedClip] {
        let spans = Dictionary(uniqueKeysWithValues: timeline.spans().map { ($0.id, $0) })
        var result: [PlacedClip] = []
        for (track, clips) in [(Track.video, timeline.video), (.split, timeline.split)] {
            for clip in clips where clip.attached && !clip.sound.muted && clip.sound.gain > 0.0001 && !MediaPaths.isImageExtension(URL(fileURLWithPath: clip.media)) {
                guard let span = spans[clip.id] else { continue }
                let limit = max(0, clip.sourceOut - clip.sourceIn - 1 / Double(timeline.preset.fps))
                let slip = min(limit, max(-limit, Timebase.snap(clip.sound.slip, fps: timeline.preset.fps)))
                result.append(
                    PlacedClip(
                        id: clip.id,
                        track: track,
                        media: clip.media,
                        sourceIn: clip.sourceIn + max(0, -slip),
                        sourceOut: clip.sourceOut - max(0, slip),
                        timelineStart: span.start + max(0, slip)
                    )
                )
            }
        }
        for clip in timeline.overlay where clip.isMovie && !clip.sound.muted && clip.sound.gain > 0.0001 {
            result.append(PlacedClip(id: clip.id, track: .overlay, media: clip.media, sourceIn: clip.sourceIn,
                sourceOut: clip.sourceIn + clip.duration, timelineStart: clip.start))
        }
        for clip in timeline.audio where !clip.sound.muted && clip.sound.gain > 0.0001 {
            guard let span = spans[clip.id] else { continue }
            result.append(
                PlacedClip(
                    id: clip.id,
                    track: .audio,
                    media: clip.media,
                    sourceIn: clip.sourceIn,
                    sourceOut: clip.sourceOut,
                    timelineStart: span.start
                )
            )
        }
        return result
    }

    private static func pictureClip(id: String, timeline: Timeline) -> VideoClip? {
        timeline.video.first { $0.id == id } ?? timeline.split.first { $0.id == id }
    }

    private static func rounded3(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}
