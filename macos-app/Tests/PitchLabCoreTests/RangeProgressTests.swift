import Foundation
import Testing
@testable import PitchLabCore

@Suite("Sung range evidence")
struct RangeProgressTests {
    private func take(_ pitches: [Int] = [69], comfort: Bool? = nil, rate: Double? = 1,
                      level: SkillLevel = .intermediate, octaves: Bool = false,
                      cents: (Int, Int) -> Double? = { _, _ in 0 }) -> ScoreResult {
        var frames: [(time: Double, f0: Double)] = []
        var notes: [NoteEvent] = []
        for (i, midi) in pitches.enumerated() {
            let hz = 440 * pow(2.0, Double(midi - 69) / 12)
            notes.append(NoteEvent(start_time: Double(i), end_time: Double(i + 1), duration: 1,
                                   midi_note: midi, fractional_midi: Double(midi), note_name: FrequencyNote.from(hz: hz).noteName,
                                   frequency_hz: hz, target_frequency_hz: hz, pitch_deviation_cents: 0, average_confidence: 1))
            for frame in 0..<50 {
                if let error = cents(i, frame) {
                    frames.append((Double(i) + Double(frame) / 50, hz * pow(2, error / 1200)))
                }
            }
        }
        var result = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: notes, tolerance: level, matchOctaves: octaves)
        result.keyContext = PracticeKeyContext(songID: UUID(), phrases: ["p"], steps: 0, rate: rate,
                                               tolerance: level, mode: "Match", matchOctaves: octaves)
        result.completedSelection = true
        result.feltComfortable = comfort
        return result
    }

    private func report(_ scores: [ScoreResult]) -> RangeProgress {
        RangeProgress(newestFirst: scores, rate: 1, level: .intermediate)
    }

    @Test("Repeated targets count once; consistency does not imply comfort")
    func comfort() throws {
        let repeated = take([69, 69, 69], comfort: true)
        let one = try #require(report([repeated]).notes.first)
        #expect(one.takes == 1 && !one.consistent && !one.confirmed)
        let steady = try #require(report([take(), take(), take()]).notes.first)
        #expect(steady.consistent && !steady.confirmed)
        let confirmed = try #require(report([repeated, take(), take(comfort: true)]).notes.first)
        #expect(confirmed.confirmed && !confirmed.newlyConfirmed && confirmed.name == "A4")
        let negative = report([take(comfort: false), repeated, take(comfort: true)])
        #expect(negative.notes.first?.confirmed == false)
        let roundTrip = try JSONDecoder().decode(ScoreResult.self, from: JSONEncoder().encode(repeated))
        #expect(roundTrip.feltComfortable == true && roundTrip.noteResults.first?.rangeEvidence?.midi == 69)
    }

    @Test("Incomplete, legacy, folded octave and differently scored takes cannot inflate range")
    func exclusions() {
        var partial = take(); partial.completedSelection = false
        var legacy = take(); legacy.completedSelection = nil
        let scores = [partial, legacy, take(rate: 0.8), take(rate: nil), take(level: .beginner),
                      take(octaves: true) { _, _ in -1200 }]
        #expect(report(scores).notes.isEmpty)
    }

    @Test("Gaps split a hold even when most frames are accurate")
    func interrupted() throws {
        let broken = take { _, i in (22..<28).contains(i) ? nil : 0 }
        let evidence = try #require(broken.noteResults.first?.rangeEvidence)
        #expect(broken.pitchAccuracy == 100 && broken.durationAccuracy >= 85)
        #expect(evidence.longestMatch < 0.5)
        let progress = report([broken, take(), broken])
        #expect(progress.priority()?.focus == .hold)
        #expect(progress.priority(in: [67]) == nil)
    }

    @Test("A missed repeat costs one match; only the last five votes affect comfort")
    func rollingWindow() throws {
        let missed = take([69, 69]) { i, _ in i == 0 ? 0 : -80 }
        let good = take(comfort: true)
        let uncomfortable = take(comfort: false)
        let recent = [missed, good, good, good, good]
        let note = try #require(report(recent + [uncomfortable]).notes.first)
        #expect(note.takes == 5 && note.matches == 4 && note.confirmed)
        #expect(report([uncomfortable] + recent).notes.first?.confirmed == false)
    }

    @Test("Distinguishes uneven ascents from recurring one-sided errors", arguments: [-70, 0, 70])
    func patterns(error: Int) throws {
        let attempt = take([67, 69]) { i, j in
            if i == 0 { return 0 }
            return error == 0 ? (j.isMultiple(of: 2) ? -70 : 70) : Double(error)
        }
        let result = report([attempt, attempt, take([67, 69])])
        let problem = try #require(result.priority(in: [69]))
        #expect(problem.focus == (error == 0 ? .rising : error < 0 ? .flat : .sharp))
        #expect(problem.exercise?.contains("A4") == true)
        #expect(result.notes.first?.consistent == true)
    }

    @Test("A trend requires two distinct blocks, not first exposure or new ratings alone")
    func improvement() {
        let good = take(comfort: true)
        let poor = take(comfort: false) { _, _ in -80 }
        let recent = Array(repeating: good, count: 5)
        #expect(report(recent + Array(repeating: poor, count: 5)).notes.first?.newlyConfirmed == true)
        #expect(report(recent + Array(repeating: take(), count: 5)).notes.first?.newlyConfirmed == false)
        #expect(report(recent + [poor, poor]).notes.first?.newlyConfirmed == false)
    }
}