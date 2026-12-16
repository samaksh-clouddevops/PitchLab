import Foundation

/// Stable identifiers for the actual player prompts, independent of localized lesson text.
public enum ExerciseKind: String, Codable, Sendable {
    case melody, jump, entry, hold, words, oo, ah, speed

    public var title: String {
        switch self {
        case .melody: "Hum and connect"
        case .jump: "Land the interval"
        case .entry: "Timed ‘da’ entries"
        case .hold: "Sustained ‘oo’"
        case .words: "Vowel to word"
        case .oo: "Hum to ‘oo’"
        case .ah: "Hum to ‘ah’"
        case .speed: "Words at 80%, 90%, 100%"
        }
    }

    public var difficulty: String {
        switch self {
        case .melody: "Pitch matching"
        case .jump: "Landing a jump"
        case .entry: "Entrance timing"
        case .hold: "Sustaining a note"
        case .words: "Pitch with lyrics"
        case .oo: "Pitch on ‘oo’"
        case .ah: "Pitch on ‘ah’"
        case .speed: "Pitch at full speed"
        }
    }

    enum Goal { case pitch, timing, coverage }
    var goal: Goal {
        switch self {
        case .entry: .timing
        case .hold: .coverage
        default: .pitch
        }
    }

    static func suggested(by score: ScoreResult) -> Self? {
        if let comparison = score.comparison {
            guard let report = comparison.report, comparison.step == .fullSpeed else { return nil }
            switch report.focus {
            case .unclear: return nil
            case .words: return .words
            case .speed: return .speed
            case .melody: return .melody
            case .timing: return .entry
            case .vowel:
                // Older reports do not say which vowel in a machine-readable field.
                switch report.vowel {
                case "ah": return .ah
                case "oo": return .oo
                default: return nil
                }
            }
        }
        guard score.lesson?.noteID != nil else { return nil }
        switch score.lesson?.pattern {
        case .entry: return .entry
        case .hold: return .hold
        case .jump: return .jump
        case nil: return .melody
        }
    }
}