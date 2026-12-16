import Foundation
import Testing
@testable import PitchLabCore

@Suite("Piano roll rendering")
struct PianoRollTests {
    private func note(_ start: Double, _ end: Double, midi: Int = 69) -> NoteEvent {
        let hz = 440 * pow(2, Double(midi - 69) / 12)
        return NoteEvent(start_time: start, end_time: end, duration: end - start, midi_note: midi,
                         fractional_midi: Double(midi), note_name: "target", frequency_hz: hz,
                         target_frequency_hz: hz, pitch_deviation_cents: 0, average_confidence: 1)
    }

    @Test("Late windows include sustaining notes, release on the exact boundary, and seek backward")
    func viewport() {
        let notes = (0..<1000).map { note(Double($0), Double($0) + 0.8) }
        let roll = PianoRollLayout(notes: [note(897.9, 901.2, midi: 64)] + notes)
        #expect(roll.visibleNotes(900.25...902.2).map(\.start_time) == [897.9, 900, 901, 902])
        #expect(roll.activeNote(at: 900.5)?.midi_note == 64)
        #expect(roll.activeNote(at: 901.2)?.midi_note == 69)
        #expect(roll.activeNote(at: 902.8) == nil)
        #expect(roll.activeNote(at: 2.1)?.start_time == 2)
        #expect(roll.visibleNotes(1002...1003).isEmpty)
    }

    @Test("Prepared contour keeps clipping neighbors and breaks on low confidence or missing audio")
    func reference() {
        let pitches = (0...1000).map { i in
            PitchContourPoint(t: Double(i) / 100, f0: i == 903 ? 0 : 440, c: i == 900 ? 0.2 : 1)
        }
        let roll = PianoRollLayout(notes: [note(9, 10)], pitchContour: pitches, selection: 9...9.2)
        #expect(roll.reference.count < 35)
        let visible = roll.reference.visible(9...9.03)
        #expect(visible.map(\.time) == [8.99, 9.01, 9.02, 9.04])
        #expect(visible.dropFirst().map(\.joins) == [false, true, false])
        #expect(visible.allSatisfy { $0.midi == 69 })
    }

    @Test("Scale remains stable across voice extremes, transpositions, zoom and reset")
    func scale() {
        let roll = PianoRollLayout(notes: [note(0, 1)])
        #expect(roll.bounds == 60...78)
        #expect(roll.displayRange(extraRows: -2, shift: 3) == 65...79)
        #expect(roll.displayRange(extraRows: 0, shift: 0) == roll.bounds)
        #expect(roll.displayRange(extraRows: 100, shift: -100) == 0...127)
        let octave = PianoRollLayout(notes: [note(0, 1, midi: 73)], matchOctaves: true)
        #expect(octave.bounds.contains(61) && octave.bounds.contains(85))
        #expect(PianoRollLayout(notes: []).bounds.contains(69))
    }

    @Test("Live colors use the measured reference, tolerance and octave setting without moving the trace")
    func bands() {
        let target = [note(2, 3)]
        let reference = [PitchContourPoint(t: 2.2, f0: 450, c: 1)]
        var trace = PianoRollTrace()
        func add(_ time: Double, _ hz: Double, _ level: SkillLevel = .intermediate, octaves: Bool = false) {
            let cue = PitchScorer.guidance(at: time, userHz: hz, notes: target, reference: reference,
                                           tolerance: level, matchOctaves: octaves)
            trace.append(time: time, hz: hz, cue: cue, level: level)
        }
        add(2.2, 450)
        add(2.3, 450)
        add(2.4, 450, .advanced)
        add(2.5, 450, .beginner)
        add(2.6, 880, octaves: true)
        add(3, 440)
        #expect(trace.points.map(\.band) == [.inTune, .near, .off, .inTune, .inTune, .neutral])
        #expect(trace.points[4].midi == 81)
        #expect(trace.points[0].time == 2.2)
    }

    @Test("Measured vibrato peaks are not overshot; jumps, silence and invalid frames never join")
    func curves() {
        var trace = PianoRollTrace()
        for (t, hz) in [(0.0, 440.0), (0.02, 444), (0.04, 452), (0.06, 440), (0.08, 880),
                        (0.2, 880), (0.21, 0), (0.22, 880), (0.19, 880), (0.24, 880)] {
            trace.append(time: t, hz: hz, cue: nil, level: .advanced)
        }
        let points = trace.points[...]
        #expect(points.map(\.joins) == [false, true, true, true, false, false, false, false])
        #expect(points.slope(at: 1) > 0)
        #expect(points.slope(at: 1) <= (points[1].midi - points[0].midi) / 0.02)
        #expect(points.slope(at: 2) == 0)
        #expect(points.slope(at: 3) == 0)
        #expect(trace.current(at: 0.3)?.midi == 81)
        #expect(trace.current(at: 0.37) == nil)
    }

    @Test("Long live takes stay bounded and saved review still seeks to the first phrase")
    func longTake() {
        let raw = (0..<90000).map { PitchContourPoint(t: Double($0) / 50, f0: 450, c: 0.99) }
        var trace = PianoRollTrace()
        for p in raw { trace.append(time: p.t, hz: p.f0, cue: nil, level: .advanced, rolling: true) }
        #expect(trace.points.count <= 801)
        #expect(trace.points.visible(1790...1800).first?.time == 1789.98)
        let layout = PianoRollLayout(notes: [note(0, 2)])
        let saved = PianoRollTrace(recorded: raw, layout: layout, reference: [], level: .advanced)
        #expect(saved.points.count == 90000)
        #expect(saved.points.visible(0...1).first?.band == .off)
        #expect(saved.points.visible(1500...1509).count == 453)
        #expect(raw.first?.f0 == 450 && raw.last?.t == 1799.98)
    }
}