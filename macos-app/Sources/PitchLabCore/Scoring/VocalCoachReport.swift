import Foundation

/// Trends are descriptive. Neither drills nor recommendations create song scores.
public struct VocalCoachReport: Sendable {
    public struct Weekly: Sendable {
        public let targets: Int
        public let prior: Metrics
        public let recent: Metrics
    }

    public struct Metrics: Sendable {
        public let pitch, timing, coverage: Double

        init(_ groups: [[PracticeSession]]) {
            func mean(_ field: KeyPath<ScoreResult, Double>) -> Double {
                groups.reduce(0.0) { total, days in
                    total + days.reduce(0.0) { $0 + $1.result[keyPath: field] } / Double(days.count)
                } / Double(groups.count)
            }
            pitch = mean(\.pitchAccuracy)
            timing = mean(\.timingAccuracy)
            coverage = mean(\.durationAccuracy)
        }
    }

    public struct Plan: Identifiable, Sendable {
        public var id: String { take.id }
        public let take: PracticeSession
        public let context: PracticeKeyContext
        public let rate: Double
        public let recurring: ExerciseKind?
        public let songCount: Int
        public let ready: Bool
    }

    public struct Record: Identifiable, Sendable {
        public var id: String { latest.id }
        public let latest: PracticeSession
        public let best: PracticeSession
        public let days: Int
        public let spread: Double
    }

    public struct DrillTrend: Identifiable, Sendable {
        public var id: String { kind.rawValue }
        public let kind: TechniqueDrill.Kind
        public let phrase: Int
        public let pitches: [String]
        public let previous: Double?
        public let current: Double?

        // All three reps must support the measurement. A dropout isn't a stable hold.
        private static func median(_ set: SavedTechniqueSet) -> Double? {
            let values = set.results.compactMap { result -> Double? in
                switch set.kind {
                case .steady: return result.driftCents.map(abs)
                case .landing: return result.landingCents.map(abs)
                case .legato: return result.gapMS ?? 0
                case .swell:
                    guard let rise = result.riseDB, let fall = result.fallDB else { return nil }
                    return min(rise, -fall)
                }
            }
            return values.count == 3 ? values.sorted()[1] : nil
        }

        init(_ set: SavedTechniqueSet, earlier: SavedTechniqueSet?) {
            kind = set.kind
            phrase = set.phrase
            pitches = set.frequencies.map { FrequencyNote.from(hz: $0).noteName }
            current = Self.median(set)
            previous = earlier.flatMap(Self.median)
        }
    }

    public let weekly: Weekly?
    public let practiceDays: Int
    public let records: [Record]
    public let plans: [Plan]
    public let rest: Bool
    public let drills: [DrillTrend]

    private struct Target: Hashable {
        let key: PracticeKeyContext
        let file: String
        let guide: Bool
        let notes: [String]

        init?(_ take: PracticeSession) {
            let score = take.result
            guard let key = score.keyContext, let rate = key.rate, (0.65...1).contains(rate),
                  SkillLevel(rawValue: key.tolerance) != nil, !key.phrases.isEmpty, !key.matchOctaves,
                  ["Match", "Sing Along", "Performance"].contains(key.mode), !take.fileHash.isEmpty,
                  score.completedSelection == true, score.comparison == nil, score.isLoopPass == false,
                  let guide = score.usedVocalGuide, score.noteResults.contains(where: { $0.voicedFrameCount >= 3 })
            else { return nil }
            notes = score.noteResults.map(\.id)
            guard Set(notes).count == notes.count else { return nil }
            self.key = key
            self.guide = guide
            file = take.fileHash
        }
    }

