import Foundation
import Testing
@testable import PitchLabCore

@Suite("Technique Studio")
struct TechniqueStudioTests {
    private let songID = UUID()
    private var phrase: PracticePhrase {
        let notes = [220.3, 330.0, 220.3].enumerated().map { i, hz in
            let name = FrequencyNote.from(hz: hz)
            return NoteEvent(start_time: Double(i), end_time: Double(i + 1), duration: 1,
                midi_note: name.midiNote, fractional_midi: 69 + 12 * log2(hz / 440), note_name: name.noteName,
                frequency_hz: hz, target_frequency_hz: hz, pitch_deviation_cents: 0, average_confidence: 1)
        }
        return PracticePhrase(id: "test", section: "fixture", start_time: 0, end_time: 3, duration: 3,
                              note_count: 3, notes: notes)
    }

    private func choices(key: Int = 0, calibrated: Bool = false, priorError: Int? = nil,
                         baseline: String? = nil) -> [TechniqueDrill] {
        let context = PracticeKeyContext(songID: songID, phrases: [phrase.id], steps: key, rate: 1,
                                         tolerance: .intermediate, mode: "Performance", matchOctaves: false)
        var profile = UserVocalProfile.defaultProfile()
        profile.isCalibrated = calibrated
        let notes = phrase.notes
        func review(error: Int) -> PerformanceExpression.Phrase {
            let guide = (0..<150).map { i in
                PitchContourPoint(t: Double(i) / 50, f0: notes[i / 50].frequency_hz, c: 1)
            }
            let singer = guide.map { frame in
                let offset = frame.t >= Double(error) && frame.t < Double(error) + 0.15 ? -90.0 : 0
                return PitchContourPoint(t: frame.t, f0: frame.f0 * pow(2, offset / 1200), c: 1)
            }
            return PerformanceExpression(phrases: [phrase], singer: singer, reference: guide).phrases[0]
        }
        return TechniqueDrill.options(phrase: phrase, review: review(error: 2), previous: priorError.map(review),
                                      context: context, profile: profile, baselineID: baseline)
    }

    private func frames(_ drill: TechniqueDrill, gain: Double = 1, confidence: Double = 1,
                        cents: (Double) -> Double = { _ in 0 }) -> [TechniqueFrame] {
        (0..<150).map { i in
            let t = Double(i) / 50
            let hz = drill.notes[min(i / 75, drill.notes.count - 1)].frequency_hz
            let power = (1..<2).contains(t) ? 0.04 : 0.01
            return TechniqueFrame(time: 1.2 + t, hz: hz * pow(2, cents(t) / 1200), power: gain * power, confidence: confidence)
        }
    }

    @Test("Repeated findings need the same occurrence; calibrated ranges constrain both notes")
    func recommendation() throws {
        let options = choices(priorError: 2)
        let first = try #require(options.first)
        #expect(first.kind == .landing && first.recurring)
        #expect(first.notes.map(\.frequency_hz) == [330, 220.3])
        #expect(choices(priorError: 1).allSatisfy { !$0.recurring })
        let limited = choices(calibrated: true, priorError: 2)
        #expect(limited.map(\.kind) == [.steady, .swell])
        #expect(limited.allSatisfy { $0.notes.first?.frequency_hz == 220.3 })
    }

    @Test("The swell demo has a silent count-in and a louder middle", arguments: [44100, 48000])
    func preview(rate: Int) throws {
        let drill = try #require(choices().first { $0.kind == .swell })
        let pcm = drill.reference(sampleRate: Double(rate))
        #expect(pcm.prefix(rate * 12 / 10).allSatisfy { $0 == 0 })
        #expect(pcm.suffix(rate / 5).allSatisfy { $0 == 0 })
        func energy(_ tenth: Int) -> Float {
            pcm[(rate * tenth / 10)..<(rate * (tenth + 2) / 10)].reduce(Float(0)) { $0 + $1 * $1 }
        }
        #expect(energy(26) > 2 * max(energy(14), energy(38)))
        #if canImport(Accelerate)
        let tracker = RealtimePitchTracker(sampleRate: Float(rate), bufferSize: 2048)
        var tracked: [TechniqueFrame] = []
        try pcm.withUnsafeBufferPointer { samples in
            let base = try #require(samples.baseAddress)
            for offset in stride(from: 0, to: samples.count, by: 1024) {
                let count = min(1024, samples.count - offset)
                let reading = tracker.process(samples: base.advanced(by: offset), count: count)
                let time = Double(offset + count - tracker.bufferSize / 2) / Double(rate)
                tracked.append(TechniqueFrame(time: time, hz: Double(reading.f0), power: Double(tracker.windowPower),
                                              confidence: Double(reading.confidence)))
            }
        }
        let measured = try #require(TechniqueMeasurement(drill: drill, frames: tracked))
        #expect(measured.pitch > 95)
        #expect(try #require(measured.riseDB) > 3)
        #expect(try #require(measured.fallDB) < -3)
        #endif
    }

