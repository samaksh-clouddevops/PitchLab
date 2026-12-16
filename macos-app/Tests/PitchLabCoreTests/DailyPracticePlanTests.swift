import Foundation
import Testing
@testable import PitchLabCore

@Suite("Daily practice")
struct DailyPracticePlanTests {
    private let song = UUID()
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 19800)!
        return result
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))! }

    private func phrase(_ number: Int, confidence: Double = 1) -> PracticePhrase {
        let t = Double(number) * 2
        let note = NoteEvent(start_time: t, end_time: t + 1, duration: 1, midi_note: 69, fractional_midi: 69,
                             note_name: "A4", frequency_hz: 440, target_frequency_hz: 440,
                             pitch_deviation_cents: 0, average_confidence: confidence)
        return PracticePhrase(id: String(number), section: "Song", start_time: t, end_time: t + 1,
                              duration: 1, note_count: 1, notes: [note])
    }

    private func take(_ day: Int = 0, number: Int = 1, rate: Double = 0.8, hz: Double = 440,
                      comfortable: Bool? = true, count: Int = 50, mode: String = "Match", steps: Int = 0,
                      partial: Bool = false, loop: Bool = false, hash: String = "song", at: Date? = nil) -> PracticeSession {
        let target = phrase(number)
        let frames = (0..<count).map { (time: target.start_time + Double($0) / 50, f0: hz) }
        var score = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: target.notes)
        score.completedSelection = !partial
        score.isLoopPass = loop
        score.feltComfortable = comfortable
        score.keyContext = PracticeKeyContext(songID: song, phrases: [target.id], steps: steps, rate: rate,
                                              tolerance: .intermediate, mode: mode, matchOctaves: false)
        return PracticeSession(songName: "Synthetic", fileHash: hash, phraseName: target.id, result: score,
                               createdAt: at ?? calendar.date(byAdding: .day, value: -day, to: now)!)
    }

    private func plan(_ takes: [PracticeSession], phrases: [PracticePhrase]? = nil, date: Date? = nil) -> DailyPracticePlan {
        DailyPracticePlan(fileHash: "song", songID: song, phrases: phrases ?? [phrase(1)], steps: 0, mode: "Match",
                          level: .intermediate, newestFirst: takes, now: date ?? now, calendar: calendar)
    }

    private func session(_ plan: DailyPracticePlan) throws -> DailyPracticePlan.Session {
        var result: DailyPracticePlan.Session?
        if case .session(let scheduled) = plan { result = scheduled }
        return try #require(result)
    }

    @Test("New targets start at 80%, skip unreliable notes and don't assume a comfortable pitch")
    func start() throws {
        let weak = phrase(1, confidence: 0.35)
        guard case .noTargets = plan([], phrases: [weak]) else { Issue.record("Unexpected target"); return }
        let first = try session(plan([], phrases: [weak, phrase(2)]))
        #expect(first.number == 2 && first.rate == 0.8 && first.warmup == nil)
        #expect(first.stage == .sing && first.successes == 0 && first.daysSince == nil)
    }

    @Test("Local midnight separates a due review from today's progress; today's misses don't move the target")
    func midnight() throws {
        let start = calendar.startOfDay(for: now)
        let before = take(number: 2, hz: 415, at: start.addingTimeInterval(-1))
        let after = take(number: 2, rate: 0.65, hz: 415, at: start)
        let target = try session(plan([after, before], phrases: [phrase(1), phrase(2)]))
        #expect(target.number == 2 && target.daysSince == 1 && target.rate == 0.65)
        #expect(target.takes.map(\.id) == [after.id] && target.successes == 0)
    }

    @Test("Reviews wait three then seven days and never skip a speed or promote mixed speeds")
    func spacing() throws {
        guard case .waiting(days: 2) = plan([take(1), take(1)]) else { Issue.record("Early review"); return }
        let review = try session(plan([take(3), take(3)]))
        #expect(review.rate == 0.9 && review.previousRate == 0.8)
        guard case .waiting(days: 1) = plan([take(6), take(6), take(9), take(9)]) else {
            Issue.record("Expected a week between reviews"); return
        }
        let mixed = try session(plan([take(1), take(1, rate: 1)]))
        #expect(mixed.rate == 0.8)
        let full = try session(plan([take(7, rate: 1), take(7, rate: 1), take(10), take(10)]))
        #expect(full.rate == 1 && full.warmup?.note_name == nil)
    }

    @Test("Most overdue review wins over a new phrase; a scheduled rest leaves room for new material")
    func priority() throws {
        let phrases = [phrase(1), phrase(2), phrase(3)]
        let history = [take(1, number: 2), take(5, number: 3), take(5, number: 3)]
        let overdue = try session(plan(history, phrases: phrases))
        #expect(overdue.number == 3 && overdue.daysSince == 5)
        let fresh = try session(plan([take(1), take(1)], phrases: phrases))
        #expect(fresh.number == 2 && fresh.daysSince == nil)
    }

    @Test("Progress requires matching comfortable takes and sufficient coverage; stop at four tries")
    func progress() throws {
        let once = take()
        let ignored = [take(rate: 1), take(mode: "Sing Along"), take(steps: 1), take(partial: true),
                       take(loop: true), take(hash: "other"), take(-1), once, once]
        let pending = try session(plan([take(comfortable: nil)] + ignored))
        #expect(pending.takes.count == 2 && pending.successes == 1 && pending.stage == .checkComfort)
        let done = try session(plan([take()] + ignored))
        #expect(done.stage == .finished && done.exercise == nil)
        let limited = try session(plan((0..<4).map { _ in take(count: 22) }))
        #expect(limited.successes == 0 && limited.stage == .takeBreak && limited.exercise == nil)
        guard case .rest = plan([take(comfortable: false)] + ignored) else { Issue.record("Missing rest"); return }
        guard case .rest = plan([take(1, comfortable: false)]) else { Issue.record("Repeated discomfort"); return }
    }

    @Test("A confirmed warm-up and a corrective exercise use different evidence")
    func coaching() throws {
        let confident = try session(plan([take(), take(1), take(2)]))
        #expect(confident.warmup?.note_name == "A4" && confident.exercise == nil)
        let misses = [take(rate: 0.65, hz: 415), take(1, rate: 0.65, hz: 415), take(2, rate: 0.65, hz: 415)]
        let work = try session(plan(misses))
        #expect(work.warmup == nil && work.recommendation?.occurrences == 3)
        var drill = try #require(work.exercise)
        #expect(drill.kind == .melody && drill.context.rate == 0.65)
        for _ in 0..<3 {
            let frames = drill.notes.flatMap { note in
                stride(from: note.start_time, to: note.end_time, by: 0.02).map { ($0, note.frequency_hz) }
            }
            drill.record(frames)
        }
        let review = try #require(drill.review(take(rate: 0.65).result))
        #expect(review.baselineID == misses[0].id && review.pitchChange == 100)
    }

    @Test("SQLite reload reconstructs the plan and a changed comfort rating revokes completion")
    func reload() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Daily-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("practice.sqlite3")
        let store = try PracticeSessionStore(databaseURL: url)
        let first = try store.save(songName: "Fixture", fileHash: "song", phraseName: "1", result: take().result)
        try store.save(songName: "Fixture", fileHash: "song", phraseName: "1", result: take().result)
        func reopen() throws -> DailyPracticePlan {
            let history = try PracticeSessionStore(databaseURL: url).recentSessions(limit: 200, fileHash: "song")
            return plan(history, date: Date())
        }
        let done = try session(reopen())
        #expect(done.stage == .finished)
        _ = try store.setComfort(false, for: first)
        guard case .rest = try reopen() else { Issue.record("Rating did not refresh"); return }
    }
}