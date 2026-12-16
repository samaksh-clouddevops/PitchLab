import Foundation
import Testing
@testable import PitchLabCore

@Suite("Song mastery")
struct SongMasteryTests {
    private let song = UUID()
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Mastery-\(UUID())")
    private var url: URL { directory.appendingPathComponent("practice.sqlite3") }

    private func phrase(_ index: Int, confidence: Double = 1) -> PracticePhrase {
        let t = Double(index * 2)
        let note = NoteEvent(start_time: t, end_time: t + 1, duration: 1, midi_note: 69, fractional_midi: 69,
                             note_name: "A4", frequency_hz: 440, target_frequency_hz: 440,
                             pitch_deviation_cents: 0, average_confidence: confidence)
        return PracticePhrase(id: "p\(index)", section: "Test", start_time: t, end_time: t + 1,
                              duration: 1, note_count: 1, notes: [note])
    }

    private func take(_ indices: [Int], guide: Bool? = true, comfort: Bool? = true,
                      hz: Double = 440, frames: Int = 50, delay: Double = 0, skip: Int? = nil) -> ScoreResult {
        let phrases = indices.map { phrase($0) }
        var contour: [(time: Double, f0: Double)] = []
        for i in indices where i != skip {
            for frame in 0..<frames { contour.append((Double(i * 2) + delay + Double(frame) / 50, hz)) }
        }
        var result = PitchScorer.evaluateAttempt(userContour: contour, targetNotes: phrases.flatMap(\.notes))
        result.completedSelection = true
        result.isLoopPass = false
        result.usedVocalGuide = guide
        result.feltComfortable = comfort
        result.keyContext = PracticeKeyContext(songID: song, phrases: phrases.map(\.id), steps: 0, rate: 0.8,
                                               tolerance: .intermediate, mode: "Match", matchOctaves: false)
        return result
    }

    @discardableResult
    private func save(_ result: ScoreResult, times: Int = 1, hash: String = "fixture") throws -> PracticeSession {
        let store = try PracticeSessionStore(databaseURL: url)
        for _ in 1..<times { try store.save(songName: "Synthetic", fileHash: hash, phraseName: "Test", result: result) }
        return try store.save(songName: "Synthetic", fileHash: hash, phraseName: "Test", result: result)
    }

    private func load(_ count: Int = 3, targets: [PracticePhrase]? = nil) throws -> SongMastery {
        try SongMastery(store: PracticeSessionStore(databaseURL: url), fileHash: "fixture", songID: song,
                        phrases: targets ?? (0..<count).map { phrase($0) }, steps: 0, rate: 0.8,
                        level: .intermediate, mode: "Match")
    }