    @Test("Relative level survives fixed gain and excludes missing or uncertain evidence")
    func volume() throws {
        var drill = try #require(choices().first { $0.kind == .swell })
        let missing = frames(drill).filter { !(2.4...3.0).contains($0.time) }
        for samples in [missing, frames(drill, confidence: 0.4), frames(drill, gain: .nan)] {
            let accepted = drill.record(samples)
            #expect(!accepted)
        }
        for gain in [0.1, 2] {
            let samples = frames(drill, gain: gain)
            let accepted = drill.record(samples)
            #expect(accepted)
            let result = try #require(drill.repetitions.last)
            #expect(abs(try #require(result.riseDB) - 6.02) < 0.01)
            #expect(abs(try #require(result.fallDB) + 6.02) < 0.01)
        }
    }

    @Test("Signed landing error and true gaps are not time-aligned away")
    func pair() throws {
        var landing = try #require(choices().first { $0.kind == .landing })
        let sung = frames(landing) { (1.5..<1.7).contains($0) ? -80 : 0 }
        let accepted = landing.record(sung)
        #expect(accepted)
        let entry = try #require(landing.repetitions.last?.landingCents)
        #expect(abs(entry + 80) < 0.01)
        #expect(landing.nextCue?.contains("higher") == true)
        let pair = try #require(choices().first { $0.kind == .legato })
        let gap = frames(pair).filter { !(2.55...2.85).contains($0.time) }
        let measured = try #require(TechniqueMeasurement(drill: pair, frames: gap)?.gapMS)
        #expect(measured >= 300)
        #expect(TechniqueMeasurement(drill: pair, frames: gap.filter { $0.time < 2.7 }) == nil)
    }

    @Test("Continuous drift, optional vibrato and interrupted holds")
    func hold() throws {
        let drill = try #require(choices().first { $0.kind == .steady })
        let falling = frames(drill) { -25 * $0 }
        let hold = try #require(TechniqueMeasurement(drill: drill, frames: falling))
        #expect(abs(try #require(hold.driftCents) + 50) < 1)
        #expect(hold.vibratoHz == nil)
        let wave = frames(drill) { 35 * sin(2 * .pi * 5 * $0) }
        let rate = try #require(TechniqueMeasurement(drill: drill, frames: wave)?.vibratoHz)
        #expect(abs(rate - 5) < 0.1)
        let cut = wave.filter { !(2.2...2.6).contains($0.time) }
        let broken = try #require(TechniqueMeasurement(drill: drill, frames: cut))
        #expect(broken.driftCents == nil && broken.vibratoHz == nil)
    }

