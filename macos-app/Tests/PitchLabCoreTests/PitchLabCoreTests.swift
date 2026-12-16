import Testing
import Foundation
@testable import PitchLabCore

@Suite("PitchLab Core DSP & Scoring Tests")
struct PitchLabCoreTests {
    @Test("Accurate 440Hz A4 Pitch Detection")
    func testPitchDetectionA4() {
        let tracker = RealtimePitchTracker(sampleRate: 48000.0, bufferSize: 2048)
        let count = 2048
        var buffer = [Float](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = Float(i) / 48000.0
            buffer[i] = 0.5 * sin(2.0 * .pi * 440.0 * t)
        }
        
        buffer.withUnsafeBufferPointer { ptr in
            let res = tracker.process(samples: ptr.baseAddress!, count: count)
            #expect(res.confidence > 0.9)
            let cents = abs(PitchScorer.centsDeviation(userHz: Double(res.f0), refHz: 440.0))
            #expect(cents < 0.5) // Less than 0.5 cents error
        }
    }

    @Test("A strong second harmonic is distinct from a real octave jump")
    func testWeakFundamentalAndOctaveJump() {
        for rate in [44100.0, 48000.0] {
            for hz in [82.41, 196.0, 392.0] {
                let tracker = RealtimePitchTracker(sampleRate: Float(rate), bufferSize: 2048)
                for upper in [false, true] {
                    var samples = [Float](repeating: 0, count: 2048)
                    for i in samples.indices {
                        let angle = 2 * Double.pi * hz * Double(i) / rate
                        let lowerPartials = 0.09 * sin(angle) + 0.05 * sin(3 * angle)
                        let partials = upper ? 0.15 * sin(4 * angle) : lowerPartials
                        samples[i] = Float(0.5 * sin(2 * angle) + partials)
                    }
                    let result = samples.withUnsafeBufferPointer {
                        tracker.process(samples: $0.baseAddress!, count: $0.count)
                    }
                    let expected = upper ? 2 * hz : hz
                    #expect(result.confidence > 0.9)
                    #expect(abs(PitchScorer.centsDeviation(userHz: Double(result.f0), refHz: expected)) < 3)
                }
            }
        }
    }

    @Test("Accurate 261.63Hz C4 Pitch Detection")
    func testPitchDetectionC4() {
        let tracker = RealtimePitchTracker(sampleRate: 48000.0, bufferSize: 2048)
        let count = 2048
        var buffer = [Float](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = Float(i) / 48000.0
            buffer[i] = 0.5 * sin(2.0 * .pi * 261.63 * t)
        }
        
        buffer.withUnsafeBufferPointer { ptr in
            let res = tracker.process(samples: ptr.baseAddress!, count: count)
            #expect(res.confidence > 0.9)
            let cents = abs(PitchScorer.centsDeviation(userHz: Double(res.f0), refHz: 261.63))
            #expect(cents < 1.0)
        }
    }

