import Foundation

/// Pitch and mean square power from one tracker window. Never persisted.
public struct TechniqueFrame: Sendable {
    public let time: Double
    public let hz: Double
    public let power: Double
    public let confidence: Double

    public init(time: Double, hz: Double, power: Double, confidence: Double) {
        self.time = time
        self.hz = hz
        self.power = power
        self.confidence = confidence
    }
}

public struct TechniqueMeasurement: Codable, Sendable {
    public let pitch: Double
    public let coverage: Double
    public let gapMS: Double?
    public let driftCents: Double?
    public let riseDB: Double?
    public let fallDB: Double?
    public let landingCents: Double?
    public let vibratoHz: Double?
    public let vibratoDepth: Double?

    init?(drill: TechniqueDrill, frames: [TechniqueFrame]) {
        guard let first = drill.notes.first, let last = drill.notes.last else { return nil }
        let heard = frames.filter {
            $0.time >= first.start_time && $0.time < last.end_time && (65...1050).contains($0.hz) &&
            $0.confidence.isFinite && $0.confidence >= 0.65
        }.sorted { $0.time < $1.time }
        guard !heard.isEmpty, zip(heard, heard.dropFirst()).allSatisfy({ $0.time < $1.time }) else { return nil }
        let score = PitchScorer.evaluateAttempt(userContour: heard.map { ($0.time, $0.hz) },
            targetNotes: drill.notes, tolerance: drill.level, fixedWindows: true)
        guard score.noteResults.allSatisfy({ $0.voicedFrameCount >= 3 && $0.coverage >= 60 }) else { return nil }
        pitch = score.pitchAccuracy
        coverage = score.durationAccuracy
        let gap = zip(heard, heard.dropFirst()).map { $1.time - $0.time }.max() ?? 0
        gapMS = gap >= 0.12 ? gap * 1000 : nil

        // Use equal time windows, not thirds of the available frames: a missing
        // ending must not turn a mid-note accent into evidence of a fade.
        func median(_ start: Double, _ end: Double, _ value: (TechniqueFrame) -> Double) -> Double? {
            let window = heard.filter { $0.time >= start && $0.time < end && value($0).isFinite && value($0) > 0 }
            guard window.count >= 3, let a = window.first, let b = window.last,
                  a.time - start <= 0.06, end - b.time <= 0.06,
                  zip(window, window.dropFirst()).allSatisfy({ $1.time - $0.time <= 0.065 }) else { return nil }
            let sorted = window.map(value).sorted()
            return sorted[sorted.count / 2]
        }
        let t = first.start_time
        if drill.kind == .swell {
            guard let a = median(t + 0.15, t + 0.65, { $0.power }),
                  let b = median(t + 1.25, t + 1.75, { $0.power }),
                  let c = median(t + 2.35, t + 2.85, { $0.power }) else { return nil }
            riseDB = 10 * (log10(b) - log10(a))
            fallDB = 10 * (log10(c) - log10(b))
        } else { riseDB = nil; fallDB = nil }

        if drill.kind == .landing, let initial = median(last.start_time, last.start_time + 0.16, { $0.hz }) {
            landingCents = PitchScorer.centsDeviation(userHz: initial, refHz: last.frequency_hz)
        } else { landingCents = nil }

        let hold = heard.filter { $0.time >= t + 0.1 && $0.time < last.end_time - 0.06 }
        if drill.notes.count == 1, let a = hold.first, let b = hold.last,
           a.time <= t + 0.16, b.time >= last.end_time - 0.12,
           zip(hold, hold.dropFirst()).allSatisfy({ $1.time - $0.time <= 0.06 }),
           let early = median(t + 0.15, t + 0.85, { $0.hz }),
           let late = median(t + 2.15, t + 2.85, { $0.hz }) {
            driftCents = PitchScorer.centsDeviation(userHz: late, refHz: early)
            let vibrato = VibratoEstimate.measure(hold.map { PitchContourPoint(t: $0.time, f0: $0.hz, c: $0.confidence) })
            vibratoHz = vibrato?.rateHz
            vibratoDepth = vibrato?.depthCents
        } else { driftCents = nil; vibratoHz = nil; vibratoDepth = nil }
    }
}