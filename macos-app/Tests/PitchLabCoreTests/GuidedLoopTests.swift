import Foundation
import Testing
@testable import PitchLabCore

struct GuidedLoopTests {
    private func tone(_ start: Double) -> NoteEvent {
        NoteEvent(start_time: start, end_time: start + 1, duration: 1, midi_note: 69,
                  fractional_midi: 69, note_name: "A4", frequency_hz: 440, target_frequency_hz: 440,
                  pitch_deviation_cents: 0, average_confidence: 1, average_rms: 0.1)
    }

    @Test func clipsBothEdgesWithoutBorrowingFrames() throws {
        let notes = [tone(2), tone(3), tone(4)]
        let loop = try #require(GuidedLoop(3.75, 2.5, duration: 6, notes: notes))
        #expect(loop.target.notes.map(\.duration) == [0.5, 0.75])
        #expect(loop.target.notes.first?.average_rms == 0.1)
        let contour: [(time: Double, f0: Double)] = (0..<100).map { i in
            let frequency = (25..<88).contains(i) ? (i < 50 ? 440.0 : 466.16) : 220.0
            return (2.0 + Double(i) / 50.0, frequency)
        }
        let score = PitchScorer.evaluateAttempt(userContour: contour, targetNotes: loop.target.notes, fixedWindows: true)
        #expect(score.noteResults.map(\.voicedFrameCount) == [25, 38])
        #expect(GuidedLoop.weakest(score.noteResults) == notes[1].id)
        #expect(GuidedLoop.weakest([score.noteResults[0]]) == nil)
        #expect(score.alignmentOffset == 0)
        #expect(notes[0].start_time == 2)
    }

    @Test func invalidAndRestSelections() {
        #expect(GuidedLoop(1, 1.01, duration: 10, notes: []) == nil)
        #expect(GuidedLoop(.nan, 2, duration: 10, notes: []) == nil)
        #expect(GuidedLoop(4, 6, duration: 3, notes: []) == nil)
        let rest = GuidedLoop(-1, 2, duration: 1, notes: [tone(1)])
        #expect(rest?.range == 0...1)
        #expect(rest?.target.notes.isEmpty == true)
    }

    @Test func zoomAndBeatAlignment() {
        let window = WaveformWindow(duration: 160, zoom: 16, center: 160)
        #expect(window.time(at: -0.2) == 150)
        #expect(window.time(at: 0.25) == 152.5)
        #expect(window.time(at: 2) == 160)
        let beats = window.beats(bpm: 120, offset: 0.25, width: 500)
        #expect(beats.count == 20 && beats.first == 150.25 && beats.last == 159.75)
        #expect(window.beats(bpm: nil, offset: 0, width: 500).isEmpty)
        #expect(GuidedLoop.beatDuration(bpm: 120, speed: 0.8) == 0.625)
        var rate = 0.65
        for _ in 0..<7 { rate = GuidedLoop.nextSpeed(rate) }
        #expect(rate == 1 && GuidedLoop.nextSpeed(rate) == 1)
    }
}