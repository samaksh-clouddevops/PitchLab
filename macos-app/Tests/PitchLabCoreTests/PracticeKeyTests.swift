import Foundation
import Testing
@testable import PitchLabCore

@Suite("Practice key")
struct PracticeKeyTests {
    private var original: SongAnalysis {
        let note = NoteEvent(start_time: 1, end_time: 2, duration: 1, midi_note: 69, fractional_midi: 69.1,
                             note_name: "A4", frequency_hz: 442.55, target_frequency_hz: 440,
                             pitch_deviation_cents: 10, average_confidence: 0.97, average_rms: 0.2)
        let phrase = PracticePhrase(id: "p1", section: "A", start_time: 0.9, end_time: 2.1,
                                    duration: 1.2, note_count: 1, notes: [note])
        let contour = (0..<100).map { PitchContourPoint(t: 1 + Double($0) / 100, f0: $0 < 50 ? 450 : 435, c: 0.9) }
        return SongAnalysis(status: "success", separation_mode: "demucs_local", file_hash: "song",
                            audio_path: "source", original_mix_path: "mix", vocal_stem: "vocal", instrumental_stem: "music",
                            duration: 3, sample_rate: 48000, estimated_key: "B minor", estimated_bpm: 120,
                            alternate_bpm: 60, beat_offset_seconds: 0.3, vocal_range: VocalRange(min_hz: 435, max_hz: 450),
                            note_count: 1, phrase_count: 1, notes: [note], phrases: [phrase], pitch_contour: contour,
                            technique_markers: nil)
    }

    @Test("Octave boundary, continuous guidance, scoring and slow playback stay aligned", arguments: [-4, 3])
    func reference(steps: Int) throws {
        let song = original
        let result = PracticeKey.transpose(song, steps: steps, voice: "newVoice", backing: "newMusic")
        let scale = pow(2.0, Double(steps) / 12)
        let note = try #require(result.phrases.first?.notes.first)
        #expect(result.original_mix_path == nil && result.instrumental_stem == "newMusic")
        #expect(result.vocal_stem == "newVoice" && song.vocal_stem == "vocal")
        #expect(result.estimated_key == (steps == 3 ? "D minor" : "G minor"))
        #expect(result.notes[0].id == note.id && note.note_name == (steps == 3 ? "C5" : "F4"))
        #expect(note.fractional_midi == 69.1 + Double(steps) && note.pitch_deviation_cents == 10)
        #expect(note.frequency_hz == 442.55 * scale && note.target_frequency_hz == 440 * scale)
        #expect(result.vocal_range.max_hz == 450 * scale && result.beat_offset_seconds == 0.3)
        #expect(result.pitch_contour.map(\.t) == song.pitch_contour.map(\.t))
        #expect(result.pitch_contour.map(\.f0) == song.pitch_contour.map { $0.f0 * scale })
        #expect(result.phrases[0].start_time == 0.9 && result.phrases[0].end_time == 2.1)
        let timeline = PracticeTarget.timeline(notes: result.notes, from: 0, rate: 0.8)
        #expect(timeline[0].start == 1.25 && timeline[0].hold == 1.25)
        let cue = PitchScorer.guidance(at: 1.1, userHz: 450 * scale, notes: result.notes,
                                       reference: result.pitch_contour, tolerance: .advanced, matchOctaves: false)
        #expect(cue?.cents == 0)
        let take = song.pitch_contour.map { ($0.t, $0.f0 * scale) }
        let score = PitchScorer.evaluateAttempt(userContour: take, targetNotes: [note], tolerance: .advanced,
                                                referenceContour: result.pitch_contour)
        #expect(score.pitchAccuracy == 100 && score.averageCentsError == 0)
        let evidence = try #require(score.noteResults.first?.rangeEvidence)
        #expect(evidence.midi == 69 + steps && evidence.longestMatch > 0.99)
    }

    @Test("Zero bypasses Python and keeps the original stereo mix")
    func bypass() async throws {
        let (result, files) = try await PracticeKeyRender.prepare(original: original, steps: 0)
        #expect(files == nil && result.original_mix_path == "mix" && result.notes[0].note_name == "A4")
    }

    @Test("Only calibrated ranges get a suggestion and both ends must fit")
    func fit() {
        var profile = UserVocalProfile.defaultProfile()
        let high = VocalRange(min_hz: 160, max_hz: 330)
        #expect(PracticeKey.suggestion(range: high, profile: profile) == nil)
        profile.isCalibrated = true
        #expect(PracticeKey.suggestion(range: high, profile: profile) == -3)
        #expect(PracticeKey.suggestion(range: VocalRange(min_hz: 125, max_hz: 265), profile: profile) == 1)
        #expect(PracticeKey.suggestion(range: VocalRange(min_hz: 120, max_hz: 330), profile: profile) == nil)
        #expect(PracticeKey.suggestion(range: VocalRange(min_hz: 150, max_hz: 270), profile: profile) == 0)
    }

    @Test("Three comparable takes only suggest a step; staying resets readiness")
    func progress() throws {
        let id = UUID()
        func context(_ steps: Int = -2, rate: Double = 1, octaves: Bool = false) -> PracticeKeyContext {
            PracticeKeyContext(songID: id, phrases: ["p1"], steps: steps, rate: rate, tolerance: .beginner,
                               mode: "Match", matchOctaves: octaves)
        }
        var score = PitchScorer.evaluateAttempt(userContour: original.pitch_contour.map { ($0.t, $0.f0) },
                                                targetNotes: original.notes, referenceContour: original.pitch_contour)
        let legacy = try JSONEncoder().encode(score)
        #expect(try JSONDecoder().decode(ScoreResult.self, from: legacy).keyContext == nil)
        score.keyContext = context()
        score.completedSelection = true
        let saved = try JSONEncoder().encode(score)
        #expect(try JSONDecoder().decode(ScoreResult.self, from: saved).keyContext == context())
        var progress = KeyProgress()
        progress.record(score, sessionID: "first")
        progress.record(score, sessionID: "second")
        progress.record(score, sessionID: "second")
        #expect(progress.next(for: context(), goal: 0) == nil)
        progress.record(score, sessionID: "third")
        #expect(progress.next(for: context(), goal: 0) == -1)
        #expect(progress.next(for: context(), goal: -4) == -3)
        #expect(progress.next(for: context(), goal: -2) == nil)
        #expect(progress.next(for: context(rate: 0.8), goal: 0) == nil)
        #expect(progress.next(for: context(-1), goal: 0) == nil)
        progress.record(score, sessionID: "fourth")
        progress.markUncomfortable(sessionID: "first")
        #expect(progress.next(for: context(), goal: 0) == -1)
        progress.markUncomfortable(sessionID: "second")
        #expect(progress.count(for: context()) == 0)
        progress.record(score, sessionID: "fifth")
        var skipped = score
        skipped.completedSelection = false
        progress.record(skipped, sessionID: "skipped")
        #expect(progress.count(for: context()) == 0)
        progress.record(score, sessionID: "sixth")
        score.keyContext = context(octaves: true)
        progress.record(score, sessionID: "octaves")
        #expect(progress.count(for: context(octaves: true)) == 0)
        var partial = PitchScorer.evaluateAttempt(userContour: [(1, 442.55)], targetNotes: original.notes)
        partial.keyContext = context()
        partial.completedSelection = true
        progress.record(partial, sessionID: "partial")
        #expect(progress.count(for: context()) == 0)
    }
}