    @Test("A best score isn't mastery; changing comfort in SQLite changes the stage after reopening")
    func repeatability() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let empty = try load()
        #expect(empty.percent == 0 && empty.rows[0].pitch.mean == nil && empty.next?.start == 0)
        try save(take([0]))
        #expect(try load().rows[0].status == .practicing)
        let last = try save(take([0], comfort: nil), times: 2)
        let consistent = try load()
        #expect(consistent.rows[0].status == .consistent && consistent.rows[0].pitch.mastered)
        let store = try PracticeSessionStore(databaseURL: url)
        _ = try store.setComfort(true, for: last)
        let report = try load()
        #expect(report.percent == 33 && report.review?.id == 0 && report.next?.start == 1)
        _ = try store.setComfort(false, for: last)
        let rest = try load()
        #expect(rest.stage == .rest && rest.next == nil && rest.rows[0].status == .rest)
    }

    @Test("Pitch, timing and coverage fall independently; compare non-overlapping windows and prioritize the weakest")
    func declines() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        for i in 0..<3 { try save(take([i]), times: 3) }
        try save(take([0], frames: 30), times: 3)
        try save(take([1], delay: 0.15), times: 3)
        try save(take([2], hz: 415), times: 2)
        #expect(try load().rows[2].declining == false)
        try save(take([2], hz: 415))
        let report = try load()
        #expect(report.rows[0].pitch.mastered && report.rows[0].coverage.decline == 40)
        #expect(report.rows[1].timing.decline == 44 && report.rows[1].coverage.mastered)
        #expect(report.rows[2].pitch.decline == 100 && report.rows[2].timing.mastered)
        #expect(report.weakest?.id == 2 && report.next == .init(start: 2) && report.mastered == 0)
    }

    @Test("Only exact performances count, even behind the first 200 saved takes")
    func filtering() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try save(take([1]), times: 3)
        let good = take([0])
        try save(good, hash: "other")
        var bad = good
        bad.isLoopPass = true
        try save(bad, times: 201)
        bad = good; bad.completedSelection = false; try save(bad)
        bad = good; bad.comparison = ComparisonTake(groupID: UUID(), step: .hum, commonNotes: 1, report: nil)
        try save(bad)
        for i in 0..<9 {
            bad = good
            bad.keyContext = PracticeKeyContext(songID: i == 0 ? UUID() : song,
                phrases: i == 1 ? ["p1"] : i == 2 ? ["p0", "p1"] : ["p0"], steps: i == 3 ? -1 : 0,
                rate: i == 4 ? nil : i == 5 ? 1 : 0.8, tolerance: i == 6 ? .beginner : .intermediate,
                mode: i == 7 ? "Sing Along" : "Match", matchOctaves: i == 8)
            try save(bad)
        }
        try save(take([0, 2]), times: 2)
        let report = try load()
        #expect(report.rows[0].attempts == 0 && report.rows[1].status == .mastered && report.connected == 0)
        #expect(try PracticeSessionStore(databaseURL: url).recentSessions(limit: 999).count == 200)
    }

    @Test("Connected sections and full songs are separate; unknown guide status never proves independence")
    func progression() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let all = Array(0..<5)
        try save(take(all, guide: nil), times: 2)
        let initial = try load(5)
        #expect(initial.mastered == 0 && initial.connected == 0 && initial.fullPasses == 2)
        for i in all { try save(take([i]), times: 3) }
        try save(take([0, 1, 2, 3]), times: 2)
        try save(take([3, 4]))
        let link = try load(5)
        #expect(link.stage == .connect && link.next == .init(start: 3, count: 2))
        #expect(link.connected == 3 && link.nextPairPasses == 1)
        try save(take([3, 4]))
        let ready = try load(5)
        #expect(ready.stage == .tryWithoutGuide && ready.guideOffPasses == 0)
        #expect(ready.next == .init(start: 0, count: 5, muteGuide: true))
        var pass = PracticePass()
        pass.observeGuide(true); pass.observeGuide(false)
        try save(take(all, guide: pass.usedVocalGuide))
        try save(take(all, guide: false))
        #expect(try load(5).guideOffPasses == 1)
        try save(take(all, guide: false))
        #expect(try load(5).stage == .independent)
        try save(take(all, guide: false, hz: 415))
        let retry = try load(5)
        #expect(retry.stage == .fullSong && retry.next == .init(start: 0, count: 5))
    }

    @Test("A missed note blocks a full pass despite strong aggregate scores")
    func missedNote() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let missed = take(Array(0..<10), guide: false, skip: 4)
        #expect(missed.pitchAccuracy == 100 && missed.durationAccuracy == 90 && missed.timingAccuracy == 90)
        #expect(missed.noteResults[4].voicedFrameCount == 0)
        try save(missed, times: 2)
        #expect(try load(10).fullPasses == 0)
    }

    @Test("Short songs don't require an impossible connected step; unreliable targets block readiness")
    func boundaries() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try load(0).stage == .unavailable)
        try save(take([0], guide: false), times: 3)
        #expect(try load(1).stage == .independent)
        try save(take([1]), times: 3)
        #expect(try load(2).stage == .fullSong)
        let unreliable = try load(targets: [phrase(0), phrase(1, confidence: 0.3)])
        #expect(unreliable.rows[1].status == .unavailable && unreliable.next == nil)
        #expect(try load(targets: [phrase(0), phrase(0)]).stage == .unavailable)
    }
}