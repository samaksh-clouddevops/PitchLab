import Foundation

/// A fixed, three-second exercise derived from actual notes in a reviewed phrase.
public struct TechniqueDrill: Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case steady = "Steady vowel", swell = "Build and fade"
        case landing = "Interval landing", legato = "Connected notes"
    }

    public let id = UUID()
    public let kind: Kind
    public let level: SkillLevel
    public let notes: [NoteEvent]
    public let reason: String?
    public let recurring: Bool
    let historyKey: String
    let phraseIndex: Int
    let sourceIDs: [String]
    let baselineID: String?
    public let beat = 0.6
    public let duration = 4.45
    public private(set) var repetitions: [TechniqueMeasurement] = []
    public var complete: Bool { repetitions.count == 3 }

    public var nextCue: String? {
        guard let result = repetitions.last else { return nil }
        if result.gapMS != nil { return "Pitch dropped out. Check the mic and try one connected vowel." }
        if result.coverage < 80 { return "Start with the bar and carry the sound gently to its end." }
        if kind == .landing {
            guard let entry = result.landingCents else { return "Listen for the change and start the second note with its bar." }
            if abs(entry) > level.rawValue { return entry < 0 ? "Aim a little higher on the second pitch." : "Aim a little lower on the second pitch." }
        }
        if let drift = result.driftCents, abs(drift) >= 30 {
            return drift < 0 ? "Your pitch fell. Keep the starting pitch in mind as you finish." : "Your pitch rose. Keep the starting pitch in mind as you finish."
        }
        if let rise = result.riseDB, let fall = result.fallDB {
            if rise < 3 { return "Try a softer start so the middle stands out without pushing." }
            if fall > -3 { return "Ease back after the middle while keeping the vowel clear." }
        }
        if result.pitch < 85 { return "Hear the demo again, then hum the pitches gently before adding the vowel." }
        return nil
    }

    public var prompt: String {
        switch kind {
        case .steady: "Hold ‘oo’ gently for three seconds. Notice any natural vibrato; don't force it."
        case .swell: "Start softly, grow to the middle, then ease back. Keep pitch and mic distance steady."
        case .landing: "Hum the first pitch, then land directly on the second as its bar starts."
        case .legato: "Connect both pitches on one ‘oo’ without restarting the vowel."
        }
    }

    public static func options(phrase: PracticePhrase, review: PerformanceExpression.Phrase,
                               previous: PerformanceExpression.Phrase?, context: PracticeKeyContext,
                               profile: UserVocalProfile, baselineID: String? = nil) -> [Self] {
        guard context.mode == "Performance", context.phrases.indices.contains(review.id),
              context.phrases[review.id] == phrase.id, let level = SkillLevel(rawValue: context.tolerance) else { return [] }
        func eligible(_ n: NoteEvent) -> Bool {
            let hz = n.frequency_hz
            guard (65...1050).contains(hz), n.average_confidence >= 0.6, n.duration >= 0.15 else { return false }
            return !profile.isCalibrated || (hz >= profile.tessitura.comfortMin.hz - 0.1 &&
                                             hz <= profile.tessitura.comfortMax.hz + 0.1)
        }
        let ordered = phrase.notes.sorted { $0.start_time < $1.start_time }
        guard let longest = ordered.filter(eligible).max(by: { $0.duration < $1.duration }) else { return [] }
        let prior = previous?.id == review.id ? previous : nil
        var options: [Self] = []
        func add(_ kind: Kind, _ targets: [NoteEvent], _ reason: String? = nil, recurring: Bool = false) {
            guard !options.contains(where: { $0.kind == kind }) else { return }
            let notes = targets.enumerated().map { index, source in
                let length = 3 / Double(targets.count), start = 1.2 + length * Double(index)
                return NoteEvent(start_time: start, end_time: start + length, duration: length,
                    midi_note: source.midi_note, fractional_midi: source.fractional_midi, note_name: source.note_name,
                    frequency_hz: source.frequency_hz, target_frequency_hz: source.frequency_hz,
                    pitch_deviation_cents: source.pitch_deviation_cents, average_confidence: source.average_confidence)
            }
            let ids = targets.map { "\($0.id):\($0.frequency_hz)" }.joined(separator: ",")
            let key = "v1|\(context.songID)|\(context.steps)|\(context.tolerance)|\(kind.rawValue)|\(phrase.id)|\(ids)"
            options.append(Self(kind: kind, level: level, notes: notes, reason: reason, recurring: recurring,
                                historyKey: key, phraseIndex: review.id, sourceIDs: targets.map(\.id), baselineID: baselineID))
        }
        // Prefer the same finding at the same occurrence on two comparable takes.
        for repeated in [true, false] {
            for observation in review.notes {
                guard let i = ordered.firstIndex(where: { $0.id == observation.id }), eligible(ordered[i]) else { continue }
                let note = ordered[i], old = prior?.notes.first { $0.id == observation.id }
                if let drift = observation.driftCents, abs(drift) >= 30 {
                    let last = old?.driftCents ?? 0
                    if !repeated || (abs(last) >= 30 && last.sign == drift.sign) {
                        add(.steady, [note], "Pitch center moved \(drift > 0 ? "up" : "down") relative to the reference.", recurring: repeated)
                    }
                }
                if observation.gap != nil, !repeated || old?.gap != nil {
                    add(.steady, [note], "Pitch tracking broke during this hold. Listen for a gap or a dropout.", recurring: repeated)
                }
                if let entry = observation.entry, i > 0, eligible(ordered[i - 1]),
                   !repeated || old?.entry?.overshot == entry.overshot {
                    add(.landing, [ordered[i - 1], note], entry.overshot ? "The jump went past the target." : "The jump fell short.", recurring: repeated)
                }
            }
            if let cue = review.dynamics?.suggestion, !repeated || prior?.dynamics?.suggestion == cue {
                add(.swell, [longest], "The phrase's volume shape differed from the reference.", recurring: repeated)
            }
        }
        add(.steady, [longest])
        add(.swell, [longest])
        for (a, b) in zip(ordered, ordered.dropFirst()) where eligible(a) && eligible(b) && a.midi_note != b.midi_note {
            if abs(a.midi_note - b.midi_note) >= 2 { add(.landing, [a, b]) }
            if (0...0.12).contains(b.start_time - a.end_time) { add(.legato, [a, b]) }
        }
        return options
    }

    /// Keep phase continuous across a connected pair. Preview is never mixed into practice.
    public func reference(sampleRate: Double) -> [Float] {
        guard (8000...384000).contains(sampleRate) else { return [] }
        var pcm = [Float](repeating: 0, count: Int(ceil(duration * sampleRate)))
        var phase = 0.0
        for note in notes {
            for i in Int(ceil(note.start_time * sampleRate))..<Int(ceil(note.end_time * sampleRate)) {
                let t = Double(i) / sampleRate - 1.2
                let fade = min(1, t / 0.012, (3 - t) / 0.025)
                let gain = kind == .swell ? 1 - 0.4 * abs(t - 1.5) : 1
                pcm[i] = Float(0.18 * gain * fade * sin(phase))
                phase += 2 * .pi * note.frequency_hz / sampleRate
            }
        }
        return pcm
    }

    public mutating func record(_ frames: [TechniqueFrame]) -> Bool {
        guard !complete, let result = TechniqueMeasurement(drill: self, frames: frames) else { return false }
        repetitions.append(result)
        return true
    }

    public mutating func retryLast() { _ = repetitions.popLast() }
}