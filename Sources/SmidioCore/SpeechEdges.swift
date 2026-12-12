import Foundation

/// Aligns Whisper word edges to the audio's own onsets and offsets.
public enum SpeechEdges {
    /// Pulls each word's edges onto the nearest speech onset and offset.
    /// Continuous speech with no silence nearby keeps the recognizer's time.
    public static func refine(segments: [SpokenSegment], samples: [Float], sampleRate: Double) -> [SpokenSegment] {
        guard sampleRate > 0, samples.count > 1 else { return segments }
        let envelope = rmsEnvelope(samples: samples, sampleRate: sampleRate)
        guard let threshold = speechThreshold(envelope) else { return segments }
        let duration = Double(samples.count) / sampleRate
        return segments.map { segment in
            SpokenSegment(words: refine(words: segment.words, envelope: envelope, threshold: threshold, duration: duration))
        }
    }

    private static func refine(
        words: [SpokenWord],
        envelope: [(time: Double, power: Double)],
        threshold: Double,
        duration: Double
    ) -> [SpokenWord] {
        var refined: [SpokenWord] = []
        for (index, word) in words.enumerated() {
            let previousEnd = refined.last?.end ?? 0
            let nextStart = index + 1 < words.count ? words[index + 1].start : duration
            let start = nearestEdge(
                around: word.start,
                from: max(previousEnd, word.start - 0.4),
                to: min(word.end, max(word.start, word.start + 0.4)),
                envelope: envelope,
                threshold: threshold,
                onset: true
            )
            let end = nearestEdge(
                around: word.end,
                from: max(start, word.end - 0.4),
                to: min(nextStart, word.end + 0.4),
                envelope: envelope,
                threshold: threshold,
                onset: false
            )
            var spoken = word
            if end > start {
                spoken.start = start
                spoken.end = end
            }
            refined.append(spoken)
        }
        return refined
    }

    private static func nearestEdge(
        around target: Double,
        from lower: Double,
        to upper: Double,
        envelope: [(time: Double, power: Double)],
        threshold: Double,
        onset: Bool
    ) -> Double {
        guard upper > lower else { return target }
        var best: (time: Double, distance: Double)?
        if !onset, let last = envelope.last, last.power >= threshold, last.time >= lower, last.time <= upper + 0.02 {
            best = (last.time, abs(last.time - target))
        }
        for index in 1..<envelope.count {
            let previous = envelope[index - 1]
            let current = envelope[index]
            guard current.time >= lower, previous.time <= upper else { continue }
            let crossed = onset
                ? previous.power < threshold && current.power >= threshold
                : previous.power >= threshold && current.power < threshold
            guard crossed else { continue }
            let distance = abs(current.time - target)
            if best == nil || distance < best!.distance {
                best = (current.time, distance)
            }
        }
        return best?.time ?? target
    }

    private static func rmsEnvelope(samples: [Float], sampleRate: Double) -> [(time: Double, power: Double)] {
        let hop = max(1, Int((0.01 * sampleRate).rounded()))
        var envelope: [(time: Double, power: Double)] = []
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + hop)
            var sum = 0.0
            for sample in samples[index..<end] {
                let value = Double(sample)
                sum += value * value
            }
            let rms = (sum / Double(end - index)).squareRoot()
            envelope.append((Double(index) / sampleRate, rms))
            index += hop
        }
        return envelope
    }

    private static func speechThreshold(_ envelope: [(time: Double, power: Double)]) -> Double? {
        let powers = envelope.map(\.power).sorted()
        guard let peak = powers.last, peak > 0.01 else { return nil }
        let noise = powers[powers.count / 10]
        return min(peak * 0.25, max(noise * 6, peak * 0.08))
    }
}
