import Foundation

/// One priority per take. The observations describe captured pitch, not vocal anatomy.
public struct TakeLesson: Codable, Sendable {
    public let skill: String
    public let noteID: String?
    public let exercise: String
    public let goal: String
    public enum Pattern: String, Codable, Sendable { case entry, hold, jump }
    public var pattern: Pattern? = nil

    static func recommend(notes: [NoteEvent], results: [NotePracticeResult], timing: Double,
                          tolerance: SkillLevel) -> (feedback: String, lesson: TakeLesson?) {
        guard results.reduce(0, { $0 + $1.voicedFrameCount }) >= 3 else {
            return ("Too little voice to judge. Check the microphone and try singing the whole phrase.", nil)
        }
        func focus(_ i: Int, _ skill: String, _ evidence: String, _ exercise: String,
                   _ goal: String, pattern: Pattern? = nil) -> (String, TakeLesson) {
            let note = notes[i]
            return ("Note \(i + 1) (\(note.note_name)) \(evidence)",
                    TakeLesson(skill: skill, noteID: note.id, exercise: exercise, goal: goal, pattern: pattern))
        }
        let coverageGoal = "Get at least 80% of this note heard on two tries."
        if let i = results.firstIndex(where: { $0.voicedFrameCount < 2 }) {
            let evidence = results[i].voicedFrameCount == 0 ? "wasn’t heard." : "was barely heard."
            return focus(i, "Finding the note", evidence,
                         "Check the mic, play this note, then hum along at 80% speed. Repeat with the word.", coverageGoal)
        }
        if let i = results.indices.min(by: { results[$0].pitchAccuracy < results[$1].pitchAccuracy }),
           results[i].pitchAccuracy < 80 {
            let note = results[i]
            let cents = note.averageSignedCents
            let goal = "Get at least 80% in tune (±\(Int(tolerance.rawValue))¢) on this note twice."
            if abs(cents) <= tolerance.rawValue {
                return focus(i, "Following the pitch curve", "matched the pitch curve \(Int(note.pitchAccuracy))% of the time heard.",
                             "At 65%, hum the singer’s pitch movement twice. Sing the same shape on the word, keeping any slides.", goal)
            }
            if abs(cents) >= 1100 {
                let direction = cents > 0 ? "above" : "below"
                return focus(i, "Pitch range", "averaged \(Int(abs(cents).rounded()))¢ \(direction) the recording.",
                             "Replay the note and hum in a comfortable octave. If you want a different octave, enable octave matching in Settings. Don’t force the original pitch.", goal)
            }
            let direction = cents > 0 ? "sharp. Aim lower." : "flat. Aim higher."
            let evidence = "averaged \(Int(abs(cents).rounded()))¢ \(direction)"
            if i > 0, results[i - 1].pitchAccuracy >= 80, results[i - 1].coverage >= 60,
               notes[i].start_time - notes[i - 1].end_time <= 0.5,
               abs(notes[i].midi_note - notes[i - 1].midi_note) >= 3 {
                let pair = "\(notes[i - 1].note_name) → \(note.noteName)"
                return focus(i, "Landing a jump", evidence,
                             "Hum \(pair) at 65%, pausing to hear the second pitch first. Connect the two on ‘oo’, then sing the words.", goal, pattern: .jump)
            }
            return focus(i, "Pitch matching", evidence,
                         "Replay the note. Hum it, sing the word’s vowel alone, then add the consonants. Compare this note’s in-tune percentage on each try.", goal)
        }

        if let i = results.indices.max(by: { abs(results[$0].firstVoiceOffset ?? 0) < abs(results[$1].firstVoiceOffset ?? 0) }),
           let delta = results[i].firstVoiceOffset, abs(delta) > 0.09 {
            let direction = delta > 0 ? "late" : "early"
            return focus(i, "Entrance timing", "was first heard about \(Int((abs(delta) * 1000).rounded())) ms \(direction) in song time.",
                         "Tap the entry twice in Listen at 80%, then sing ‘da’ on the tap. If every entry is offset, check microphone timing.",
                         "Get the first detected pitch within 90 ms of the target in song time twice.", pattern: .entry)
        }
        if let i = results.firstIndex(where: { $0.coverage < 60 }) {
            return focus(i, "Sustaining the note", "was heard for \(Int(results[i].coverage))% of its duration.",
                         "Trace the bar with a finger. Hum gently from start to end, then repeat on the vowel. Stop if uncomfortable.", coverageGoal, pattern: .hold)
        }
        if timing < 80 {
            return ("The note timing differed from the recording.",
                    TakeLesson(skill: "Rhythm", noteID: nil, exercise: "Tap each note change at 80%, then sing the rhythm on ‘da’ before restoring the words.",
                               goal: "Reach 80% timing twice."))
        }
        return ("Good match. Try singing without the guide.",
                TakeLesson(skill: "Independent singing", noteID: nil, exercise: "Repeat in Sing Along, then connect the next phrase.",
                           goal: "Aim for 80% pitch, timing and coverage at full speed."))
    }
}