import Foundation

/// A selection's aggregate score belongs only to that selection. In particular,
/// never assign a full-song average to all of its individual phrases.
public struct SongMastery: Sendable {
    public enum Status: String, Sendable {
        case untried = "Not attempted", practicing = "Needs practice", consistent = "Consistent"
        case mastered = "Mastered", rest = "Rest", unavailable = "No target"
    }
    public enum Stage: Sendable { case unavailable, rest, phrases, connect, fullSong, tryWithoutGuide, independent }

    public struct Selection: Sendable, Equatable {
        public let start: Int // zero-based index in the analyzed song
        public let count: Int
        public let muteGuide: Bool
        public init(start: Int, count: Int = 1, muteGuide: Bool = false) {
            self.start = start
            self.count = count
            self.muteGuide = muteGuide
        }
    }

    public struct Metric: Sendable {
        public let mean: Double?
        public let mastered: Bool
        public let decline: Double?
        fileprivate init(_ values: [Double], goal: Double) {
            let recent = values.prefix(3)
            let average = recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
            mean = average
            mastered = recent.count == 3 && recent.allSatisfy { $0 >= goal }
            if values.count == 6, let average {
                let drop = values.suffix(3).reduce(0, +) / 3 - average
                decline = drop >= 10 ? drop : nil
            } else { decline = nil }
        }
    }

    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let status: Status
        public let pitch: Metric
        public let timing: Metric
        public let coverage: Metric
        public let attempts: Int
        public let lastDate: Date?
        public let focus: String
        public var declining: Bool { pitch.decline != nil || timing.decline != nil || coverage.decline != nil }
        fileprivate let strength: Double

