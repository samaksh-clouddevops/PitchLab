import Foundation

/// Measurements in song time relative to the continuous reference, not a quantized tone.
public struct RangeEvidence: Codable, Sendable {
    public let midi: Int
    public let duration: Double
    public let rising: Bool
    public let longestMatch: Double
    public let below: Int
    public let above: Int
}

public struct RangeProgress: Sendable {
    public enum Focus: String, Sendable {
        case hold = "Short hold", rising = "Uneven ascent", uneven = "Pitch varies"
        case flat = "Often flat", sharp = "Often sharp", repeatNote = "Inconsistent match"
    }

    public struct Note: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public let takes: Int
        public let matches: Int
        public let comfortableMatches: Int
        public let consistent: Bool
        public let confirmed: Bool
        public let newlyConfirmed: Bool
        public let focus: Focus?

        public var exercise: String? {
            switch focus {
            case .hold: "You reached \(name) but didn't hold it in tune. Hum it for half the written hold, rest, then try the full hold twice."
            case .rising: "Pitch moved above and below \(name) on the way up. Listen to the preceding note and \(name), hum the pair slowly three times, then add the words."
            case .uneven: "Listen to \(name), hum along twice following the curve, then repeat once without the guide."
            case .flat: "You often landed below \(name). Play it, slide gently up to match it, then start directly on the note twice."
            case .sharp: "You often landed above \(name). Play it, hum down gently to match, then start directly on the note twice."
            case .repeatNote: "Replay \(name) and the note before it. Check the microphone, then sing the pair slowly twice."
            case nil: nil
            }
        }
    }

    private struct Attempt {
        let matched: Bool
        let comfort: Bool?
        let problems: Set<Focus>
    }

    public let notes: [Note]

    /// Input is newest first. Pool the same sounding target across keys and songs,
    /// but only at the selected speed and pitch tolerance. One vote per take and pitch.
    public init(newestFirst scores: [ScoreResult], rate: Double, level: SkillLevel) {
        var history: [Int: [Attempt]] = [:]
        for score in scores {
            guard score.comparison == nil, score.completedSelection == true, let key = score.keyContext,
                  key.rate == rate, key.tolerance == level.rawValue, !key.matchOctaves else { continue }
            var problems: [Int: Set<Focus>] = [:]
            for note in score.noteResults {
                guard let evidence = note.rangeEvidence, (0...127).contains(evidence.midi),
                      (history[evidence.midi]?.count ?? 0) < 10 else { continue }
                let midi = evidence.midi
                if problems[midi] == nil { problems[midi] = [] }
                let frames = note.voicedFrameCount
                let sustained = evidence.duration < 0.6 || evidence.longestMatch >= evidence.duration * 0.6
                if frames >= 3 && note.pitchAccuracy >= 85 && note.coverage >= 85 && sustained { continue }
                let issue: Focus
                if frames < 3 {
                    issue = .repeatNote
                } else if evidence.below * 5 >= frames && evidence.above * 5 >= frames && note.coverage >= 70 {
                    issue = evidence.rising ? .rising : .uneven
                } else if !sustained && evidence.longestMatch >= 0.12 && note.pitchAccuracy >= 65 {
                    issue = .hold
                } else if max(evidence.below, evidence.above) * 2 > frames {
                    issue = evidence.below > evidence.above ? .flat : .sharp
                } else {
                    issue = .repeatNote
                }
                problems[midi, default: []].insert(issue)
            }
            for (midi, issues) in problems {
                history[midi, default: []].append(Attempt(matched: issues.isEmpty, comfort: score.feltComfortable, problems: issues))
            }
        }
        notes = history.keys.sorted().map { midi in
            let all = history[midi] ?? []
            let recent = all.prefix(5)
            let matches = recent.filter(\.matched).count
            let comfortable = recent.filter { $0.matched && $0.comfort == true }.count
            let consistent = recent.count >= 3 && matches * 5 >= recent.count * 4
            let confirmed = consistent && comfortable >= 2 && !recent.contains { $0.comfort == false }
            let prior = all.dropFirst(5)
            // Require an observed change, not simply a newly attempted or newly rated pitch.
            let improved = confirmed && prior.count == 5 && prior.filter(\.matched).count <= 2
                && prior.filter { $0.comfort != nil }.count >= 2
            let priorities: [Focus] = [.rising, .hold, .uneven, .flat, .sharp, .repeatNote]
            let focus = recent.count < 3 ? nil : priorities.first { issue in
                recent.filter { $0.problems.contains(issue) }.count >= 2
            }
            let name = FrequencyNote.from(hz: 440 * PracticeKey.ratio(midi - 69)).noteName
            return Note(id: midi, name: name, takes: recent.count, matches: matches,
                        comfortableMatches: comfortable, consistent: consistent, confirmed: confirmed,
                        newlyConfirmed: improved, focus: focus)
        }
    }

    public func priority(in targets: Set<Int>? = nil) -> Note? {
        notes.filter { $0.focus != nil && (targets?.contains($0.id) ?? true) }.min {
            let difference = $0.matches * $1.takes - $1.matches * $0.takes
            return difference == 0 ? $0.id > $1.id : difference < 0
        }
    }
}