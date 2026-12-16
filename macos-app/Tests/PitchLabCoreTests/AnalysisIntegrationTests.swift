import Foundation
import Testing
@testable import PitchLabCore

@Suite("Analysis integration")
struct AnalysisIntegrationTests {
    @Test("Waveform bins preserve peaks across partial reads and stereo channels")
    func vocalOverview() {
        var overview = VocalOverview(frames: 10, columns: 4)
        let samples: [Float] = [0, -0.5, 0, 0, 0, 0.125, 0, 0, 0, -1]
        Array(samples.prefix(6)).withUnsafeBufferPointer { overview.include($0, at: 0) }
        Array(samples.dropFirst(6)).withUnsafeBufferPointer { overview.include($0, at: 6) }
        #expect(overview.peaks == [0.5, 0, 0.125, 1])
        let other: [Float] = [0.5, -0.75, 0, 0, 0, 0.25]
        other.withUnsafeBufferPointer { overview.include($0, at: 2) }
        #expect(overview.peaks == [0.5, 0.75, 0.25, 1])
        #expect(VocalOverview(frames: 100_000_000).peaks.count == 1536)
        #expect(VocalOverview(frames: 0).peaks.isEmpty)
    }

    @Test("Later phrases ignore queued time ticks, superseded seeks and late resumes")
    func phraseSeeks() {
        var clock = PhrasePlaybackClock()
        let first = clock.beginSeek(to: 0.25, play: true)
        let started = clock.finishSeek(first, finished: true)
        #expect(started)
        clock.update(mediaTime: 0.75)
        let second = clock.beginSeek(to: 12.375, play: true)
        clock.update(mediaTime: 0.8)
        #expect(clock.time == 12.375)
        let third = clock.beginSeek(to: 32.5, play: true)
        let superseded = clock.finishSeek(second, finished: true)
        #expect(!superseded)
        #expect(clock.isSeeking)
        let switched = clock.finishSeek(third, finished: true)
        #expect(switched)
        clock.update(mediaTime: 32.7)
        clock.update(mediaTime: 12.4)
        #expect(clock.time == 32.7)
        let repeatSeek = clock.beginSeek(to: 32.5, play: true)
        clock.pause()
        let resumedAfterPause = clock.finishSeek(repeatSeek, finished: true)
        #expect(!resumedAfterPause)
        #expect(!clock.isPlaying)
        let previousSong = clock.beginSeek(to: 5, play: true)
        clock.reset()
        let resumedAfterReset = clock.finishSeek(previousSong, finished: true)
        #expect(!resumedAfterReset)
        #expect(clock.time == 0)
    }

    @Test("A delayed UI tick never adds an offset after a phrase switch or repeat")
    func displayAtRenderTime() {
        var clock = PhrasePlaybackClock()
        for start in [0.25, 12.375, 127.625, 12.375, 12.375] {
            let end = start + 4
            let ticket = clock.beginSeek(to: start, play: true)
            #expect(clock.displayTime(mediaTime: 134, end: end) == start)
            _ = clock.finishSeek(ticket, finished: true)
            clock.update(mediaTime: start + 0.05)
            for rate in [0.65, 0.8, 1.0] {
                let media = start + 0.25 * rate
                #expect(clock.displayTime(mediaTime: media, end: end) == media)
            }
            #expect(clock.displayTime(mediaTime: end + 0.2, end: end) == end)
            #expect(clock.displayTime(mediaTime: .nan, end: end) == clock.time)
            clock.pause()
            #expect(clock.displayTime(mediaTime: end, end: end) == clock.time)
        }
    }

    @Test("Worker progress survives arbitrary byte splits and the final error survives EOF")
    func splitMessages() {
        let json = #"{"stage":"pitch","message":"Mélodie"}"#
        let stream = "PITCHLAB_PROGRESS|\(json)\r\n{\"type\":\"error\",\"message\":\"Missing model\"}"
        var messages = WorkerMessages()
        var events: [Data] = []
        for byte in stream.utf8 { messages.consume(Data([byte])) { events.append($0) } }
        messages.consume(Data([10])) { events.append($0) }
        #expect(events == [Data(json.utf8)])
        #expect(messages.failure == "Missing model")
        #expect(messages.reply?.type == "error")
        var next = WorkerMessages()
        for byte in "{\"id\":\"second\",\"type\":\"complete\"}\n".utf8 {
            next.consume(Data([byte])) { events.append($0) }
        }
        #expect(next.reply?.id == "second" && next.reply?.type == "complete")
        #expect(next.failure == nil)
    }