        fileprivate init(index: Int, valid: Bool, samples: [Sample]) {
            id = index
            let recent = samples.prefix(3)
            attempts = recent.count
            lastDate = recent.first?.date
            pitch = Metric(samples.map(\.pitch), goal: 85)
            timing = Metric(samples.map(\.timing), goal: 80)
            coverage = Metric(samples.map(\.coverage), goal: 85)
            let scores = [("Pitch", (pitch.mean ?? 0) / 85), ("Timing", (timing.mean ?? 0) / 80),
                          ("Coverage", (coverage.mean ?? 0) / 85)]
            let weakest = scores.min { $0.1 < $1.1 }!
            strength = weakest.1
            if !valid { status = .unavailable }
            else if recent.isEmpty { status = .untried }
            else if recent.first?.comfort == false { status = .rest }
            else if recent.count == 3 && recent.allSatisfy(\.passed) && recent.filter({ $0.comfort == true }).count >= 2 {
                status = .mastered
            } else if recent.count >= 2 && recent.prefix(2).allSatisfy(\.passed) { status = .consistent }
            else { status = .practicing }

            if status == .rest { focus = "Rest before singing again" }
            else if recent.isEmpty { focus = "Get a first complete take" }
            else if weakest.1 < 1 { focus = weakest.0 }
            else if recent.contains(where: { !$0.heard }) { focus = "Sing every note" }
            else if status == .mastered { focus = "Review" }
            else if recent.count == 3 && recent.allSatisfy(\.passed) { focus = "Check comfort ratings in Progress" }
            else { focus = "Repeat for consistency" }
        }
    }

    fileprivate struct Sample {
        let date: Date
        let pitch, timing, coverage: Double
        let comfort, guide: Bool?
        let heard: Bool
        var passed: Bool { heard && comfort != false && pitch >= 85 && timing >= 80 && coverage >= 85 }
    }

    public let rows: [Row]
    public let stage: Stage
    public let next: Selection?
    public let weakest: Row?
    public let review: Row?
    public let connected: Int
    public let nextPairPasses: Int
    public let fullPasses: Int
    public let guideOffPasses: Int
    public var mastered: Int { rows.filter { $0.status == .mastered }.count }
    public var percent: Int { rows.isEmpty ? 0 : 100 * mastered / rows.count }

    public init(store: PracticeSessionStore, fileHash: String, songID: UUID, phrases: [PracticePhrase],
                steps: Int, rate: Double, level: SkillLevel, mode: String) throws {
        let ids = phrases.map(\.id)
        let unique = Set(ids).count == ids.count
        let targets = phrases.map { $0.notes.sorted { $0.start_time < $1.start_time }.map(\.id) }
        let valid = phrases.indices.map { i in
            unique && Set(targets[i]).count == targets[i].count && phrases[i].notes.contains {
                $0.duration >= 0.2 && $0.average_confidence >= 0.6 && $0.end_time > $0.start_time
                    && (65...1050).contains($0.frequency_hz)
            }
        }
        var samples: [Range<Int>: [Sample]] = [:]
        // Stream the indexed recording history, retaining at most six summaries
        // per selection. SQLite's primary key gives each take exactly one vote.
        try store.readSessions(limit: -1, offset: 0, fileHash: fileHash) { session in
            try Task.checkCancellation()
            let score = session.result
            guard score.completedSelection == true, score.isLoopPass != true, score.comparison == nil,
                  let key = score.keyContext, key.songID == songID, key.steps == steps, key.rate == rate,
                  rate > 0, rate.isFinite, key.tolerance == level.rawValue, !key.matchOctaves,
                  key.mode == mode, mode == "Match" || mode == "Sing Along",
                  let first = key.phrases.first, let start = ids.firstIndex(of: first),
                  key.phrases.count <= ids.count - start else { return }
            let range = start..<(start + key.phrases.count)
            guard range.count <= 4 || range.count == ids.count,
                  (samples[range]?.count ?? 0) < 6, ids[range].elementsEqual(key.phrases),
                  valid[range].allSatisfy({ $0 }), targets[range].joined().elementsEqual(score.noteResults.map(\.id)),
                  [score.pitchAccuracy, score.timingAccuracy, score.durationAccuracy].allSatisfy({ (0...100).contains($0) })
            else { return }
            samples[range, default: []].append(Sample(date: session.createdAt, pitch: score.pitchAccuracy,
                timing: score.timingAccuracy, coverage: score.durationAccuracy, comfort: score.feltComfortable,
                guide: score.usedVocalGuide, heard: score.noteResults.allSatisfy { $0.voicedFrameCount >= 3 }))
        }
        let results = phrases.indices.map { i in Row(index: i, valid: valid[i], samples: samples[i..<(i + 1)] ?? []) }
        rows = results
        let weak = results.filter { $0.status == .practicing || $0.status == .consistent }.min {
            if $0.status != $1.status { return $0.status == .practicing }
            if $0.strength != $1.strength { return $0.strength < $1.strength }
            return $0.id < $1.id
        }
        weakest = weak
        review = results.filter { $0.status == .mastered }.min {
            ($0.lastDate ?? .distantPast) < ($1.lastDate ?? .distantPast)
        }
        var joins = Set<Int>()
        func comfortablePasses(_ range: Range<Int>) -> [Sample] {
            (samples[range] ?? []).prefix(2).filter { $0.passed && $0.comfort == true }
        }
        for range in samples.keys where range.count > 1 && range.count < ids.count {
            if comfortablePasses(range).count == 2 {
                joins.formUnion(range.dropLast())
            }
        }
        connected = joins.count
        let gap = ids.count > 2 ? ids.indices.dropLast().first(where: { !joins.contains($0) }) : nil
        nextPairPasses = gap.map { comfortablePasses($0..<($0 + 2)).count } ?? 0
        let passes = comfortablePasses(0..<ids.count)
        fullPasses = passes.count
        guideOffPasses = passes.filter { $0.guide == false }.count
        if samples.values.contains(where: { $0.first?.comfort == false }) {
            stage = .rest; next = nil
        } else if let focus = weak ?? results.first(where: { $0.status == .untried }) {
            stage = .phrases; next = Selection(start: focus.id)
        } else if results.isEmpty || valid.contains(false) {
            stage = .unavailable; next = nil
        } else if let gap {
            stage = .connect; next = Selection(start: gap, count: 2)
        } else if fullPasses < 2 {
            stage = .fullSong; next = Selection(start: 0, count: ids.count)
        } else if guideOffPasses < 2 {
            stage = .tryWithoutGuide; next = Selection(start: 0, count: ids.count, muteGuide: true)
        } else {
            stage = .independent; next = nil
        }
    }
}