import Foundation

/// A within-note contrast from a single set of takes, not a diagnosis.
public struct ComparisonReport: Codable, Sendable {
    public enum Focus: String, Codable, Sendable {
        case vowel, words, speed, timing, melody, unclear
    }

    public let focus: Focus
    public let noteID: String
    public let noteLabel: String
    public let evidence: String
    public let exercise: String
    public let goal: String
    public var vowel: String? = nil

    /// Called only after all five stages have a usable reading at each supplied index.
    static func make(takes: [[NotePracticeResult]], indices: [Int], tolerance: Double) -> Self? {
        struct Candidate {
            let priority: Int
            let difference: Double
            let report: ComparisonReport
        }
        let candidates = indices.map { index -> Candidate in
            let notes = takes.map { $0[index] }
            let hum = notes[0], oo = notes[1], ah = notes[2], words = notes[3], full = notes[4]
            let percentages = zip(ComparisonStep.allCases, notes).map { step, note in
                "\(step.title) \(Int(note.pitchAccuracy.rounded()))%"
            }.joined(separator: " · ")
            func candidate(_ focus: Focus, _ priority: Int, _ difference: Double,
                           _ observation: String, _ exercise: String, goal: String? = nil, vowel: String? = nil) -> Candidate {
                let report = ComparisonReport(focus: focus, noteID: hum.id,
                    noteLabel: "Note \(index + 1) · \(hum.noteName)",
                    evidence: "\(observation)\nIn tune: \(percentages).",
                    exercise: exercise,
                    goal: goal ?? "Aim for at least 80% in tune (±\(Int(tolerance))¢) on this note in three comfortable tries.",
                    vowel: vowel)
                return Candidate(priority: priority, difference: difference, report: report)
            }

            // Require a clear control, a weak test and a gap of at least 20 percentage points.
            func drop(_ control: Double, _ test: Double) -> Bool {
                control >= 80 && test <= 65 && control - test >= 20
            }
            let weakerVowel = min(oo.pitchAccuracy, ah.pitchAccuracy)
            let baseline = min(hum.pitchAccuracy, weakerVowel)
            if drop(baseline, words.pitchAccuracy) {
                return candidate(.words, 3, baseline - words.pitchAccuracy,
                    "Pitch matched less often with words than on the hum and both vowels at 80% speed.",
                    "Sing the word’s vowel alone, add its consonants, then reconnect the previous note at 80%.")
            }
            if drop(hum.pitchAccuracy, weakerVowel) {
                let vowel = oo.pitchAccuracy <= ah.pitchAccuracy ? "oo" : "ah"
                return candidate(.vowel, 3, hum.pitchAccuracy - weakerVowel,
                    "Pitch matched less often on the ‘\(vowel)’ step than on the hum.",
                    "Alternate a gentle hum and ‘\(vowel)’ on this note twice, then reconnect it to the melody.", vowel: vowel)
            }
            if drop(words.pitchAccuracy, full.pitchAccuracy) {
                return candidate(.speed, 3, words.pitchAccuracy - full.pitchAccuracy,
                    "The words matched pitch less often at full speed than at 80%.",
                    "Sing the words at 80%, then try 90% before returning to full speed.")
            }
            // Offsets are measured before alignment and expressed in song seconds.
            if min(words.pitchAccuracy, full.pitchAccuracy) >= 80,
               let slow = words.firstVoiceOffset, let fast = full.firstVoiceOffset,
               abs(slow / ComparisonStep.words.rate) <= 0.09, abs(fast) >= 0.16 {
                return candidate(.timing, 2, abs(fast),
                    "The first pitch was within 90 ms at 80% speed but about \(Int((abs(fast) * 1000).rounded())) ms \(fast > 0 ? "late" : "early") at full speed.",
                    "Tap the entry at 90% twice, then speak and sing the word on the beat.",
                    goal: "Aim to enter within 90 ms at full speed on three comfortable tries.")
            }
            if hum.pitchAccuracy < 65 && max(oo.pitchAccuracy, ah.pitchAccuracy, words.pitchAccuracy) < 65 {
                return candidate(.melody, 1, 100 - hum.pitchAccuracy,
                    "The note was difficult even in the slower hum and vowel steps.",
                    "Listen to the target, hum it in a comfortable key, then reconnect it to the melody slowly.")
            }
            return candidate(.unclear, 0, 100 - full.pitchAccuracy,
                "No clear difference to attribute to one step on the shared notes.",
                "Repeat the phrase after a rest. Check whether the same note changes again.")
        }
        return candidates.max { ($0.priority, $0.difference) < ($1.priority, $1.difference) }?.report
    }
}