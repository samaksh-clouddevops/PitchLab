import Foundation

/// One target in the current practice key. Drill time is always real seconds,
/// separate from song time and the song player's speed.
public struct CorrectiveExercise: Identifiable, Sendable {
    public let id = UUID()
    public let context: PracticeKeyContext
    public let label: String
    public let level: SkillLevel
    public let timing: Bool
    public let groupID: UUID?
    private let before: NotePracticeResult
    private let noteIDs: [String]
    private let pitches: [Double]
    public let kind: ExerciseKind
    private let baselineID: String?
    private var hold: Bool { kind == .hold }
    public private(set) var repetitions: [ExerciseRepetition] = []
    public static let count = 3
    public var complete: Bool { repetitions.count == Self.count }

    public init?(score: ScoreResult, notes: [NoteEvent], baselineID: String? = nil, preferred: ExerciseKind? = nil) {
        let report = score.comparison?.report
        let ordered = notes.sorted { $0.start_time < $1.start_time }
        guard score.completedSelection == true, score.feltComfortable != false,
              let key = score.keyContext, !key.phrases.isEmpty, !key.matchOctaves,
              let rate = key.rate, rate.isFinite, rate > 0,
              key.mode == "Match" || key.mode == "Sing Along",
              let level = SkillLevel(rawValue: key.tolerance),
              let suggested = ExerciseKind.suggested(by: score),
              let targetID = report?.noteID ?? score.lesson?.noteID,
              ordered.map(\.id) == score.noteResults.map(\.id),
              let index = ordered.firstIndex(where: { $0.id == targetID }) else { return nil }
        let target = ordered[index]
        let hz = target.frequency_hz > 0 ? target.frequency_hz : target.target_frequency_hz
        let bounds = 65.0...1050.0
        guard target.average_confidence >= 0.6, target.duration >= 0.2, bounds.contains(hz) else { return nil }
        context = key
        self.level = level
        before = score.noteResults[index]
        noteIDs = score.noteResults.map(\.id)
        label = "Note \(index + 1) · \(target.note_name)"
        groupID = score.comparison?.groupID
        self.baselineID = baselineID
        // Keep a new controlled finding and timing/coverage goals authoritative.
        var selected = suggested
        if let preferred, report == nil, preferred.goal == suggested.goal { selected = preferred }
        if selected == .jump && (index == 0 || !bounds.contains(ordered[index - 1].frequency_hz)) {
            selected = .melody
        }
        kind = selected
        timing = selected == .entry
        if timing || selected == .hold || selected == .oo || selected == .ah {
            pitches = [hz, hz, hz]
        } else if selected == .jump {
            let lead = ordered[index - 1].frequency_hz
            pitches = [lead, hz, lead, hz]
        } else {
            // Keep the singer's tuning rather than rounding the exercise to MIDI.
            let direction = bounds.contains(hz * PracticeKey.ratio(-3)) ? -1 : 1
            pitches = [3, 1, 0, 1, 3].map { hz * PracticeKey.ratio(direction * $0) }
        }
    }

    public var prompt: String {
        if timing { return "Sing ‘da’ as each bar begins. Leave silence between entries." }
        if hold { return "Sustain ‘oo’ gently to the end of each bar. Breathe in the gaps." }
        switch kind {
        case .words: return ["Sing the target word’s vowel on each note.", "Add the consonants on the middle note.", "Sing the whole word on each note."][step]
        case .oo, .ah: return "Hum the first and last notes. Sing ‘\(kind.rawValue)’ on the middle note."
        case .speed: return "Sing the target word on each note as the pattern gets faster."
        default: return step == 0 ? "Hum the pattern gently." : "Connect the notes on ‘oo’."
        }
    }

    private var step: Int { min(repetitions.count, Self.count - 1) }
    public var speed: Int { kind == .speed ? 80 + 10 * step : 80 }
    public var beat: Double { 50 / Double(speed) } // 120 BPM at full speed
    public var notes: [NoteEvent] {
        let spacing = hold ? 3.0 : (timing ? 2.0 : 1.0)
        let length = (hold ? 2.4 : (timing ? 1.1 : 0.9)) * beat
        return pitches.enumerated().map { i, hz in
            let start = (2 + Double(i) * spacing) * beat
            let name = FrequencyNote.from(hz: hz)
            let midi = 69 + 12 * log2(hz / 440)
            return NoteEvent(start_time: start, end_time: start + length, duration: length,
                             midi_note: name.midiNote, fractional_midi: midi, note_name: name.noteName,
                             frequency_hz: hz, target_frequency_hz: hz,
                             pitch_deviation_cents: (midi - Double(name.midiNote)) * 100, average_confidence: 1)
        }
    }
    public var duration: Double { (notes.last?.end_time ?? 0) + 0.25 }

    /// Render only during preview. Both the tones and the roll use the scoring windows.
    public func reference(sampleRate: Double) -> [Float] {
        guard (8000...384000).contains(sampleRate) else { return [] }
        var samples = [Float](repeating: 0, count: Int(ceil(duration * sampleRate)))
        for note in notes {
            let start = Int(ceil(note.start_time * sampleRate))
            for i in start..<Int(note.end_time * sampleRate) {
                let t = Double(i - start) / sampleRate
                let fade = min(1, t / 0.012, (note.duration - t) / 0.025)
                samples[i] = Float(0.18 * fade * sin(2 * .pi * note.frequency_hz * t))
            }
        }
        return samples
    }

    @discardableResult
    public mutating func record(_ contour: [(time: Double, f0: Double)]) -> ExerciseRepetition? {
        guard !complete, let result = ExerciseRepetition(exercise: self, contour: contour) else { return nil }
        repetitions.append(result)
        return result
    }

    public mutating func retryLast() { _ = repetitions.popLast() }

    public func review(_ result: ScoreResult) -> ExerciseReview? {
        guard complete, result.completedSelection == true, result.feltComfortable != false,
              result.keyContext == context, result.comparison?.groupID == groupID,
              result.comparison == nil || result.comparison?.step == .fullSpeed,
              result.noteResults.map(\.id) == noteIDs,
              let after = result.noteResults.first(where: { $0.id == before.id }) else { return nil }
        return ExerciseReview(label: label, before: before, after: after, repetitions: repetitions,
                              kind: kind, baselineID: baselineID)
    }
}