import Foundation

/// A temporary target in absolute song time. It is never a library phrase.
public struct GuidedLoop: Sendable {
    public let target: PracticePhrase
    public var range: ClosedRange<Double> { target.start_time...target.end_time }

    public init?(_ a: Double, _ b: Double, duration: Double, notes: [NoteEvent]) {
        guard a.isFinite, b.isFinite, duration.isFinite, duration > 0 else { return nil }
        let start = max(0, min(a, b)), end = min(duration, max(a, b))
        guard end - start >= 0.1 - 1e-9 else { return nil }
        let clipped = notes.compactMap { note -> NoteEvent? in
            let left = max(start, note.start_time), right = min(end, note.end_time)
            guard right > left else { return nil }
            if left == note.start_time && right == note.end_time { return note }
            return NoteEvent(start_time: left, end_time: right, duration: right - left,
                midi_note: note.midi_note, fractional_midi: note.fractional_midi, note_name: note.note_name,
                frequency_hz: note.frequency_hz, target_frequency_hz: note.target_frequency_hz,
                pitch_deviation_cents: note.pitch_deviation_cents, average_confidence: note.average_confidence,
                average_rms: note.average_rms)
        }
        target = PracticePhrase(id: "loop:\(start):\(end)", section: "A–B", start_time: start,
            end_time: end, duration: end - start, note_count: clipped.count, notes: clipped)
    }

    public static func weakest(_ results: [NotePracticeResult]) -> String? {
        results.filter { $0.pitchAccuracy < 80 || $0.coverage < 60 || $0.voicedFrameCount == 0 }
            .min { $0.pitchAccuracy * $0.coverage < $1.pitchAccuracy * $1.coverage }?.id
    }

    public static func nextSpeed(_ rate: Double) -> Double {
        min(1, (rate * 100 + 5).rounded() / 100)
    }

    public static func beatDuration(bpm: Double?, speed: Double) -> Double? {
        guard let bpm, (20...400).contains(bpm), (0.65...1).contains(speed) else { return nil }
        return 60 / bpm / speed
    }
}

public struct WaveformWindow: Sendable {
    public let start, span: Double

    public init(duration: Double, zoom: Int, center: Double) {
        let length = max(0.001, duration)
        span = length / Double(min(16, max(1, zoom)))
        start = min(length - span, max(0, center - span / 2))
    }

    public func time(at fraction: Double) -> Double { start + span * min(1, max(0, fraction)) }

    public func beats(bpm: Double?, offset: Double, width: Double) -> [Double] {
        guard let period = GuidedLoop.beatDuration(bpm: bpm, speed: 1), offset.isFinite,
              width / span * period >= 5 else { return [] }
        let first = offset + ceil((start - offset) / period) * period
        return Array(stride(from: first, through: start + span, by: period).prefix(2048))
    }
}