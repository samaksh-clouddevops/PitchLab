import Foundation

/// Rebuild from local song history, independent of which history page is visible.
/// Only earlier calendar days schedule the phrase; today's takes measure progress.
public enum DailyPracticePlan: Sendable {
    case noTargets, rest, waiting(days: Int), session(Session)

    public struct Session: Sendable {
        public let phrase: PracticePhrase
        public let number: Int
        public let rate: Double
        public let previousRate: Double?
        public let daysSince: Int?
        public let warmup: NoteEvent?
        public let takes: [PracticeSession]
        public let recommendation: ExerciseRecommendation?
        public let exercise: CorrectiveExercise?

        public var successes: Int { takes.filter(DailyPracticePlan.metGoal).count }
        public enum Stage: Sendable { case sing, checkComfort, finished, takeBreak }
        public var stage: Stage {
            if successes >= 2 { return .finished }
            if let latest = takes.first, latest.result.feltComfortable == nil { return .checkComfort }
            return takes.count >= 4 ? .takeBreak : .sing
        }
    }

    private static func metGoal(_ take: PracticeSession) -> Bool {
        let score = take.result
        return score.feltComfortable == true && score.pitchAccuracy >= 85 && score.durationAccuracy >= 80
            && score.noteResults.allSatisfy { $0.voicedFrameCount >= 3 }
    }

    private static let speeds = [0.65, 0.8, 0.9, 1.0]
    private struct Target {
        let index: Int
        let rate: Double
        let previousRate: Double?
        let daysSince: Int?
        let overdue: Int
    }

    public init(fileHash: String, songID: UUID, phrases: [PracticePhrase], steps: Int, mode: String,
                level: SkillLevel, newestFirst: [PracticeSession], now: Date = Date(), calendar: Calendar = .current) {
        guard mode == "Match" || mode == "Sing Along" else { self = .noTargets; return }
        let today = calendar.startOfDay(for: now)
        var seen = Set<String>()
        let song = newestFirst.filter {
            $0.fileHash == fileHash && $0.createdAt <= now && $0.result.keyContext?.songID == songID
                && $0.result.keyContext?.steps == steps && seen.insert($0.id).inserted
        }
        if song.contains(where: { $0.createdAt >= today && $0.result.feltComfortable == false }) {
            self = .rest
            return
        }
        let eligible = song.filter { take in
            let score = take.result
            guard let key = score.keyContext, let rate = key.rate else { return false }
            return key.mode == mode && key.tolerance == level.rawValue && !key.matchOctaves
                && key.phrases.count == 1 && Self.speeds.contains(rate) && score.completedSelection == true
                && score.isLoopPass != true && score.comparison == nil
                && score.noteResults.contains { $0.voicedFrameCount >= 3 }
        }
        let grouped = Dictionary(grouping: eligible) { $0.result.keyContext?.phrases.first }
        var due: Target?, firstNew: Target?, wait: Int?
        var avoided = false
        for (index, phrase) in phrases.enumerated() {
            guard phrase.notes.contains(where: Self.reliable) else { continue }
            let ids = phrase.notes.sorted { $0.start_time < $1.start_time }.map(\.id)
            guard Set(ids).count == ids.count else { continue }
            let prior = (grouped[phrase.id] ?? []).filter { $0.createdAt < today && $0.result.noteResults.map(\.id) == ids }
            if prior.compactMap({ $0.result.feltComfortable }).first == false {
                avoided = true
                continue
            }
            guard let target = Self.review(index: index, prior: prior, today: today, calendar: calendar) else {
                if firstNew == nil { firstNew = Target(index: index, rate: 0.8, previousRate: nil, daysSince: nil, overdue: 0) }
                continue
            }
            if target.overdue < 0 {
                wait = min(wait ?? Int.max, -target.overdue)
            } else if target.overdue > (due?.overdue ?? -1) {
                due = target
            }
        }
        guard let target = due ?? firstNew else {
            if let wait { self = .waiting(days: wait) }
            else { self = avoided ? .rest : .noTargets }
            return
        }
        let phrase = phrases[target.index]
        let context = PracticeKeyContext(songID: songID, phrases: [phrase.id], steps: steps, rate: target.rate,
                                         tolerance: level, mode: mode, matchOctaves: false)
        let ids = phrase.notes.sorted { $0.start_time < $1.start_time }.map(\.id)
        let takes = (grouped[phrase.id] ?? []).filter {
            $0.createdAt >= today && $0.result.keyContext == context && $0.result.noteResults.map(\.id) == ids
        }
        let advice = ExerciseRecommendation(context: context, notes: phrase.notes, newestFirst: song,
                                            current: takes.first?.result)
        var exercise: CorrectiveExercise?
        if let latest = takes.first, latest.result.feltComfortable == true, !Self.metGoal(latest),
           latest.result.exerciseReview == nil, takes.count < 4, takes.filter(Self.metGoal).count < 2 {
            exercise = CorrectiveExercise(score: latest.result, notes: phrase.notes, baselineID: latest.id,
                                          preferred: advice?.exercise)
        }
        let range = RangeProgress(newestFirst: eligible.map(\.result), rate: target.rate, level: level)
        let confirmed = Set(range.notes.filter(\.confirmed).map(\.id))
        let warmup = phrase.notes.filter { Self.reliable($0) && confirmed.contains($0.midi_note) }
            .max { $0.duration < $1.duration }
        self = .session(Session(phrase: phrase, number: target.index + 1, rate: target.rate,
                                previousRate: target.previousRate, daysSince: target.daysSince, warmup: warmup,
                                takes: takes, recommendation: advice, exercise: exercise))
    }

    private static func reliable(_ note: NoteEvent) -> Bool {
        note.duration >= 0.2 && note.average_confidence >= 0.6 && note.end_time > note.start_time
            && (65...1050).contains(note.frequency_hz)
    }

    private static func review(index: Int, prior: [PracticeSession], today: Date, calendar: Calendar) -> Target? {
        guard let last = prior.first, let previous = last.result.keyContext?.rate,
              let speed = speeds.firstIndex(of: previous) else { return nil }
        let byDay = Dictionary(grouping: prior) { calendar.startOfDay(for: $0.createdAt) }
        let days = byDay.keys.sorted(by: >)
        let elapsed = calendar.dateComponents([.day], from: days[0], to: today).day ?? 0
        // Each successful day needs two comfortable performances at one speed.
        let streak = days.prefix(2).prefix { day in
            guard let takes = byDay[day], let rate = takes.first?.result.keyContext?.rate,
                  !takes.contains(where: { $0.result.feltComfortable == false }) else { return false }
            return takes.filter { $0.result.keyContext?.rate == rate && metGoal($0) }.count >= 2
        }.count
        var next = speed
        if streak > 0 { next = min(speed + 1, speeds.count - 1) }
        else if last.result.pitchAccuracy < 65 || last.result.durationAccuracy < 60 { next = max(0, speed - 1) }
        let interval = [1, 3, 7][streak]
        return Target(index: index, rate: speeds[next], previousRate: previous, daysSince: elapsed,
                      overdue: elapsed - interval)
    }
}