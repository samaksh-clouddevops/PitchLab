import Foundation
import Testing
@testable import PitchLabCore

@Suite("Performance expression")
struct ExpressionTests {
    private func note(_ start: Double, _ end: Double, midi: Int = 69) -> NoteEvent {
        let hz = 440 * pow(2, Double(midi - 69) / 12)
        return NoteEvent(start_time: start, end_time: end, duration: end - start, midi_note: midi,
            fractional_midi: Double(midi), note_name: midi == 69 ? "A4" : "B4", frequency_hz: hz,
            target_frequency_hz: hz, pitch_deviation_cents: 0, average_confidence: 1)
    }

    private func phrase(_ notes: [NoteEvent]) -> PracticePhrase {
        let start = notes[0].start_time, end = notes[notes.count - 1].end_time
        return PracticePhrase(id: notes[0].id, section: "Fixture", start_time: start, end_time: end,
                              duration: end - start, note_count: notes.count, notes: notes)
    }

    private func contour(_ cents: (Double) -> Double) -> [PitchContourPoint] {
        (0..<100).map { i in
            let t = Double(i) / 50
            return PitchContourPoint(t: t, f0: 440 * pow(2, cents(t) / 1200), c: 1)
        }
    }

    @Test("A delayed 5.5 Hz vibrato is distinct from drift and a straight tone")
    func vibrato() throws {
        let voice = contour { t in
            -35 * t + (t < 0.5 ? 0 : 35 * sin(2 * .pi * 5.5 * (t - 0.5)))
        }
        let report = PerformanceExpression(phrases: [phrase([note(0, 2)])], singer: voice, reference: contour { _ in 0 })
        let hold = try #require(report.phrases.first?.notes.first)
        let pattern = try #require(hold.vibrato)
        #expect(abs(pattern.rateHz - 5.5) < 0.15)
        #expect(abs(pattern.depthCents - 35) < 3)
        #expect(abs(pattern.onset - 0.5) < 0.04)
        #expect(pattern.periodVariation < 0.08)
        #expect(hold.referenceVibrato == nil)
        #expect(try #require(hold.driftCents) < -30)
    }

    @Test("A shared reference bend is not a drift; dropouts cannot be joined into a hold")
    func gaps() throws {
        let guide = contour { t in 60 * t }
        let targets = [phrase([note(0, 2)]), phrase([note(2.5, 3.5)])]
        let full = PerformanceExpression(phrases: targets, singer: guide, reference: guide)
        #expect(full.phrases[0].notes.first?.driftCents == 0)
        #expect(full.phrases[0].rest == 2..<2.5)
        let cut = guide.filter { $0.t < 0.6 || $0.t >= 1 }
        let report = PerformanceExpression(phrases: targets, singer: cut, reference: guide)
        let hold = try #require(report.phrases[0].notes.first)
        #expect(hold.gap?.lowerBound == 0.58)
        #expect(hold.driftCents == nil && hold.vibrato == nil)
        let shared = PerformanceExpression(phrases: targets, singer: cut, reference: cut)
        #expect(shared.phrases[0].notes.isEmpty)
    }

    @Test("A recovered entry on the second A4 keeps its direction and occurrence", arguments: [-90.0, 90.0])
    func interval(offset: Double) throws {
        let notes = [note(0, 0.5), note(0.5, 1, midi: 71), note(1, 2)]
        func melody(_ t: Double) -> Double { (0.5..<1).contains(t) ? 200 : 0 }
        let singer = contour { t in melody(t) + ((1..<1.14).contains(t) ? offset : 0) }
        let result = PerformanceExpression(phrases: [phrase(notes)], singer: singer, reference: contour(melody))
        let observed = try #require(result.phrases[0].notes.first)
        #expect(observed.note.start_time == 1)
        let entry = try #require(observed.entry)
        #expect(entry.overshot == (offset < 0))
        #expect(abs(entry.cents - offset) < 0.001)
    }

    @Test("Relative level ignores mic gain, silence outside notes and isolated spikes")
    func dynamics() throws {
        let values = (0..<40).map { i -> Double in i < 20 ? 0.001 : 0.01 }
        var voice = values.map { $0 * 4 }
        voice[3] = 1
        let pitch = contour { _ in 0 }
        let report = PerformanceExpression(phrases: [phrase([note(0, 2)])], singer: pitch, reference: pitch,
                                           voicePower: voice, referencePower: values)
        let levels = try #require(report.phrases[0].dynamics)
        #expect(abs(levels.singer.changeDB - 10) < 0.001)
        #expect(abs(levels.singer.contrastDB - levels.reference.contrastDB) < 0.001)
        let quiet = contour { _ in 0 }.map { PitchContourPoint(t: $0.t, f0: $0.f0, c: 0.4) }
        let weak = PerformanceExpression(phrases: [phrase([note(0, 2)])], singer: quiet, reference: pitch,
                                         voicePower: voice, referencePower: values)
        #expect(weak.phrases[0].dynamics == nil && weak.phrases[0].notes.isEmpty)
    }

    @Test("Volume advice distinguishes an exaggerated build or fade from a missing one")
    func volumeAdvice() throws {
        func power(_ change: Double) -> [Double] {
            (0..<40).map { i in 0.01 * pow(10, change * Double(i) / 390) }
        }
        func compare(_ voice: Double, _ guide: Double) throws -> VocalDynamics {
            try #require(VocalDynamics.compare(voice: power(voice), reference: power(guide), bins: Set(0..<40)))
        }
        #expect(try compare(14, 6).suggestion == .gentlerBuild)
        #expect(try compare(-14, -6).suggestion == .gentlerFade)
        #expect(try compare(-6, 6).suggestion == .build)
        #expect(try compare(6, -6).suggestion == .fade)
        #expect(try compare(6, 7).suggestion == nil)
    }

    @Test("A real accent needs sustained energy, not a single loud sample")
    func emphasis() throws {
        var power = [Double](repeating: 0.01, count: 40)
        power[4] = 0.8
        for i in 25...28 { power[i] = 0.04 }
        let levels = try #require(VocalDynamics.compare(voice: power, reference: power, bins: Set(power.indices)))
        let time = try #require(levels.singer.emphasisTime)
        #expect((1.25...1.45).contains(time))
        #expect(VocalDynamics.compare(voice: power, reference: power, bins: Set(0..<8)) == nil)
    }
}