    @Test("Pitch tracking accumulates tap buffers smaller than its analysis window")
    func testPitchDetectionFromSmallTapBuffers() {
        let tracker = RealtimePitchTracker(sampleRate: 48000, bufferSize: 2048)
        let signal = (0..<2048).map { index in
            Float(0.5 * sin(2 * Double.pi * 440 * Double(index) / 48000))
        }
        var result: (f0: Float, confidence: Float) = (0, 0)
        for chunkStart in stride(from: 0, to: signal.count, by: 512) {
            signal.withUnsafeBufferPointer { buffer in
                result = tracker.process(samples: buffer.baseAddress!.advanced(by: chunkStart), count: 512)
            }
            if chunkStart < 1536 { #expect(result.f0 == 0) }
        }
        #expect(result.confidence > 0.9)
        #expect(abs(PitchScorer.centsDeviation(userHz: Double(result.f0), refHz: 440)) < 0.5)
    }

    @Test("Pitch tracking detects a quiet vocal level")
    func testPitchDetectionAtQuietInputLevel() {
        let tracker = RealtimePitchTracker(sampleRate: 48000, bufferSize: 2048)
        let signal = (0..<2048).map { index in
            Float(0.005 * sin(2 * Double.pi * 440 * Double(index) / 48000))
        }
        let result = signal.withUnsafeBufferPointer {
            tracker.process(samples: $0.baseAddress!, count: signal.count)
        }
        #expect(result.f0 > 0)
        #expect(abs(PitchScorer.centsDeviation(userHz: Double(result.f0), refHz: 440)) < 1)
    }

    @Test("Noise and Silence Gating")
    func testSilenceGating() {
        let tracker = RealtimePitchTracker(sampleRate: 48000.0, bufferSize: 2048)
        let count = 2048
        let silence = [Float](repeating: 0.0001, count: count)
        silence.withUnsafeBufferPointer { ptr in
            let res = tracker.process(samples: ptr.baseAddress!, count: count)
            #expect(res.f0 == 0.0)
            #expect(res.confidence == 0.0)
        }
    }

    @Test("Metronome beat clock follows song position and slowed playback")
    func testMetronomeBeatClock() {
        var clock = MetronomeBeatClock(bpm: 120, startingAt: 0)
        let earlyTick = clock.nextTick(mediaTime: 0.41, playbackRate: 1)
        #expect(earlyTick == nil)
        let first = clock.nextTick(mediaTime: 0.46, playbackRate: 1)
        #expect(first?.beatIndex == 1)
        #expect(abs((first?.delay ?? 0) - 0.04) < 0.001)
        let second = clock.nextTick(mediaTime: 0.94, playbackRate: 0.5, lookahead: 0.13)
        #expect(second?.beatIndex == 2)
        #expect(abs((second?.delay ?? 0) - 0.12) < 0.001)
        var offsetClock = MetronomeBeatClock(bpm: 120, beatOffset: 0.1, startingAt: 0)
        let offsetTick = offsetClock.nextTick(mediaTime: 0.04, playbackRate: 1)
        #expect(offsetTick?.beatIndex == 0)
        #expect(abs((offsetTick?.delay ?? 0) - 0.06) < 0.001)
        clock.reset(startingAt: 8.1)
        #expect(clock.nextBeatIndex == 17)
    }

    @Test("Scoring Engine Tolerances")
    func testScoringTolerances() {
        let note = NoteEvent(
            start_time: 0.0,
            end_time: 1.0,
            duration: 1.0,
            midi_note: 69,
            fractional_midi: 69.0,
            note_name: "A4",
            frequency_hz: 440.0,
            target_frequency_hz: 440.0,
            pitch_deviation_cents: 0.0,
            average_confidence: 1.0
        )
        
        // Accurate singing (442 Hz = ~7.8 cents sharp, well within intermediate 30c)
        let accurateContour = (0..<25).map { (time: Double($0) * 0.04, f0: 442.0) }
        let result = PitchScorer.evaluateAttempt(userContour: accurateContour, targetNotes: [note], tolerance: .intermediate)
        #expect(result.pitchAccuracy == 100.0)
        #expect(result.overallScore > 90.0)
    }

    @Test("Practice sessions persist across store instances")
    func testPracticeSessionPersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PitchLabStoreTest-\(UUID().uuidString)", isDirectory: true)
        let database = directory.appendingPathComponent("practice.sqlite3")
        defer { try? FileManager.default.removeItem(at: directory) }

        let score = PitchScorer.evaluateAttempt(
            userContour: [(time: 0.1, f0: 440), (time: 0.3, f0: 442), (time: 0.5, f0: 441)],
            targetNotes: [NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 69, fractional_midi: 69, note_name: "A4", frequency_hz: 440, target_frequency_hz: 440, pitch_deviation_cents: 0, average_confidence: 1)],
            tolerance: .intermediate
        )
        do {
            let store = try PracticeSessionStore(databaseURL: database)
            try store.save(songName: "Ground Truth", fileHash: "hash-1", phraseName: "Verse", result: score)
        }
        do {
            let reopened = try PracticeSessionStore(databaseURL: database)
            let sessions = try reopened.recentSessions()
            #expect(sessions.count == 1)
            #expect(sessions.first?.songName == "Ground Truth")
            #expect(sessions.first?.phraseName == "Verse")
            #expect(sessions.first?.result.noteResults.first?.noteName == "A4")
            #expect(sessions.first?.result.pitchAccuracy == score.pitchAccuracy)
            let first = try #require(sessions.first)
            #expect(first.result.feltComfortable == nil)
            _ = try reopened.setComfort(true, for: first)
            try reopened.save(songName: "Ground Truth", fileHash: "hash-1", phraseName: "Chorus", result: score)
            let history = try PracticeSessionStore(databaseURL: database)
            #expect(try history.recentSessions(limit: 1).first?.phraseName == "Chorus")
            #expect(try history.recentSessions(limit: 1).first?.result.feltComfortable == nil)
            let rated = try #require(history.recentSessions(limit: 1, offset: 1).first)
            #expect(rated.result.feltComfortable == true && rated.result.pitchAccuracy == score.pitchAccuracy)
            _ = try history.setComfort(false, for: rated)
            #expect(try reopened.recentSessions(limit: 1, offset: 1).first?.result.feltComfortable == false)
            _ = try history.setComfort(nil, for: rated)
            #expect(try reopened.recentSessions(limit: 1, offset: 1).first?.result.feltComfortable == nil)
            #expect(try history.recentSessions(limit: 1, offset: 1).first?.id == sessions.first?.id)
            #expect(try history.recentSessions(limit: 1, offset: 2).isEmpty)
        }
    }

    @Test("Phrase feedback identifies the note and pitch direction")
    func testNoteLevelFeedback() {
        let targets = [
            NoteEvent(start_time: 0, end_time: 0.5, duration: 0.5, midi_note: 60, fractional_midi: 60, note_name: "C4", frequency_hz: 261.63, target_frequency_hz: 261.63, pitch_deviation_cents: 0, average_confidence: 1),
            NoteEvent(start_time: 0.5, end_time: 1, duration: 0.5, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.63, target_frequency_hz: 329.63, pitch_deviation_cents: 0, average_confidence: 1)
        ]
        let attempt = [
            (time: 0.1, f0: 261.63), (time: 0.2, f0: 261.63),
            (time: 0.6, f0: 321.0), (time: 0.7, f0: 321.0)
        ]
        let score = PitchScorer.evaluateAttempt(userContour: attempt, targetNotes: targets, tolerance: .intermediate)
        #expect(score.noteResults.count == 2)
        #expect(score.noteResults[0].pitchAccuracy == 100)
        #expect(score.noteResults[1].pitchAccuracy == 0)
        #expect(score.feedback.contains("E4"))
        #expect(score.feedback.contains("flat"))
    }

    @Test("Phrase evaluation aligns a consistent late start")
    func testPhraseEvaluationAlignsStartDelay() {
        let targets = [
            NoteEvent(start_time: 0, end_time: 0.5, duration: 0.5, midi_note: 60, fractional_midi: 60, note_name: "C4", frequency_hz: 261.63, target_frequency_hz: 261.63, pitch_deviation_cents: 0, average_confidence: 1),
            NoteEvent(start_time: 0.5, end_time: 1, duration: 0.5, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.63, target_frequency_hz: 329.63, pitch_deviation_cents: 0, average_confidence: 1)
        ]
        // Both notes are sung 300 ms after their reference positions.
        let attempt = [
            (time: 0.3, f0: 261.63), (time: 0.4, f0: 261.63),
            (time: 0.8, f0: 329.63), (time: 0.9, f0: 329.63)
        ]
        let score = PitchScorer.evaluateAttempt(userContour: attempt, targetNotes: targets)
        #expect(score.pitchAccuracy == 100)
        #expect(abs((score.alignmentOffset ?? 0) + 0.3) < 0.03)
        #expect(score.timingAccuracy == 0) // pitch alignment must not excuse a 300 ms delay
    }

    @Test("Phrase evaluation aligns a start delayed by more than half a second")
    func testPhraseEvaluationAlignsLongerStartDelay() {
        let targets = [
            NoteEvent(start_time: 0, end_time: 0.5, duration: 0.5, midi_note: 60, fractional_midi: 60, note_name: "C4", frequency_hz: 261.63, target_frequency_hz: 261.63, pitch_deviation_cents: 0, average_confidence: 1),
            NoteEvent(start_time: 0.5, end_time: 1, duration: 0.5, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.63, target_frequency_hz: 329.63, pitch_deviation_cents: 0, average_confidence: 1)
        ]
        let attempt = [
            (time: 0.8, f0: 261.63), (time: 0.9, f0: 261.63),
            (time: 1.3, f0: 329.63), (time: 1.4, f0: 329.63)
        ]
        let score = PitchScorer.evaluateAttempt(userContour: attempt, targetNotes: targets)
        #expect(score.pitchAccuracy == 100)
        #expect(abs((score.alignmentOffset ?? 0) + 0.8) < 0.03)
        #expect(score.noteResults.allSatisfy { $0.voicedFrameCount > 0 })
    }

    @Test("Pitch frames near note boundaries are assigned to one note")
    func testPhraseEvaluationIncludesBoundaryFramesOnlyOnce() {
        let targets = [
            NoteEvent(start_time: 0, end_time: 0.5, duration: 0.5, midi_note: 60, fractional_midi: 60, note_name: "C4", frequency_hz: 261.63, target_frequency_hz: 261.63, pitch_deviation_cents: 0, average_confidence: 1),
            NoteEvent(start_time: 0.5, end_time: 1, duration: 0.5, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.63, target_frequency_hz: 329.63, pitch_deviation_cents: 0, average_confidence: 1)
        ]
        let attempt = [
            (time: 0.12, f0: 261.63), (time: 0.47, f0: 261.63),
            (time: 0.53, f0: 329.63), (time: 0.88, f0: 329.63)
        ]
        let score = PitchScorer.evaluateAttempt(userContour: attempt, targetNotes: targets)
        #expect(score.noteResults.allSatisfy { $0.voicedFrameCount > 0 })
        #expect(score.noteResults.reduce(0) { $0 + $1.voicedFrameCount } == attempt.count)
    }

    @Test("Phrase evaluation explains when no voiced pitch was captured")
    func testPhraseEvaluationNoVoicedPitch() {
        let note = NoteEvent(start_time: 0, end_time: 0.5, duration: 0.5, midi_note: 60, fractional_midi: 60, note_name: "C4", frequency_hz: 261.63, target_frequency_hz: 261.63, pitch_deviation_cents: 0, average_confidence: 1)
        let score = PitchScorer.evaluateAttempt(userContour: [(time: 0.1, f0: 0)], targetNotes: [note])
        #expect(score.pitchAccuracy == 0)
        #expect(score.noteResults.first?.voicedFrameCount == 0)
        #expect(score.feedback.contains("microphone"))
    }

    @Test("Scoring uses recorded pitch, not a quantized key, with optional octave matching")
    func testRecordedReference() {
        let note = NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 69, fractional_midi: 69.38, note_name: "A4", frequency_hz: 450, target_frequency_hz: 440, pitch_deviation_cents: 38.9, average_confidence: 1)
        let take = [(time: 0.0, f0: 450.0), (time: 0.1, f0: 450.0)]
        #expect(PitchScorer.evaluateAttempt(userContour: take, targetNotes: [note], tolerance: .advanced).pitchAccuracy == 100)
        let lower = take.map { (time: $0.time, f0: $0.f0 / 2) }
        #expect(PitchScorer.evaluateAttempt(userContour: lower, targetNotes: [note]).pitchAccuracy == 0)
        #expect(PitchScorer.evaluateAttempt(userContour: lower, targetNotes: [note], matchOctaves: true).pitchAccuracy == 100)
        let piano = take.map { (time: $0.time, f0: 440.0) }
        #expect(PitchScorer.evaluateAttempt(userContour: piano, targetNotes: [note], tolerance: SkillLevel(profileTier: "Beginner")).pitchAccuracy == 100)
        #expect(PitchScorer.evaluateAttempt(userContour: piano, targetNotes: [note], tolerance: .intermediate).pitchAccuracy == 0)
        let reference = piano.map { PitchContourPoint(t: $0.time, f0: $0.f0, c: 1) }
        #expect(PitchScorer.evaluateAttempt(userContour: piano, targetNotes: [note], tolerance: .advanced, referenceContour: reference).pitchAccuracy == 100)
        #expect(PitchScorer.evaluateAttempt(userContour: take, targetNotes: []).overallScore == 0)
    }

    @Test("Auto input finds a microphone on channel two")
    func testChannelSelection() {
        var silent = [Float](repeating: 0, count: 128)
        var active = (0..<128).map { Float(sin(2 * Double.pi * 440 * Double($0) / 48000)) }
        silent.withUnsafeMutableBufferPointer { first in
            active.withUnsafeMutableBufferPointer { second in
                let inputs = [first.baseAddress!, second.baseAddress!]
                let selected = inputs.withUnsafeBufferPointer { channels in
                    AudioEngineManager.strongestChannel(channels.baseAddress!, count: 2, frames: 128)
                }
                #expect(selected == 1)
            }
        }
    }

    @Test("MIDI export writes tempo, key, and vocal note events")
    func testMIDIExport() {
        let note = NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.63, target_frequency_hz: 329.63, pitch_deviation_cents: 0, average_confidence: 1)
        let midi = MIDIExporter.makeMIDI(notes: [note], tempoBPM: 77, key: "E major", title: "Practice")
        #expect(String(data: midi.prefix(4), encoding: .ascii) == "MThd")
        #expect(midi.range(of: Data([0xFF, 0x51, 0x03])) != nil)
        #expect(midi.range(of: Data([0xFF, 0x59, 0x02, 0x04, 0x00])) != nil)
        #expect(midi.range(of: Data([0x90, 64, 88])) != nil)
        #expect(midi.range(of: Data([0x80, 64, 0])) != nil)
    }

    @Test("MIDI export omits quiet pitch detections relative to vocal level")
    func testMIDIExportQuietNoteGate() {
        let notes = [
            NoteEvent(start_time: 0, end_time: 0.3, duration: 0.3, midi_note: 40, fractional_midi: 40, note_name: "E2", frequency_hz: 82.4, target_frequency_hz: 82.4, pitch_deviation_cents: 0, average_confidence: 0.8, average_rms: 0.04),
            NoteEvent(start_time: 0.35, end_time: 0.55, duration: 0.2, midi_note: 41, fractional_midi: 41, note_name: "F2", frequency_hz: 87.3, target_frequency_hz: 87.3, pitch_deviation_cents: 0, average_confidence: 0.8, average_rms: 0.14),
            NoteEvent(start_time: 0.5, end_time: 1, duration: 0.5, midi_note: 64, fractional_midi: 64, note_name: "E4", frequency_hz: 329.6, target_frequency_hz: 329.6, pitch_deviation_cents: 0, average_confidence: 0.8, average_rms: 0.3),
            NoteEvent(start_time: 1.2, end_time: 1.7, duration: 0.5, midi_note: 67, fractional_midi: 67, note_name: "G4", frequency_hz: 392, target_frequency_hz: 392, pitch_deviation_cents: 0, average_confidence: 0.8, average_rms: 0.4)
        ]
        let midi = MIDIExporter.makeMIDI(notes: notes, tempoBPM: 120, key: nil, title: "Practice")
        #expect(midi.range(of: Data([0x90, 40, 88])) == nil)
        #expect(midi.range(of: Data([0x90, 41, 88])) == nil)
        #expect(midi.range(of: Data([0x90, 64, 88])) != nil)
        #expect(midi.range(of: Data([0x90, 67, 88])) != nil)
    }
}
