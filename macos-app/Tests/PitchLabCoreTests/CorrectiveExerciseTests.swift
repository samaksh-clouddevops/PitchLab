import Foundation
import Testing
@testable import PitchLabCore

@Suite("Corrective exercise player")
struct CorrectiveExerciseTests {
    private let song = UUID()
    private func target(_ start: Double, hz: Double = 443) -> NoteEvent {
        NoteEvent(start_time: start, end_time: start + 1, duration: 1, midi_note: 69, fractional_midi: 69.12,
                  note_name: "A4", frequency_hz: hz, target_frequency_hz: 440, pitch_deviation_cents: 12,
                  average_confidence: 1)
    }
    private var notes: [NoteEvent] { [target(1), target(3)] }
    private func take(hz: Double? = 415, start: Double = 3, count: Int = 50,
                      level: SkillLevel = .intermediate, rate: Double = 0.8, steps: Int = -2) -> ScoreResult {
        var frames = (0..<50).map { (time: 1 + Double($0) / 50, f0: 443.0) }
        if let hz { frames += (0..<count).map { (time: start + Double($0) / 50, f0: hz) } }
        var score = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: notes, tolerance: level)
        score.completedSelection = true
        score.keyContext = PracticeKeyContext(songID: song, phrases: ["2"], steps: steps, rate: rate,
                                              tolerance: level, mode: "Match", matchOctaves: false)
        return score
    }

    private func frames(_ exercise: CorrectiveExercise, cents: Double = 0, offset: Double = 0) -> [(time: Double, f0: Double)] {
        exercise.notes.flatMap { note in
            let hz = note.frequency_hz * pow(2, cents / 1200)
            return stride(from: note.start_time, to: note.end_time, by: 0.02).map { (time: $0 + offset, f0: hz) }
        }
    }

    @Test("The waveform follows the measured target and is silent between bars", arguments: [44100.0, 48000.0])
    func waveform(rate: Double) throws {
        let plan = try #require(CorrectiveExercise(score: take(), notes: notes))
        #expect(plan.notes.map(\.midi_note) == [66, 68, 69, 68, 66])
        #expect(plan.notes[2].frequency_hz == 443 && plan.label.contains("2"))
        let audio = plan.reference(sampleRate: rate)
        #expect(audio.count == Int(ceil(plan.duration * rate)))
        var previousEnd = 0
        for note in plan.notes {
            let start = Int(ceil(note.start_time * rate)), end = Int(note.end_time * rate)
            #expect(audio[previousEnd..<start].allSatisfy { $0 == 0 })
            let rising = (start..<end).filter { audio[$0] <= 0 && audio[$0 + 1] > 0 }
            let first = try #require(rising.first), last = try #require(rising.last)
            let hz = rate * Double(rising.count - 1) / Double(last - first)
            #expect(abs(PitchScorer.centsDeviation(userHz: hz, refHz: note.frequency_hz)) < 0.2)
            previousEnd = end
        }
        #expect(audio[previousEnd...].allSatisfy { $0 == 0 })
    }

    #if os(macOS)
    @Test("The native live tracker recovers the rendered notes with calibrated capture timestamps")
    func trackReference() throws {
        var plan = try #require(CorrectiveExercise(score: take(), notes: notes))
        let contour = try trackedFrames(plan)
        let rep = plan.record(contour)
        #expect(rep?.metGoal == true)
    }

    private func trackedFrames(_ plan: CorrectiveExercise) throws -> [(time: Double, f0: Double)] {
        let timing = PracticeCaptureTiming(milliseconds: 120)
        let tracker = RealtimePitchTracker(sampleRate: 48000, bufferSize: 2048)
        let audio = plan.reference(sampleRate: 48000)
        var contour: [(time: Double, f0: Double)] = []
        try audio.withUnsafeBufferPointer { pcm in
            let base = try #require(pcm.baseAddress)
            for offset in stride(from: 0, to: pcm.count, by: 1024) {
                let count = min(1024, pcm.count - offset)
                let reading = tracker.process(samples: base.advanced(by: offset), count: count)
                let start = 10.12 + Double(offset) / 48000
                let sample = PracticeCaptureTiming.windowCenter(bufferStart: start, callback: start + 0.05,
                                                               frames: count, window: tracker.bufferSize, sampleRate: 48000)
                if reading.confidence >= 0.65, reading.f0 > 0,
                   let time = timing.songTime(sample: sample, anchorHost: 10, anchorMedia: 0,
                                              rate: 1, startedAt: 10, end: plan.duration) {
                    contour.append((time, Double(reading.f0)))
                }
            }
        }
        return contour
    }
    #endif

    @Test("Today drill and retest: only the saved song performances advance mastery")
    func dailyRetestMastery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Retest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("practice.sqlite3")
        let store = try PracticeSessionStore(databaseURL: url)
        let phrase = PracticePhrase(id: "2", section: "Test", start_time: 1, end_time: 4,
                                    duration: 3, note_count: 2, notes: notes)
        func save(_ score: ScoreResult) throws -> PracticeSession {
            let take = try store.save(songName: "Synthetic", fileHash: "fixture", phraseName: "Test", result: score)
            return try store.setComfort(true, for: take)
        }
        func daily() throws -> DailyPracticePlan.Session {
            let history = try store.recentSessions()
            let plan = DailyPracticePlan(fileHash: "fixture", songID: song, phrases: [phrase], steps: -2,
                                         mode: "Match", level: .intermediate, newestFirst: history)
            var session: DailyPracticePlan.Session?
            if case .session(let selected) = plan { session = selected }
            return try #require(session)
        }
        func mastery() throws -> SongMastery {
            try SongMastery(store: PracticeSessionStore(databaseURL: url), fileHash: "fixture", songID: song,
                            phrases: [phrase], steps: -2, rate: 0.8, level: .intermediate, mode: "Match")
        }
        let baseline = try save(take())
        var drill = try #require(try daily().exercise)
        for _ in 0..<3 {
            #if os(macOS)
            let contour = try trackedFrames(drill)
            #else
            let contour = frames(drill)
            #endif
            let rep = drill.record(contour)
            #expect(rep?.metGoal == true)
        }
        #expect(try mastery().rows[0].attempts == 1)
        var retest = take(hz: 443)
        let review = try #require(drill.review(retest))
        #expect(review.pitchChange == 100 && review.repetitions.count == 3)
        retest.exerciseReview = review
        _ = try save(retest)
        let after = try daily()
        #expect(after.takes.first?.result.exerciseReview?.baselineID == baseline.id)
        #expect(after.successes == 1 && after.exercise == nil)
        _ = try save(take(hz: 443))
        #expect(try daily().stage == .finished)
        #expect(try mastery().rows[0].status == .consistent)
        _ = try save(take(hz: 443))
        #expect(try mastery().rows[0].status == .mastered)
    }

    @Test("Gaps don't count; inaccurate reps count but miss the goal and can be replaced")
    func repetitions() throws {
        var plan = try #require(CorrectiveExercise(score: take(), notes: notes))
        let clean = frames(plan)
        let partial = Array(clean.dropLast(24))
        let silent = plan.record([]), short = plan.record(partial)
        #expect(silent == nil && short == nil && plan.repetitions.isEmpty)
        let octave = plan.record(frames(plan, cents: 1200))
        #expect(octave?.pitch == 0 && octave?.metGoal == false)
        plan.retryLast()
        #expect(plan.repetitions.isEmpty)
        let within = plan.record(frames(plan, cents: 24))
        #expect(within?.metGoal == true)
        var strict = try #require(CorrectiveExercise(score: take(level: .advanced), notes: notes))
        let outside = strict.record(frames(strict, cents: 24))
        #expect(outside?.metGoal == false)
        #expect(plan.review(take(hz: 443)) == nil)
        for _ in 0..<3 { plan.record(clean) }
        #expect(plan.complete && plan.repetitions.count == 3)
    }

    @Test("Entry drills reject continuous tones and early attacks even with perfect pitch")
    func entries() throws {
        var plan = try #require(CorrectiveExercise(score: take(hz: 443, start: 3.16, count: 41), notes: notes))
        #expect(plan.timing)
        let early = plan.record(frames(plan, offset: -0.12))
        let continuous = plan.record(stride(from: 0.0, to: plan.duration, by: 0.02).map { ($0, 443.0) })
        let onTime = plan.record(frames(plan))
        #expect(early?.metGoal == false && continuous?.metGoal == false && onTime?.metGoal == true)
    }

    private func saved(_ score: ScoreResult) -> PracticeSession {
        PracticeSession(songName: "Synthetic", fileHash: "song", phraseName: "2", result: score)
    }

    private func recommendation(_ history: [PracticeSession], current: ScoreResult? = nil) throws -> ExerciseRecommendation? {
        let key = try #require(take().keyContext)
        return ExerciseRecommendation(context: key, notes: notes, newestFirst: history, current: current)
    }

    private func retest(_ baseline: PracticeSession, _ after: ScoreResult, kind: ExerciseKind) throws -> ScoreResult {
        var drill = try #require(CorrectiveExercise(score: baseline.result, notes: notes,
                                                   baselineID: baseline.id, preferred: kind))
        for _ in 0..<3 { drill.record(frames(drill)) }
        var song = after
        let review: ExerciseReview = try #require(drill.review(song))
        song.exerciseReview = review
        return song
    }

    @Test("Only repeated priorities for the same note and scoring setup are shown; recent matches clear them")
    func recurrence() throws {
        let miss = take(), good = take(hz: 443)
        var partial = miss, strained = miss, loop = miss
        partial.completedSelection = false
        strained.feltComfortable = false
        loop.isLoopPass = true
        let wrongSetup = [partial, strained, loop, take(rate: 1), take(steps: 2), take(level: .advanced)].map(saved)
        let first = saved(miss), second = saved(miss), third = saved(miss)
        #expect(try recommendation(wrongSetup + [first, first, second]) == nil)
        let advice = try #require(try recommendation(wrongSetup + [first, second, saved(good)]))
        #expect(advice.occurrences == 2 && advice.assessments == 3 && !advice.guided)
        #expect(advice.noteID == notes[1].id && advice.exercise == .melody)
        let recent = [first, saved(good), second, saved(good), third]
        let bounded = try #require(try recommendation(recent + [saved(good), saved(good)]))
        #expect(bounded.occurrences == 3 && bounded.assessments == 5)
        #expect(try recommendation([saved(good), saved(good), first, second, third]) == nil)
        #expect(try recommendation([first, second, third], current: good) == nil)
        #expect(try recommendation([first, second, third], current: take(hz: nil)) == nil)
        let early = (0..<50).map { (time: 1 + Double($0) / 50, f0: 415.0) }
        let late = (0..<50).map { (time: 3 + Double($0) / 50, f0: 443.0) }
        var other = PitchScorer.evaluateAttempt(userContour: early + late, targetNotes: notes)
        other.completedSelection = true
        other.keyContext = miss.keyContext
        #expect(try recommendation([first, second, third], current: other) == nil)
    }

    @Test("A drill with repeated pitch gains can replace a generic prompt, never on duplicated or unlinked retests")
    func outcomes() throws {
        let a = saved(take()), b = saved(take()), c = saved(take())
        let baseline = [a, b, c]
        let win = try retest(a, take(hz: 443), kind: .words)
        var legacy = try retest(b, take(hz: 443), kind: .words)
        legacy.exerciseReview?.kind = nil
        legacy.exerciseReview?.baselineID = nil
        let old = try JSONDecoder().decode(ScoreResult.self, from: JSONEncoder().encode(legacy))
        let inconclusive = [saved(win), saved(win), saved(old), saved(try retest(c, take(hz: nil), kind: .words))]
        #expect(try recommendation(inconclusive + baseline)?.exercise == .melody)
        let next = try retest(b, take(hz: 443), kind: .words)
        let history = [saved(next)] + inconclusive + baseline
        let choice = try #require(try recommendation(history, current: take()))
        #expect(choice.assessments == 3 && choice.exercise == .words)
        #expect(choice.improvements == 2 && choice.retests == 2)
        let onlyOneBaseline = try recommendation(history.filter { $0.id != b.id } + [saved(take())])
        #expect(onlyOneBaseline?.exercise == .melody)
        let flat = saved(take()), flat2 = saved(take())
        let misses = try [flat, flat2].map { saved(try retest($0, take(), kind: .words)) }
        #expect(try recommendation(misses + [flat, flat2] + history)?.exercise == .melody)
    }

    @Test("Tied drills keep the original prompt and only the five latest independent pairs count")
    func tiedDrills() throws {
        let baselines = (0..<6).map { _ in saved(take()) }
        let kinds: [ExerciseKind] = [.oo, .words, .oo, .words, .words, .oo]
        let wins = try zip(baselines, kinds).map { baseline, kind in
            saved(try retest(baseline, take(hz: 443), kind: kind))
        }
        let tie = try recommendation(Array(wins.prefix(4)) + baselines)
        #expect(tie?.exercise == .melody)
        let bounded = try #require(try recommendation(wins + baselines))
        #expect(bounded.exercise == .words && bounded.improvements == 3 && bounded.retests == 3)
    }

    @Test("Coverage and entry drills use the appropriate change, not in-tune percentage")
    func objective() throws {
        for kind in [ExerciseKind.hold, .entry] {
            let raw = kind == .entry ? take(hz: 443, start: 3.16, count: 41) : take(hz: 443, count: 23)
            let initial = [saved(raw), saved(raw), saved(raw)]
            let after = try initial.prefix(2).map { saved(try retest($0, take(hz: 443), kind: .words)) }
            let advice = try #require(try recommendation(after + initial))
            #expect(advice.exercise == kind && advice.improvements == 2 && advice.retests == 2)
        }
    }

    @Test("SQLite restores actual exercise choices, scopes the query by song and respects later comfort updates")
    func recommendationStorage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ExerciseHistory-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("practice.sqlite3")
        let store = try PracticeSessionStore(databaseURL: url)
        func save(_ score: ScoreResult, hash: String = "song") throws -> PracticeSession {
            try store.save(songName: "Synthetic", fileHash: hash, phraseName: "2", result: score)
        }
        let first = try save(take()), second = try save(take())
        _ = try save(take())
        _ = try save(take())
        for source in [first, second] { _ = try save(retest(source, take(hz: 443), kind: .words)) }
        _ = try save(take(hz: 443), hash: "other")
        let reopened = try PracticeSessionStore(databaseURL: url)
        let history = try reopened.recentSessions(limit: 6, fileHash: "song")
        #expect(history.count == 6 && history.allSatisfy { $0.fileHash == "song" })
        #expect(try recommendation(history)?.exercise == .words)
        _ = try reopened.setComfort(false, for: first)
        let updated = try reopened.recentSessions(fileHash: "song")
        #expect(try recommendation(updated)?.exercise == .melody)
    }

    @Test("Only a compatible full take can retest the same A4 occurrence; review survives SQLite")
    func retest() throws {
        var plan = try #require(CorrectiveExercise(score: take(), notes: notes))
        for _ in 0..<3 { plan.record(frames(plan)) }
        var result = take(hz: 443)
        var partial = result, strained = result
        partial.completedSelection = false
        strained.feltComfortable = false
        for changed in [take(rate: 1), take(steps: 1), take(level: .advanced), partial, strained] {
            #expect(plan.review(changed) == nil)
        }
        #expect(CorrectiveExercise(score: partial, notes: notes) == nil)
        #expect(CorrectiveExercise(score: strained, notes: notes) == nil)
        #expect(CorrectiveExercise(score: take(), notes: [target(1), target(4)]) == nil)
        let missed = try #require(plan.review(take(hz: nil)))
        #expect(missed.pitchChange == nil && missed.after.coverage == 0)
        result.exerciseReview = plan.review(result)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Retest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("practice.sqlite3")
        let store = try PracticeSessionStore(databaseURL: url)
        let session = try store.save(songName: "Synthetic", fileHash: "retest", phraseName: "2", result: result)
        _ = try store.setComfort(true, for: session)
        let saved = try PracticeSessionStore(databaseURL: url).recentSessions()
        let review = try #require(saved.first?.result.exerciseReview)
        #expect(saved.count == 1 && review.repetitions.count == 3)
        #expect(review.before.id == notes[1].id && review.after.id == notes[1].id)
        #expect(review.pitchChange == 100)
    }
}