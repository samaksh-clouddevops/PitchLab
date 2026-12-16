import Foundation
import Testing
@testable import PitchLabCore

@Suite("Vocal Coach")
struct VocalCoachTests {
    private let songID = UUID()
    private let now = Date(timeIntervalSince1970: 1_750_000_000)
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func take(_ days: Int, hits: Int = 50, song: UUID? = nil, file: String = "a", seconds: Double = 0,
                      speed: Double? = 0.8, key: Int = 0, guide: Bool? = false, loop: Bool? = false,
                      comfort: Bool? = nil, complete: Bool = true, start: Double = 0,
                      mode: String = "Match", level: SkillLevel = .intermediate) -> PracticeSession {
        let note = NoteEvent(start_time: start, end_time: start + 1, duration: 1, midi_note: 57, fractional_midi: 57,
                             note_name: "A3", frequency_hz: 220, target_frequency_hz: 220,
                             pitch_deviation_cents: 0, average_confidence: 1)
        let contour = (0..<50).map { (start + Double($0) * 0.02, $0 < hits ? 220.0 : 235.0) }
        var result = PitchScorer.evaluateAttempt(userContour: contour, targetNotes: [note], tolerance: level, fixedWindows: true)
        result.keyContext = PracticeKeyContext(songID: song ?? songID, phrases: ["p"], steps: key, rate: speed,
                                               tolerance: level, mode: mode, matchOctaves: false)
        result.isLoopPass = loop
        result.usedVocalGuide = guide
        result.feltComfortable = comfort
        result.completedSelection = complete
        return PracticeSession(songName: file, fileHash: file, phraseName: "P1", result: result,
                               createdAt: now.addingTimeInterval(seconds - Double(days) * 86400))
    }

    private func report(_ sessions: [PracticeSession]) -> VocalCoachReport {
        VocalCoachReport(sessions: sessions, now: now, calendar: calendar)
    }

    @Test("Weekly results use one last take per day and equal weight per matched target")
    func weeks() throws {
        let other = UUID()
        let sessions = [take(7, hits: 20), take(6, hits: 0, seconds: -100), take(6, hits: 30), take(1),
                        take(13, hits: 40, song: other, file: "b"), take(0, hits: 10, song: other, file: "b"),
                        take(14, hits: 0), take(-1, hits: 0), take(0, hits: 0, loop: true)]
        let coach = report(sessions + sessions)
        let week = try #require(coach.weekly)
        #expect(week.targets == 2)
        #expect(week.prior.pitch == 60)
        #expect(week.recent.pitch == 50)
        #expect(coach.practiceDays == 3)
        let record = try #require(coach.records.first { $0.latest.fileHash == "a" })
        #expect(record.best.id == sessions[3].id)
        // Day 14 is outside both weeks but belongs to the last five daily finishes.
        #expect(record.days == 4)
        #expect(record.spread == sessions[3].result.overallScore - sessions[6].result.overallScore)
    }

    @Test("Unmatched, unfinished, unknown and mixed-speed takes cannot supply a trend")
    func exclusions() {
        let old = take(8)
        for other in [take(0, song: UUID()), take(0, file: "b"), take(0, key: 1), take(0, speed: 1),
                      take(0, guide: true), take(0, guide: nil), take(0, loop: nil), take(0, speed: nil),
                      take(0, complete: false), take(0, start: 2), take(0, mode: "Sing Along"), take(0, level: .advanced)] {
            #expect(report([old, other]).weekly == nil)
        }
        #expect(report([take(0, mode: "Performance")]).plans.isEmpty)
    }

    @Test("Repeated trouble needs separate days; reimporting audio does not increase song count")
    func recurrence() throws {
        let other = UUID(), copy = UUID()
        let today = take(0, hits: 20)
        let initial = report([today, take(0, hits: 10, seconds: -10)])
        #expect(initial.plans.first?.recurring == nil)
        let coach = report([today, take(2, hits: 15), take(3, hits: 10, song: other, file: "b"),
                            take(5, hits: 10, song: other, file: "b"), take(4, hits: 10, song: copy),
                            take(6, hits: 10, song: copy), take(1, song: UUID(), file: "c")])
        let first = try #require(coach.plans.first)
        #expect(first.take.id == today.id && first.recurring == .melody)
        #expect(first.songCount == 2 && first.rate == 0.65)
        #expect(coach.plans.count == 3)
        #expect(report([today, take(28, hits: 0)]).plans.first?.recurring == nil)
    }

    @Test("Require comfortable success twice across days, never advance after discomfort")
    func progress() {
        let good = take(0, comfort: true)
        #expect(report([good, take(1, comfort: true)]).plans.first?.rate == 0.9)
        #expect(report([good, take(0, seconds: -10, comfort: true)]).plans.first?.rate == 0.8)
        #expect(report([good, take(1)]).plans.first?.rate == 0.8)
        let rest = report([good, take(0, seconds: -10, comfort: false), take(1, comfort: true)])
        #expect(rest.rest && rest.plans.isEmpty)
        #expect(report([take(0), take(2, comfort: false)]).plans.isEmpty)
    }
}