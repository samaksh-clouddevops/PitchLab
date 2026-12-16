import Foundation

public enum PracticeKey {
    public static let offsets = -4...4
    private static let tonics = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]

    public static func name(_ original: String?, steps: Int) -> String? {
        guard steps != 0 else { return original }
        guard let parts = original?.split(separator: " "), parts.count == 2,
              let index = tonics.firstIndex(of: String(parts[0])) else { return nil }
        return "\(tonics[(index + steps % 12 + 12) % 12]) \(parts[1])"
    }

    public static func ratio(_ steps: Int) -> Double { pow(2, Double(steps) / 12) }

    /// Prefer the smallest change that fits both ends. Never use the default profile.
    public static func suggestion(range: VocalRange, profile: UserVocalProfile) -> Int? {
        let low = profile.tessitura.comfortMin.hz, high = profile.tessitura.comfortMax.hz
        guard profile.isCalibrated, low > 0, high > low, range.min_hz > 0,
              range.max_hz >= range.min_hz else { return nil }
        return offsets.filter { steps in
            // Profile and analysis frequencies are stored to the nearest 0.1 Hz.
            let scale = ratio(steps)
            return range.min_hz * scale >= low - 0.1 && range.max_hz * scale <= high + 0.1
        }.min { abs($0) < abs($1) }
    }

    /// Derive everything from the import. A shifted reference must never use the original mix.
    static func transpose(_ song: SongAnalysis, steps: Int, voice: String, backing: String) -> SongAnalysis {
        guard steps != 0 else { return song }
        let scale = ratio(steps)
        func shift(_ note: NoteEvent) -> NoteEvent {
            let midi = note.midi_note + steps
            let name = FrequencyNote.from(hz: 440 * ratio(midi - 69)).noteName
            return NoteEvent(start_time: note.start_time, end_time: note.end_time, duration: note.duration,
                             midi_note: midi, fractional_midi: note.fractional_midi + Double(steps),
                             note_name: name, frequency_hz: note.frequency_hz * scale,
                             target_frequency_hz: note.target_frequency_hz * scale,
                             pitch_deviation_cents: note.pitch_deviation_cents,
                             average_confidence: note.average_confidence, average_rms: note.average_rms)
        }
        let phrases = song.phrases.map {
            PracticePhrase(id: $0.id, section: $0.section, start_time: $0.start_time, end_time: $0.end_time,
                           duration: $0.duration, note_count: $0.note_count, notes: $0.notes.map(shift))
        }
        return SongAnalysis(status: song.status, separation_mode: song.separation_mode, file_hash: song.file_hash,
                            audio_path: song.audio_path, original_mix_path: nil, vocal_stem: voice,
                            instrumental_stem: backing, duration: song.duration, sample_rate: song.sample_rate,
                            estimated_key: name(song.estimated_key, steps: steps), estimated_bpm: song.estimated_bpm,
                            alternate_bpm: song.alternate_bpm, beat_offset_seconds: song.beat_offset_seconds,
                            vocal_range: VocalRange(min_hz: song.vocal_range.min_hz * scale,
                                                    max_hz: song.vocal_range.max_hz * scale),
                            note_count: song.note_count, phrase_count: song.phrase_count,
                            notes: song.notes.map(shift), phrases: phrases,
                            pitch_contour: song.pitch_contour.map { PitchContourPoint(t: $0.t, f0: $0.f0 * scale, c: $0.c) },
                            technique_markers: song.technique_markers)
    }
}

/// Saved with each scored take so a different speed, phrase group or tolerance can't earn a step.
public struct PracticeKeyContext: Codable, Equatable, Sendable {
    public let songID: UUID
    public let phrases: [String]
    public let steps: Int
    /// Nil when the speed changed within a take.
    public let rate: Double?
    public let tolerance: Double
    public let mode: String
    public let matchOctaves: Bool

    public init(songID: UUID, phrases: [String], steps: Int, rate: Double?, tolerance: SkillLevel,
                mode: String, matchOctaves: Bool) {
        self.songID = songID
        self.phrases = phrases
        self.steps = steps
        self.rate = rate
        self.tolerance = tolerance.rawValue
        self.mode = mode
        self.matchOctaves = matchOctaves
    }
}

public struct KeyProgress: Sendable {
    public static let required = 3
    private var context: PracticeKeyContext?
    private var sessionIDs: [String] = []

    public init() {}

    public func count(for current: PracticeKeyContext?) -> Int { current == context ? sessionIDs.count : 0 }

    public mutating func record(_ result: ScoreResult, sessionID: String) {
        guard result.comparison == nil else { return }
        guard result.completedSelection == true, result.feltComfortable != false,
              let current = result.keyContext, current.rate != nil, !current.matchOctaves, !current.phrases.isEmpty,
              result.pitchAccuracy >= 85, result.timingAccuracy >= 80, result.durationAccuracy >= 85,
              !result.noteResults.isEmpty, result.noteResults.allSatisfy({ $0.voicedFrameCount > 0 }) else {
            self = KeyProgress()
            return
        }
        if context != current { sessionIDs.removeAll() }
        context = current
        guard !sessionIDs.contains(sessionID) else { return }
        sessionIDs.append(sessionID)
        if sessionIDs.count > Self.required { sessionIDs.removeFirst() }
    }

    /// Only the takes behind the current suggestion can invalidate it.
    public mutating func markUncomfortable(sessionID: String) {
        if sessionIDs.contains(sessionID) { self = KeyProgress() }
    }

    public func next(for current: PracticeKeyContext?, goal: Int) -> Int? {
        guard let current, count(for: current) == Self.required, current.steps != goal,
              PracticeKey.offsets.contains(goal) else { return nil }
        return current.steps + (goal > current.steps ? 1 : -1)
    }
}