    @Test("Legacy catalog entries remember separate phrase positions across restarts")
    func savedPositions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try SongLibrary(directory: root)
        let ids = [UUID(), UUID()]
        for id in ids {
            let folder = root.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let entry = SongLibrary.Entry(id: id, title: "Melody", hash: "same", imported: .distantPast, duration: 20, notes: 7, phrases: 3)
            try JSONEncoder().encode(entry).write(to: folder.appendingPathComponent("entry.json"))
        }
        #expect(try library.entries().allSatisfy { $0.lastPhrase == nil })
        _ = try library.bookmark(ids[0], phrase: 2)
        #expect(throws: Error.self) { try library.bookmark(ids[0], phrase: 4) }
        let reopened = try SongLibrary(directory: root).entries()
        #expect(reopened.first?.id == ids[0])
        #expect(reopened.first?.lastPhrase == 2)
        #expect(reopened.last?.lastPhrase == nil)
    }

    #if os(macOS)
    private static let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("The real worker imports a fixture into a durable, reopenable library",
          .enabled(if: LocalPythonRuntime.interpreter(in: AnalysisIntegrationTests.project) != nil))
    func importAndReopen() async throws {
        let fixture = Self.project.appendingPathComponent("shared/fixtures/stepped_melody_c_major.wav")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PitchLab songs \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try SongLibrary(directory: root)
        let song = try await library.importSong(from: fixture, isolated: true, phraseLimit: 0.75) { _ in }
        #expect(song.phrases.count >= 2)
        let entry = try #require(try library.entries().first)
        _ = try library.bookmark(entry.id, phrase: 2)
        let reopened = try SongLibrary(directory: root)
        #expect(try reopened.entries().first?.lastPhrase == 2)
        #expect(try reopened.open(entry.id).file_hash == song.file_hash)
        let waveform = try await VocalOverview.read(song.vocal_stem)
        #expect(waveform.peaks.contains { $0 > 0 })
        let second = try await library.importSong(from: fixture, isolated: true, phraseLimit: 12) { _ in }
        #expect(second.vocal_stem != song.vocal_stem)
        #expect(second.file_hash == song.file_hash)
        #expect(try library.entries().count == 2)
    }

    @Test("Find a python3-only virtual environment and skip broken links")
    func pythonDiscovery() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("PitchLab test \(UUID().uuidString)")
        let environment = root.appendingPathComponent(".venv")
        let bin = environment.appendingPathComponent("bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try Data().write(to: environment.appendingPathComponent("pyvenv.cfg"))
        try files.createSymbolicLink(at: bin.appendingPathComponent("python3.11"), withDestinationURL: root.appendingPathComponent("missing"))
        #expect(LocalPythonRuntime.interpreter(in: root) == nil)
        let python = bin.appendingPathComponent("python3")
        try files.createSymbolicLink(at: python, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(LocalPythonRuntime.interpreter(in: root)?.path == python.path)
        #expect(LocalPythonRuntime.interpreter(in: environment)?.path == python.path)
    }
    #endif

    @Test("A saved listen-only song can reopen without the external source file")
    func reopenSilentSong() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = folder.appendingPathComponent("silence.wav")
        let json: [String: Any] = [
            "status": "success", "file_hash": "silent", "audio_path": "unavailable.wav",
            "original_mix_path": local.path, "vocal_stem": local.path, "instrumental_stem": local.path,
            "duration": 1, "sample_rate": 44100, "vocal_range": ["min_hz": 0, "max_hz": 0],
            "note_count": 0, "phrase_count": 1, "notes": [], "pitch_contour": [],
            "phrases": [["id": "phrase_0", "section": "Full Song", "start_time": 0, "end_time": 1,
                         "duration": 1, "note_count": 0, "notes": []] as [String: Any]]
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent("analysis.json"))
        let entry = SongLibrary.Entry(id: id, title: "Silence", hash: "silent", imported: Date(), duration: 1, notes: 0, phrases: 1)
        let library = try SongLibrary(directory: root)
        #expect(try library.entries().isEmpty)
        try JSONEncoder().encode(entry).write(to: folder.appendingPathComponent("entry.json"))
        #expect(throws: Error.self) { try library.open(id) }
        // The catalog checks availability only; audio decoding is covered by the Python WAV tests.
        try Data().write(to: local)
        let reopened = try SongLibrary(directory: root)
        #expect(try reopened.entries().first?.id == id)
        let song = try reopened.open(id)
        #expect(song.phrases.first?.notes.isEmpty == true)
        #expect(song.phrases.first?.duration == 1)
    }

    private func a4(at start: Double = 0) -> NoteEvent {
        NoteEvent(start_time: start, end_time: start + 1, duration: 1, midi_note: 69, fractional_midi: 69,
                  note_name: "A4", frequency_hz: 440, target_frequency_hz: 440,
                  pitch_deviation_cents: 0, average_confidence: 1)
    }

    @Test("Practice targets preserve the recording and scale entries, holds and pauses across phrases")
    func practiceTimeline() throws {
        let source = NoteEvent(start_time: 14, end_time: 14.4, duration: 0.4, midi_note: 69, fractional_midi: 69.38,
                               note_name: "A4", frequency_hz: 450, target_frequency_hz: 440,
                               pitch_deviation_cents: 38.9, average_confidence: 1)
        let targets = PracticeTarget.timeline(notes: [a4(at: 12.2), source], from: 12, rate: 0.8)
        let first = try #require(targets.first)
        let last = try #require(targets.last)
        #expect(abs(first.start - 0.25) < 0.001)
        #expect(abs(last.start - 2.5) < 0.001)
        #expect(abs(last.gapBefore - 1) < 0.001)
        #expect(abs(last.hold - 0.5) < 0.001)
        #expect(last.note.frequency_hz == 450 && last.note.start_time == 14)
        #expect(PracticeTarget.timeline(notes: [source], from: 12, rate: 0).isEmpty)
    }

    private func c3(at time: Double, duration: Double = 1) -> NoteEvent {
        NoteEvent(start_time: time, end_time: time + duration, duration: duration, midi_note: 48, fractional_midi: 48,
                  note_name: "C3", frequency_hz: 130.81, target_frequency_hz: 130.81,
                  pitch_deviation_cents: 0, average_confidence: 1)
    }

    @Test("Difficulty needs evidence, distinguishes levels and excludes leaps across pauses")
    func songDifficulty() throws {
        #expect(SongDifficulty(notes: [a4()]) == nil)
        let plain = [a4(), a4(at: 1), a4(at: 2), a4(at: 3)]
        #expect(SongDifficulty(notes: plain)?.level == .beginner)
        let spaced = try #require(SongDifficulty(notes: plain + [c3(at: 6)]))
        #expect(spaced.level == .intermediate && spaced.largestJump == 0 && spaced.span == 21)
        let complex = try #require(SongDifficulty(notes: [c3(at: 0), a4(at: 1), c3(at: 2), a4(at: 3), c3(at: 4, duration: 6)]))
        #expect(complex.level == .advanced && complex.longestHold == 6 && complex.largestJump == 21)
        let run = (0..<4).map { c3(at: Double($0) * 0.125, duration: 0.125) }
        #expect(SongDifficulty(notes: run)?.fastestRun == 8)
        #expect(SongDifficulty(notes: run)?.level == .intermediate)
    }

    @Test("Exercises distinguish timing, missing evidence, short holds and octave choices")
    func exercises() throws {
        func take(_ delta: Double, count: Int = 20, hz: Double = 440, octaves: Bool = false) -> ScoreResult {
            let frames = (0..<count).map { (time: 12 + delta + Double($0) * 0.04, f0: hz) }
            return PitchScorer.evaluateAttempt(userContour: frames, targetNotes: [a4(at: 12)], matchOctaves: octaves)
        }
        let late = take(0.15)
        #expect(late.feedback.contains("150 ms late"))
        #expect(late.lesson?.skill == "Entrance timing")
        #expect(take(-0.12).feedback.contains("120 ms early"))
        #expect(take(0, count: 1).lesson == nil)
        #expect(take(0, count: 7).lesson?.skill == "Sustaining the note")
        #expect(take(0, hz: 220).lesson?.skill == "Pitch range")
        #expect(take(0, hz: 220, octaves: true).lesson?.skill == "Independent singing")
        let restored = try JSONDecoder().decode(ScoreResult.self, from: JSONEncoder().encode(late))
        #expect(restored.lesson?.noteID == a4(at: 12).id)
        let offset = try #require(restored.noteResults.first?.firstVoiceOffset)
        #expect(abs(offset - 0.15) < 0.001)
    }

    @Test("A well-matched first note followed by a flat jump gets a two-note drill")
    func jumpExercise() {
        let frames = (0..<50).map { (time: Double($0) * 0.04, f0: $0 < 25 ? 130.81 : 425.0) }
        let take = PitchScorer.evaluateAttempt(userContour: frames, targetNotes: [c3(at: 0), a4(at: 1)])
        #expect(take.lesson?.skill == "Landing a jump")
        #expect(take.lesson?.exercise.contains("C3 → A4") == true)
        #expect(take.feedback.contains("flat"))
        #expect(take.noteResults.last?.firstVoiceOffset == nil)
    }

    @Test("A delayed re-entry after a rest is visible even when the first note starts on time")
    func separatedEntry() throws {
        let first = (0..<25).map { (time: Double($0) * 0.04, f0: 440.0) }
        let second = (0..<20).map { (time: 2.12 + Double($0) * 0.04, f0: 440.0) }
        let take = PitchScorer.evaluateAttempt(userContour: first + second, targetNotes: [a4(), a4(at: 2)])
        #expect(take.noteResults.first?.firstVoiceOffset == 0)
        let entry = try #require(take.noteResults.last?.firstVoiceOffset)
        #expect(abs(entry - 0.12) < 0.001)
        #expect(take.lesson?.noteID == a4(at: 2).id)
        #expect(take.feedback.contains("120 ms late"))
    }

    @Test("Old saved sessions decode without coaching or note timing fields")
    func legacyCoaching() throws {
        let old = #"{"overallScore":90,"pitchAccuracy":90,"timingAccuracy":90,"durationAccuracy":90,"averageCentsError":2,"feedback":"Saved","noteResults":[{"id":"n","noteName":"A4","pitchAccuracy":90,"averageSignedCents":2,"coverage":90,"voicedFrameCount":20}]}"#
        let score = try JSONDecoder().decode(ScoreResult.self, from: Data(old.utf8))
        #expect(score.lesson == nil && score.feedback == "Saved")
        #expect(score.noteResults.first?.firstVoiceOffset == nil)
    }

    @Test("Live guidance uses the recorded curve, octave setting and tolerance, and stops during rests")
    func liveGuidance() {
        let curve = [PitchContourPoint(t: 12.49, f0: 450, c: 1), PitchContourPoint(t: 12.5, f0: 220, c: 0.1)]
        func cue(_ hz: Double, at time: Double = 12.5, level: SkillLevel = .intermediate,
                 octaves: Bool = false) -> PitchScorer.Guidance.Direction? {
            PitchScorer.guidance(at: time, userHz: hz, notes: [a4(at: 12)], reference: curve,
                                 tolerance: level, matchOctaves: octaves)?.direction
        }
        #expect(cue(440) == .higher)
        #expect(cue(440, level: .beginner) == .inTune)
        #expect(cue(460) == .lower)
        #expect(cue(225, octaves: true) == .inTune)
        #expect(cue(225) == .higher)
        #expect(cue(440, at: 12) == .inTune)
        #expect(cue(440, at: 13) == nil)
        #expect(cue(0) == nil)
    }

    @Test("Vibrato doesn't alternate corrections; sustained errors do, and matching is immediate")
    func stableLiveCues() {
        var live = LivePitchGuidance()
        func sing(_ cents: Double, _ time: Double) -> PitchScorer.Guidance.Direction? {
            let cue = PitchScorer.guidance(at: time, userHz: 440 * pow(2, cents / 1200),
                notes: [a4(), a4(at: 1)], reference: [], tolerance: .advanced, matchOctaves: false)
            live.observe(cue, at: time + 50)
            if case .cue(let result) = live.state(at: time + 50) { return result.direction }
            return nil
        }
        for i in 0..<30 {
            let t = Double(i) * 0.02
            let direction = sing(65 * sin(2 * .pi * 5 * t), t)
            #expect(direction == .inTune)
        }
        _ = sing(-60, 0.60)
        _ = sing(-60, 0.65)
        #expect(sing(-60, 0.70) == .higher)
        #expect(sing(60, 0.74) == nil)
        #expect(sing(60, 0.84) == .lower)
        #expect(sing(0, 0.86) == .inTune)
        _ = sing(60, 0.92)
        #expect(sing(60, 1.02) == nil) // new note, same name
        #expect(sing(60, 1.12) == .lower)
        if case .waiting = live.state(at: 51.31) {} else { Issue.record("Stale correction") }
        #expect(sing(-60, 1.32) == nil)
        live.observe(nil, at: 51.38)
        if case .rest = live.state(at: 51.39) {} else { Issue.record("Missing rest") }
    }

    @Test("Capture timestamps use the window center even without a host timestamp")
    func windowCenter() {
        let valid = PracticeCaptureTiming.windowCenter(bufferStart: 10, callback: 10.05,
            frames: 480, window: 1920, sampleRate: 48000)
        let fallback = PracticeCaptureTiming.windowCenter(bufferStart: nil, callback: 10.01,
            frames: 480, window: 1920, sampleRate: 48000)
        #expect(abs(valid - 9.99) < 1e-8)
        #expect(abs(valid - fallback) < 1e-8)
    }

    @Test("Correct device delay once, at playback speed, without accepting frames from another loop")
    func calibratedTime() throws {
        let timing = PracticeCaptureTiming(milliseconds: 200)
        let early = PracticeCaptureTiming(milliseconds: -100)
        let slow = try #require(timing.songTime(sample: 99.95, anchorHost: 100, anchorMedia: 15,
                                               rate: 0.8, startedAt: 98, end: 16))
        #expect(abs(slow - 14.8) < 1e-8)
        let late = try #require(early.songTime(sample: 99.95, anchorHost: 100, anchorMedia: 15,
                                              rate: 1, startedAt: 98, end: 16))
        #expect(abs(late - 15.05) < 1e-8)
        func tail(_ sample: Double) -> Double? {
            timing.songTime(sample: sample, anchorHost: 101, anchorMedia: 16, rate: 1, startedAt: 98, end: 16)
        }
        #expect(tail(97.95) == nil)
        #expect(tail(98.12) == nil)
        let last = try #require(tail(101.15))
        #expect(abs(last - 15.95) < 1e-8)
        #expect(tail(101.25) == nil)
        #expect(PracticeCaptureTiming.settingsKey(input: "ab", output: "c") !=
                PracticeCaptureTiming.settingsKey(input: "a", output: "bc"))
    }

    @Test("Calibration corrects device delay but does not forgive a late singer")
    func calibratedScoring() {
        func score(delay: Int, lateness: Double) -> ScoreResult {
            let timing = PracticeCaptureTiming(milliseconds: delay)
            let frames = (0..<20).compactMap { i -> (time: Double, f0: Double)? in
                let host = 50.2 + Double(i) * 0.04 + lateness
                guard let t = timing.songTime(sample: host, anchorHost: host + 0.04, anchorMedia: 12 + (host + 0.04 - 50),
                                              rate: 1, startedAt: 50, end: 13) else { return nil }
                return (t, 440)
            }
            return PitchScorer.evaluateAttempt(userContour: frames, targetNotes: [a4(at: 12)])
        }
        #expect(score(delay: 0, lateness: 0).timingAccuracy < 50)
        #expect(score(delay: 200, lateness: 0).timingAccuracy == 100)
        #expect(score(delay: 200, lateness: 0.15).timingAccuracy < 65)
    }

    @Test("One correct note cannot carry four notes, or a sparse set of frames a sustained note")
    func coverageMatters() {
        let voiced = (0..<25).map { (time: Double($0) * 0.04, f0: 440.0) }
        let complete = PitchScorer.evaluateAttempt(userContour: voiced, targetNotes: [a4()])
        #expect(complete.overallScore == 100)
        let partial = PitchScorer.evaluateAttempt(userContour: voiced, targetNotes: [a4(), a4(at: 2), a4(at: 4), a4(at: 6)])
        #expect(partial.pitchAccuracy == 100)
        #expect(partial.overallScore == 25)
        #expect(partial.feedback.contains("Note 2"))
        let sparse = PitchScorer.evaluateAttempt(userContour: [voiced[0], voiced[10], voiced[20]], targetNotes: [a4()])
        #expect(sparse.durationAccuracy <= 18)
        #expect(sparse.overallScore < 35)
    }

    @Test("Both pitch directions and unstable singing give different corrections")
    func feedbackDirection() {
        func result(_ deviations: [Double]) -> ScoreResult {
            let frames = deviations.enumerated().map { index, cents in
                (time: Double(index) * 0.04, f0: 440 * pow(2.0, cents / 1200))
            }
            return PitchScorer.evaluateAttempt(userContour: frames, targetNotes: [a4()])
        }
        #expect(result([60, 60, 60, 60]).feedback.contains("lower"))
        #expect(result([-60, -60, -60, -60]).feedback.contains("higher"))
        let unstable = result([-60, 60, -60, 60])
        #expect(unstable.feedback.contains("pitch curve"))
        #expect(!unstable.feedback.contains("flat"))
    }

    @Test("Only the latest take can update feedback, even after repeats, silence or a phrase change")
    func loopFeedback() {
        let score = PitchScorer.evaluateAttempt(userContour: [(time: 0, f0: 440)], targetNotes: [a4()])
        var feedback = PracticeFeedback()
        let first = feedback.begin(repeating: true)
        feedback.finish(first, result: score)
        #expect(feedback.previousPass != nil && feedback.score == nil && !feedback.isScoring)
        let late = feedback.begin(repeating: true)
        feedback.markSilent()
        feedback.finish(late, result: score)
        #expect(feedback.missedVoice && feedback.previousPass == nil)
        let stale = feedback.begin(repeating: true)
        let final = feedback.begin(repeating: false)
        feedback.finish(stale, result: score)
        #expect(feedback.isScoring && feedback.previousPass == nil)
        feedback.finish(final, result: score)
        #expect(feedback.score != nil && !feedback.isScoring)
        feedback = PracticeFeedback()
        feedback.finish(final, result: score)
        #expect(feedback.score == nil)
    }

    @Test("A delayed, octave-shifted contour can match pitch but not onset timing")
    func contourAndTiming() {
        let note = NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 69, fractional_midi: 69.38,
                             note_name: "A4", frequency_hz: 450, target_frequency_hz: 440,
                             pitch_deviation_cents: 38.9, average_confidence: 1)
        let target = [440.0, 450, 460, 450].enumerated().map { index, hz in
            PitchContourPoint(t: Double(index) / 10, f0: hz, c: 0.99)
        }
        let take = target.map { (time: $0.t + 0.3, f0: $0.f0 / 2) }
        let score = PitchScorer.evaluateAttempt(userContour: take, targetNotes: [note], tolerance: .advanced,
                                                referenceContour: target, matchOctaves: true)
        #expect(score.pitchAccuracy == 100)
        #expect(score.averageCentsError == 0)
        #expect(score.timingAccuracy == 0)
        #expect(abs((score.alignmentOffset ?? 0) + 0.3) < 0.001)
        #expect(PitchScorer.evaluateAttempt(userContour: take, targetNotes: [note]).pitchAccuracy == 0)
    }
}