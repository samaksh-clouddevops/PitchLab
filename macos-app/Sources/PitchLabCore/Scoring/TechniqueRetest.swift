import Foundation

/// The exercise timeline starts at 1.2 s; only sourceIDs refer to the song timeline.
struct SavedTechniqueSet: Codable, Sendable {
    let baselineID: String?
    let phrase: Int
    let sourceIDs: [String]
    let frequencies: [Double]
    let kind: TechniqueDrill.Kind
    let target: String
    let results: [TechniqueMeasurement]

    init(_ drill: TechniqueDrill) {
        baselineID = drill.baselineID
        phrase = drill.phraseIndex
        sourceIDs = drill.sourceIDs
        frequencies = drill.notes.map(\.frequency_hz)
        kind = drill.kind
        target = drill.historyKey
        results = drill.repetitions
    }
}

public struct TechniqueRetest: Identifiable, Sendable {
    public struct Change: Sendable {
        public let before: Double
        public let after: Double
    }

    public let id: String
    public let phrase: Int
    public let kind: TechniqueDrill.Kind
    public let notes: String
    public let start: Double
    public let coverage: Change?
    public let technique: Change?

    // Match first, then load audio only for a pair that actually has saved drills.
    static func linkedSets(store: PracticeSessionStore, before: PracticeSession, after: PracticeSession) throws -> [SavedTechniqueSet] {
        guard PerformanceReview.comparable(before, after), before.createdAt < after.createdAt,
              before.result.completedSelection == true, after.result.completedSelection == true else { return [] }
        return try store.techniqueHistory(after: before.createdAt, through: after.createdAt, limit: -1)
            .filter { $0.baselineID == before.id }
    }

    struct Voice {
        let track: PerformanceExpression.Track
        let power: [Double]
        let scores: [String: NotePracticeResult]

        init(_ take: PracticeSession, contour: [PitchContourPoint], power: [Double]) {
            track = PerformanceExpression.Track(contour, threshold: 0.65)
            self.power = power
            let grouped = Dictionary(grouping: take.result.noteResults, by: \.id)
            scores = grouped.compactMapValues { $0.count == 1 ? $0.first : nil }
        }
    }

    static func compare(sets: [SavedTechniqueSet], phrases: [PracticePhrase], reference: [PitchContourPoint],
                        referencePower: [Double], before: Voice, after: Voice) -> [Self] {
        let guide = PerformanceExpression.Track(reference, threshold: 0.6)
        var seen = Set<String>()
        return sets.compactMap { set in
            guard phrases.indices.contains(set.phrase), seen.insert(set.target).inserted else { return nil }
            let phrase = phrases[set.phrase]
            let targets = set.sourceIDs.compactMap { id in phrase.notes.first { $0.id == id } }
            let pair = set.kind == .landing || set.kind == .legato
            guard targets.count == (pair ? 2 : 1), targets.map(\.id) == set.sourceIDs,
                  targets.map(\.frequency_hz) == set.frequencies, let first = targets.first,
                  let last = targets.last else { return nil }
            func matched(_ voice: Voice) -> Double? {
                var total = 0.0
                for note in targets {
                    guard let score = voice.scores[note.id], score.voicedFrameCount >= 3, score.coverage >= 60 else { return nil }
                    total += score.pitchAccuracy * score.coverage / 100
                }
                return total / Double(targets.count)
            }
            func change(_ measure: (Voice) -> Double?) -> Change? {
                guard let a = measure(before), let b = measure(after), a.isFinite, b.isFinite else { return nil }
                return Change(before: a, after: b)
            }
            let coverage = change(matched)
            var technique: Change?
            if coverage != nil {
                switch set.kind {
                case .steady:
                    let start = first.start_time + 0.1, end = first.end_time - 0.06
                    func drift(_ track: PerformanceExpression.Track) -> Double? {
                        guard end - start >= 0.85, let points = track.continuous(start, end) else { return nil }
                        return PerformanceExpression.movement(points, start, end)
                    }
                    if let target = drift(guide) { technique = change { voice in drift(voice.track).map { abs($0 - target) } } }
                case .landing:
                    let t = last.start_time
                    if last.duration >= 0.16, let ref = guide.continuous(t, t + 0.12) {
                        technique = change { voice in
                            guard let entry = voice.track.continuous(t, t + 0.12) else { return nil }
                            return abs(PitchScorer.centsDeviation(userHz: PerformanceExpression.center(entry[...]),
                                                                 refHz: PerformanceExpression.center(ref[...])))
                        }
                    }
                case .legato:
                    // Include the join, but never count a rest in the reference as a dropout.
                    let a = first.start_time, b = last.end_time
                    if guide.continuous(a, b) != nil {
                        technique = change { voice in
                            let frames = voice.track.window(a, b)
                            guard let start = frames.first, let end = frames.last,
                                  start.t - a <= 0.06, b - end.t <= 0.06 else { return nil }
                            let gap = zip(frames, frames.dropFirst()).map { $1.t - $0.t }.max() ?? 0
                            return gap >= 0.12 ? gap * 1000 : 0
                        }
                    }
                case .swell:
                    // Use the same voiced 50 ms bins for all three recordings.
                    func bins(_ track: PerformanceExpression.Track) -> Set<Int> {
                        Set(phrase.notes.flatMap { track.window($0.start_time, $0.end_time).map { Int($0.t * 20) } })
                    }
                    let common = bins(guide).intersection(bins(before.track)).intersection(bins(after.track)).filter { i in
                        [before.power, after.power, referencePower].allSatisfy { $0.indices.contains(i) && $0[i].isFinite && $0[i] > 1e-8 }
                    }
                    technique = change { voice in
                        guard let levels = VocalDynamics.compare(voice: voice.power, reference: referencePower, bins: common) else { return nil }
                        return abs(levels.singer.contrastDB - levels.reference.contrastDB)
                    }
                }
            }
            return Self(id: set.target, phrase: set.phrase, kind: set.kind,
                        notes: targets.map(\.note_name).joined(separator: " → "), start: first.start_time,
                        coverage: coverage, technique: technique)
        }
    }
}