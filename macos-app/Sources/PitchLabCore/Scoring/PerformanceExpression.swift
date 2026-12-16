import Foundation

/// Descriptive measurements, never score adjustments. Phrase IDs are indices in
/// the reviewed song, so a repeated pitch leads back to the right occurrence.
public struct PerformanceExpression: Sendable {
    public struct Phrase: Identifiable, Sendable {
        public let id: Int
        public let start: Double
        public let dynamics: VocalDynamics?
        public let notes: [Observation]
        public let rest: Range<Double>?
    }

    public struct Observation: Identifiable, Sendable {
        public let note: NoteEvent
        public var id: String { note.id }
        public let driftCents: Double?
        public let vibrato: VibratoEstimate?
        public let referenceVibrato: VibratoEstimate?
        public let entry: Entry?
        public let gap: Range<Double>?
    }

    public struct Entry: Sendable {
        public let cents: Double
        public let overshot: Bool
    }

    public let phrases: [Phrase]

    #if canImport(AVFoundation)
    public static func analyze(song: SongAnalysis, assets: PerformanceAssets) async throws -> Self {
        // Audio decoding is optional. Keep pitch review usable on a read failure.
        let voice = try? VocalDynamics.power(url: assets.voice)
        try Task.checkCancellation()
        let stem = try? VocalDynamics.power(url: URL(fileURLWithPath: song.vocal_stem))
        try Task.checkCancellation()
        return Self(phrases: song.phrases, singer: assets.contour, reference: song.pitch_contour,
                    voicePower: voice ?? [], referencePower: stem ?? [])
    }
    #endif

    init(phrases targets: [PracticePhrase], singer: [PitchContourPoint], reference: [PitchContourPoint],
         voicePower: [Double] = [], referencePower: [Double] = []) {
        let voice = Track(singer, threshold: 0.65), guide = Track(reference, threshold: 0.6)
        var results: [Phrase] = []
        for (index, phrase) in targets.enumerated() {
            var observations: [Observation] = []
            var bins = Set<Int>()
            var rest: Range<Double>?
            let notes = phrase.notes.sorted { $0.start_time < $1.start_time }
            for (i, note) in notes.enumerated() {
                guard note.average_confidence >= 0.6, note.end_time > note.start_time else { continue }
                let next = i + 1 < notes.count ? notes[i + 1] :
                    (index + 1 < targets.count ? targets[index + 1].notes.first : nil)
                if let next, next.start_time - note.end_time >= 0.4,
                   guide.window(note.end_time + 0.06, next.start_time - 0.06).isEmpty {
                    let pause = note.end_time..<next.start_time
                    let longest = rest.map { $0.upperBound - $0.lowerBound } ?? 0
                    if pause.upperBound - pause.lowerBound > longest { rest = pause }
                }
                let sung = voice.window(note.start_time, note.end_time)
                let original = guide.window(note.start_time, note.end_time)
                let common = Set(sung.map { Int($0.t * 20) }).intersection(original.map { Int($0.t * 20) })
                bins.formUnion(common)
                guard sung.count >= 4 else { continue }
                let previous = i > 0 ? notes[i - 1] : nil
                let entry = Self.entry(note, previous: previous, voice: voice, guide: guide)
                let gap = Self.interruption(sung, guide: guide)
                // Omit attacks and releases. Never bridge a rest to infer a sustained note.
                let start = note.start_time + 0.1, end = note.end_time - 0.06
                let held = voice.continuous(start, end), target = guide.continuous(start, end)
                let vibrato = held.flatMap(VibratoEstimate.measure)
                let referenceVibrato = target.flatMap(VibratoEstimate.measure)
                var drift: Double?
                if end - start >= 0.85, let held, let target {
                    // Compare the pitch centers of both performances, not the raw
                    // peaks of their vibratos or the distance from a MIDI block.
                    let third = (end - start) / 3
                    func movement(_ points: [PitchContourPoint]) -> Double {
                        let a = points.prefix { $0.t < start + third }
                        let b = points.suffix(from: points.firstIndex { $0.t >= end - third } ?? points.endIndex)
                        return PitchScorer.centsDeviation(userHz: Self.center(b), refHz: Self.center(a))
                    }
                    drift = movement(held) - movement(target)
                }
                if drift != nil || vibrato != nil || referenceVibrato != nil || entry != nil || gap != nil {
                    observations.append(Observation(note: note, driftCents: drift, vibrato: vibrato,
                        referenceVibrato: referenceVibrato, entry: entry, gap: gap))
                }
            }
            let dynamics = VocalDynamics.compare(voice: voicePower, reference: referencePower, bins: bins)
            results.append(Phrase(id: index, start: phrase.start_time, dynamics: dynamics, notes: observations, rest: rest))
        }
        phrases = results
    }

    private static func center(_ points: ArraySlice<PitchContourPoint>) -> Double {
        let values = points.map(\.f0).sorted()
        guard !values.isEmpty else { return 0 }
        let trim = values.count / 10
        let middle = values.dropFirst(trim).dropLast(trim)
        return exp(middle.reduce(0.0) { $0 + log($1) } / Double(middle.count))
    }

    private static func entry(_ note: NoteEvent, previous: NoteEvent?, voice: Track, guide: Track) -> Entry? {
        let t = note.start_time
        guard let previous, previous.average_confidence >= 0.6, previous.duration >= 0.15,
              (0...0.12).contains(t - previous.end_time), abs(note.midi_note - previous.midi_note) >= 2,
              note.duration >= 0.32 else { return nil }
        func error(_ start: Double, _ end: Double) -> Double? {
            guard let a = voice.continuous(start, end), let b = guide.continuous(start, end) else { return nil }
            return PitchScorer.centsDeviation(userHz: center(a[...]), refHz: center(b[...]))
        }
        guard let prior = error(previous.end_time - 0.14, previous.end_time), abs(prior) <= 40,
              let initial = error(t, t + 0.12), (55...500).contains(abs(initial)),
              let settled = error(t + 0.16, t + 0.31), abs(settled) <= 30 else { return nil }
        return Entry(cents: initial, overshot: (note.midi_note > previous.midi_note) == (initial > 0))
    }

    private static func interruption(_ points: [PitchContourPoint], guide: Track) -> Range<Double>? {
        for i in 1..<(points.count - 2) {
            let a = points[i].t, b = points[i + 1].t
            guard b - a >= 0.2, a - points[i - 1].t <= 0.06, points[i + 2].t - b <= 0.06,
                  guide.continuous(a, b) != nil else { continue }
            return a..<b
        }
        return nil
    }

    private struct Track {
        let frames: [PitchContourPoint]

        init(_ points: [PitchContourPoint], threshold: Double) {
            frames = points.filter { $0.c >= threshold && $0.c.isFinite && $0.t.isFinite && $0.t >= 0 &&
                $0.f0.isFinite && $0.f0 > 0 }.sorted { $0.t < $1.t }
        }

        func window(_ start: Double, _ end: Double) -> [PitchContourPoint] {
            var lo = 0, hi = frames.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if frames[mid].t < start { lo = mid + 1 } else { hi = mid }
            }
            return Array(frames[lo...].prefix { $0.t < end })
        }

        func continuous(_ start: Double, _ end: Double) -> [PitchContourPoint]? {
            let frames = window(start, end)
            guard frames.count >= 4, let first = frames.first, let last = frames.last,
                  first.t - start <= 0.05, end - last.t <= 0.05,
                  zip(frames, frames.dropFirst()).allSatisfy({ $1.t > $0.t && $1.t - $0.t <= 0.06 }) else { return nil }
            return frames
        }
    }
}