    init(sessions: [PracticeSession], sets: [SavedTechniqueSet] = [], now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        func since(_ days: Int) -> Date { calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today }
        let recent = since(7), prior = since(14), cutoff = since(28)
        let history = sessions.filter { $0.createdAt <= now }.sorted { $0.createdAt > $1.createdAt }
        let pause = history.contains { $0.createdAt >= today && $0.result.feltComfortable == false }
        rest = pause
        var groups: [Target: [PracticeSession]] = [:]
        var ids = Set<String>(), rated = Set<String>(), avoided = Set<String>()
        var dates = Set<Date>()
        for take in history where ids.insert(take.id).inserted {
            if let comfort = take.result.feltComfortable, rated.insert(take.fileHash).inserted, !comfort {
                avoided.insert(take.fileHash)
            }
            guard let target = Target(take) else { continue }
            groups[target, default: []].append(take)
            if take.createdAt >= recent { dates.insert(calendar.startOfDay(for: take.createdAt)) }
        }
        practiceDays = dates.count
        var weekA: [[PracticeSession]] = [], weekB: [[PracticeSession]] = []
        var bests: [Record] = [], candidates: [Plan] = []
        var recurringSongs: [ExerciseKind: Set<String>] = [:]
        var visited: [UUID: Set<String>] = [:]
        // Only the newest setup for a phrase can prescribe practice, even after changing speed.
        let ordered = groups.sorted { $0.value[0].createdAt > $1.value[0].createdAt }
        for (target, takes) in ordered {
            var seen = Set<Date>()
            let days = takes.filter { seen.insert(calendar.startOfDay(for: $0.createdAt)).inserted }
            let current = days.filter { $0.createdAt >= recent }
            let earlier = days.filter { $0.createdAt >= prior && $0.createdAt < recent }
            if !current.isEmpty && !earlier.isEmpty { weekA.append(earlier); weekB.append(current) }
            let latest = takes[0]
            if days.count >= 2, let best = takes.max(by: { $0.result.overallScore < $1.result.overallScore }) {
                let values = days.prefix(5).map { $0.result.overallScore }
                bests.append(Record(latest: latest, best: best, days: values.count,
                                    spread: (values.max() ?? 0) - (values.min() ?? 0)))
            }
            let key = target.key
            guard !pause, !avoided.contains(target.file), latest.createdAt >= cutoff, key.mode != "Performance",
                  key.phrases.count == 1, let phrase = key.phrases.first, let rate = key.rate,
                  visited[key.songID, default: []].insert(phrase).inserted else { continue }
            let window = days.prefix(3).filter { $0.createdAt >= cutoff }
            let ready = window.count >= 2 && window.prefix(2).allSatisfy {
                DailyPracticePlan.metGoal($0) && $0.result.timingAccuracy >= 80 && $0.result.lesson?.noteID == nil
            }
            var focus: ExerciseKind?
            if let kind = ExerciseKind.suggested(by: latest.result),
               window.dropFirst().contains(where: { ExerciseKind.suggested(by: $0.result) == kind }) {
                focus = kind
                recurringSongs[kind, default: []].insert(target.file)
            }
            let speeds = DailyPracticePlan.speeds
            var next = rate
            if ready { next = speeds.first { $0 > rate } ?? rate }
            else if latest.result.pitchAccuracy < 65 || latest.result.durationAccuracy < 60 {
                next = speeds.last { $0 < rate } ?? rate
            }
            candidates.append(Plan(take: latest, context: key, rate: next, recurring: focus, songCount: 0, ready: ready))
        }
        weekly = weekA.isEmpty ? nil : Weekly(targets: weekA.count, prior: Metrics(weekA), recent: Metrics(weekB))
        records = Array(bests.prefix(5))
        var selected = Set<String>()
        let ranked = candidates.map { plan in
            let count = plan.recurring.flatMap { recurringSongs[$0]?.count } ?? 0
            return Plan(take: plan.take, context: plan.context, rate: plan.rate, recurring: plan.recurring,
                        songCount: count, ready: plan.ready)
        }.sorted { a, b in
            if a.songCount != b.songCount { return a.songCount > b.songCount }
            if a.ready != b.ready { return !a.ready }
            return a.take.createdAt > b.take.createdAt
        }
        plans = Array(ranked.filter { selected.insert($0.take.fileHash).inserted }.prefix(3))
        drills = TechniqueDrill.Kind.allCases.compactMap { kind in
            guard let i = sets.firstIndex(where: { $0.kind == kind }) else { return nil }
            let previous = sets.dropFirst(i + 1).first { $0.target == sets[i].target }
            return DrillTrend(sets[i], earlier: previous)
        }
    }
}

extension PracticeSessionStore {
    public func vocalCoach(now: Date = Date(), calendar: Calendar = .current) throws -> VocalCoachReport {
        var history: [PracticeSession] = []
        try readSessions(limit: 500, offset: 0, fileHash: nil) { history.append($0) }
        let sets = try techniqueHistory(after: .distantPast, through: now, limit: 200)
        return VocalCoachReport(sessions: history, sets: sets, now: now, calendar: calendar)
    }
}