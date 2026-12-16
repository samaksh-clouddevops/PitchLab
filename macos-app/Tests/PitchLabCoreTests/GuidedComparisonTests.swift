import Foundation
import Testing
@testable import PitchLabCore

@Suite("Guided hum, vowel and lyric comparison")
struct GuidedComparisonTests {
    private let song = UUID()
    private let target = NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 69,
                                   fractional_midi: 69, note_name: "A4", frequency_hz: 440,
                                   target_frequency_hz: 440, pitch_deviation_cents: 0, average_confidence: 1)

    private func context(rate: Double? = 0.8, steps: Int = 0, octaves: Bool = false,
                         level: SkillLevel = .intermediate, phrase: String = "1") -> PracticeKeyContext {
        PracticeKeyContext(songID: song, phrases: [phrase], steps: steps, rate: rate,
                           tolerance: level, mode: "Match", matchOctaves: octaves)
    }

    private func take(_ drill: GuidedComparison, wrong: Bool = false, delay: Double = 0,
                      count: Int = 50, key: PracticeKeyContext? = nil, complete: Bool = true) -> ScoreResult {
        let frames = (0..<count).map { (time: Double($0) / 50 + delay, f0: wrong ? 415.3 : 440.0) }
        var result = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: [target])
        result.completedSelection = complete
        result.keyContext = key ?? context(rate: drill.step.rate)
        result.comparison = drill.assess(result)
        return result
    }

    private func series(_ misses: Set<ComparisonStep>, delay: Double = 0) throws -> ScoreResult {
        var drill = try #require(GuidedComparison(context: context(rate: 0.65), notes: [target]))
        #expect(drill.originalRate == 0.65)
        for step in ComparisonStep.allCases.dropLast() {
            #expect(drill.step == step && step.rate == 0.8)
            let score = take(drill, wrong: misses.contains(step))
            #expect(score.comparison?.report == nil)
            let accepted = drill.advance(using: score)
            #expect(accepted)
        }
        #expect(drill.step == .fullSpeed && drill.step.rate == 1)
        let last = take(drill, wrong: misses.contains(.fullSpeed), delay: delay)
        let advanced = drill.advance(using: last)
        #expect(!advanced)
        return last
    }

    @Test("Contrast the same target instead of diagnosing from one score")
    func differences() throws {
        #expect(try series([.ah]).comparison?.report?.focus == .vowel)
        #expect(try series([.oo]).comparison?.report?.evidence.contains("‘oo’") == true)
        #expect(try series([.words, .fullSpeed]).comparison?.report?.focus == .words)
        #expect(try series([.fullSpeed]).comparison?.report?.focus == .speed)
        #expect(try series([], delay: 0.18).comparison?.report?.focus == .timing)
        #expect(try series(Set(ComparisonStep.allCases)).comparison?.report?.focus == .melody)
        #expect(try series([]).comparison?.report?.focus == .unclear)
    }

    @Test("Partial, barely heard, stale and mismatched attempts never advance or change progress")
    func eligibility() throws {
        var drill = try #require(GuidedComparison(context: context(), notes: [target]))
        let other = try #require(GuidedComparison(context: context(), notes: [target]))
        let invalid = [take(drill, count: 15), take(drill, complete: false), take(drill, key: context(rate: 1)),
                       take(drill, key: context(rate: nil)), take(drill, key: context(steps: 1)),
                       take(drill, key: context(level: .beginner)), take(drill, key: context(phrase: "2")),
                       take(drill, key: context(octaves: true))]
        #expect(invalid.allSatisfy { $0.comparison?.commonNotes == 0 })
        var uncomfortable = take(drill)
        uncomfortable.feltComfortable = false
        for rejected in invalid + [take(other), uncomfortable] {
            let accepted = drill.advance(using: rejected)
            #expect(!accepted && drill.step == .hum)
        }
        let good = take(drill)
        let first = drill.advance(using: good)
        let duplicate = drill.advance(using: good)
        #expect(first && !duplicate && drill.step == .oo)
        #expect(RangeProgress(newestFirst: [good], rate: 0.8, level: .intermediate).notes.isEmpty)
        var progress = KeyProgress()
        var normal = good
        normal.comparison = nil
        progress.record(normal, sessionID: "before")
        progress.record(good, sessionID: "during")
        #expect(progress.count(for: context()) == 1)
    }

    @Test("Each occurrence must be heard across steps, even when pitches have the same name")
    func sharedOccurrences() throws {
        let repeated = NoteEvent(start_time: 3, end_time: 4, duration: 1, midi_note: 69,
                                 fractional_midi: 69, note_name: "A4", frequency_hz: 440,
                                 target_frequency_hz: 440, pitch_deviation_cents: 0, average_confidence: 1)
        let notes = [target, repeated]
        var drill = try #require(GuidedComparison(context: context(), notes: notes))
        func sing(_ active: GuidedComparison, onset: Double) -> ScoreResult {
            let frames = (0..<50).map { (time: onset + Double($0) / 50, f0: 440.0) }
            var score = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: notes)
            score.completedSelection = true
            score.keyContext = context(rate: active.step.rate)
            score.comparison = active.assess(score)
            return score
        }
        let hum = sing(drill, onset: 3)
        let started = drill.advance(using: hum)
        try #require(started)
        let disjoint = sing(drill, onset: 0)
        let advanced = drill.advance(using: disjoint)
        #expect(!advanced && disjoint.comparison?.commonNotes == 0)
        for _ in 1...3 {
            let retry = sing(drill, onset: 3)
            let accepted = drill.advance(using: retry)
            try #require(accepted)
        }
        let last = sing(drill, onset: 3)
        #expect(last.comparison?.report?.noteID == repeated.id)
        #expect(last.comparison?.commonNotes == 1)
    }

    @Test("Exercises follow the report, not the last take's independent lesson")
    func exercises() throws {
        let vowel = try #require(CorrectiveExercise(score: series([.ah]), notes: [target]))
        #expect(vowel.prompt.contains("‘ah’") && vowel.notes.count == 3)
        let unclear = try series([])
        #expect(CorrectiveExercise(score: unclear, notes: [target]) == nil)
        let baseline = try series([.fullSpeed])
        var exercise = try #require(CorrectiveExercise(score: baseline, notes: [target]))
        for speed in [80, 90, 100] {
            #expect(exercise.speed == speed)
            let contour = exercise.notes.flatMap { note in
                stride(from: note.start_time, to: note.end_time, by: 0.02).map { ($0, note.frequency_hz) }
            }
            exercise.record(contour)
        }
        #expect(exercise.complete)
        #expect(exercise.review(unclear) == nil)
        var sameGroup = unclear
        sameGroup.comparison = baseline.comparison
        #expect(exercise.review(sameGroup)?.pitchChange == 100)
        exercise.retryLast()
        #expect(!exercise.complete && exercise.speed == 100)
    }

    @Test("Distinct comparison groups guide a fresh lesson, but retries and opposite vowels don't combine")
    func recurringComparisons() throws {
        let words = try series([.words, .fullSpeed]), unclear = try series([])
        let key = context(rate: 1)
        func suggest(_ scores: [ScoreResult], current: ScoreResult? = nil) -> ExerciseRecommendation? {
            let history = scores.map { PracticeSession(songName: "Synthetic", fileHash: "song", phraseName: "1", result: $0) }
            return ExerciseRecommendation(context: key, notes: [target], newestFirst: history, current: current)
        }
        #expect(suggest([words, words, words, unclear]) == nil)
        let oo = try series([.oo]), ah = try series([.ah])
        #expect(suggest([oo, ah, unclear]) == nil)
        let another = try series([.words, .fullSpeed])
        var fresh = words
        fresh.comparison = nil
        let history = [another, words, words, unclear]
        let advice = try #require(suggest(history, current: fresh))
        #expect(advice.guided && advice.occurrences == 2 && advice.assessments == 3)
        #expect(advice.exercise == .words && advice.retests == 0)
        let recent = [another, unclear, words, try series([]), try series([.words, .fullSpeed])]
        let mixed = [fresh, fresh, fresh] + recent + [try series([]), try series([])]
        let bounded = try #require(suggest(mixed, current: fresh))
        #expect(bounded.guided && bounded.occurrences == 3 && bounded.assessments == 5)
        let plan = try #require(CorrectiveExercise(score: fresh, notes: [target], preferred: advice.exercise))
        #expect(plan.kind == .words && plan.prompt.contains("vowel"))
        #expect(suggest(history, current: ah) == nil)
        let specific = try #require(CorrectiveExercise(score: ah, notes: [target], preferred: .words))
        #expect(specific.kind == .ah)
    }

    @Test("A report survives a comfort update and SQLite reopen")
    func persisted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Comparison-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("practice.sqlite3")
        let score = try series([.words])
        let store = try PracticeSessionStore(databaseURL: url)
        let session = try store.save(songName: "Synthetic", fileHash: "comparison", phraseName: "1", result: score)
        _ = try store.setComfort(true, for: session)
        let saved = try #require(PracticeSessionStore(databaseURL: url).recentSessions().first?.result)
        #expect(saved.feltComfortable == true && saved.comparison?.groupID == score.comparison?.groupID)
        #expect(saved.comparison?.report?.focus == .words && saved.comparison?.report?.noteID == target.id)
    }
}