    @Test("Only complete sets persist, separate from song history and other keys")
    func history() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = folder.appendingPathComponent("test.sqlite3")
        let store = try PracticeSessionStore(databaseURL: db)
        var drill = try #require(choices().first)
        let samples = frames(drill)
        for _ in 0..<3 {
            let accepted = drill.record(samples)
            #expect(accepted)
        }
        let extra = drill.record(samples)
        #expect(!extra)
        drill.retryLast()
        #expect(throws: PracticeSessionStoreError.self) { try store.saveTechniqueSet(drill) }
        let replacement = drill.record(samples)
        #expect(replacement)
        try store.saveTechniqueSet(drill)
        let reopened = try PracticeSessionStore(databaseURL: db)
        let next = try #require(choices().first)
        let shifted = try #require(choices(key: 1).first)
        #expect(try reopened.previousTechniqueSet(for: next)?.results.count == 3)
        #expect(try reopened.previousTechniqueSet(for: shifted) == nil)
        #expect(try reopened.recentSessions().isEmpty)
    }

    @Test("Studio trends use the median of a complete set and skip intervening keys")
    func studioTrends() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try PracticeSessionStore(databaseURL: folder.appendingPathComponent("coach.sqlite3"))
        for (key, errors) in [(0, [-80, 30, 0]), (1, [90, 90, 90]), (0, [-5, 10, 80])] {
            var drill = try #require(choices(key: key).first { $0.kind == .landing })
            for error in errors {
                let samples = frames(drill) { (1.5..<1.7).contains($0) ? Double(error) : 0 }
                _ = drill.record(samples)
            }
            try store.saveTechniqueSet(drill)
        }
        let report = try store.vocalCoach()
        #expect(report.weekly == nil && report.practiceDays == 0 && report.plans.isEmpty)
        let drill = try #require(report.drills.first)
        #expect(abs(try #require(drill.current) - 10) < 0.01)
        #expect(abs(try #require(drill.previous) - 30) < 0.01)
    }

    @Test("Only linked sets between comparable takes retest the exact note occurrence")
    func songRetest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = folder.appendingPathComponent("coach.sqlite3")
        let store = try PracticeSessionStore(databaseURL: db)
        let notes = phrase.notes
        let reference = (0..<150).map { i in
            PitchContourPoint(t: Double(i) / 50, f0: notes[i / 50].frequency_hz, c: 1)
        }
        let original = reference.filter { !(0.88...1.12).contains($0.t) }.map { frame in
            let error = (2.0..<2.15).contains(frame.t) ? -90.0 : 0
            return PitchContourPoint(t: frame.t, f0: frame.f0 * pow(2, error / 1200), c: 1)
        }
        let now = Date()
        func take(_ contour: [PitchContourPoint], offset: Double, guide: Bool = false) -> PracticeSession {
            var score = PitchScorer.evaluateAttempt(userContour: contour.map { ($0.t, $0.f0) }, targetNotes: notes,
                                                    referenceContour: reference, fixedWindows: true)
            score.keyContext = PracticeKeyContext(songID: songID, phrases: [phrase.id], steps: 0, rate: 1,
                                                  tolerance: .intermediate, mode: "Performance", matchOctaves: false)
            score.usedVocalGuide = guide
            score.completedSelection = true
            return PracticeSession(songName: "Test", fileHash: "fixture", phraseName: "Full", result: score,
                                   createdAt: now.addingTimeInterval(offset))
        }
        let first = take(original, offset: -60), last = take(reference, offset: 60)
        for var drill in choices(baseline: first.id) + choices(baseline: UUID().uuidString) {
            let samples = frames(drill)
            for _ in 0..<3 { _ = drill.record(samples) }
            try store.saveTechniqueSet(drill)
        }
        let reopened = try PracticeSessionStore(databaseURL: db)
        func links(_ after: PracticeSession) throws -> [SavedTechniqueSet] {
            try TechniqueRetest.linkedSets(store: reopened, before: first, after: after)
        }
        #expect(try links(take(reference, offset: -10)).isEmpty)
        #expect(try links(take(reference, offset: 60, guide: true)).isEmpty)
        let sets = try links(last)
        #expect(sets.count == 4)
        let power = (0..<60).map { (20..<40).contains($0) ? 0.04 : 0.01 }
        func compare(_ after: [PitchContourPoint]) -> [TechniqueRetest] {
            TechniqueRetest.compare(sets: sets + sets, phrases: [phrase], reference: reference, referencePower: power,
                before: .init(first, contour: original, power: Array(repeating: 0.1, count: 60)),
                after: .init(take(after, offset: 60), contour: after, power: power.map { $0 * 10 }))
        }
        let report = compare(reference)
        #expect(report.count == 4)
        let landing = try #require(report.first { $0.kind == .landing })
        #expect(landing.start == 1)
        let entry = try #require(landing.technique)
        #expect(abs(entry.before - 90) < 0.01 && entry.after < 0.01)
        let coverage = try #require(landing.coverage)
        #expect(coverage.before < coverage.after)
        let contrast = try #require(report.first { $0.kind == .swell }?.technique)
        #expect(abs(contrast.before - 6.02) < 0.01 && contrast.after < 0.01)
        let gap = try #require(report.first { $0.kind == .legato }?.technique)
        #expect(gap.before >= 240 && gap.after == 0)
        #expect(report.first { $0.kind == .steady }?.technique == nil) // too short for drift
        let missing = compare(reference.filter { $0.t < 2 })
        #expect(missing.first { $0.kind == .landing }?.coverage == nil)
        #expect(missing.first { $0.kind == .landing }?.technique == nil)
    }
}