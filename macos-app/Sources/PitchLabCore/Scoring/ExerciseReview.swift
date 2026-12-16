import Foundation

public struct ExerciseRepetition: Codable, Sendable {
    public let speed: Int
    public let pitch: Double
    public let coverage: Double
    public let metGoal: Bool
    public let cue: String

    init?(exercise: CorrectiveExercise, contour: [(time: Double, f0: Double)]) {
        let notes = exercise.notes
        let score = PitchScorer.evaluateAttempt(userContour: contour, targetNotes: notes,
                                               tolerance: exercise.level, fixedWindows: true)
        let results = score.noteResults
        // A silent or cut-short attempt is not a repetition. Inaccurate but
        // sufficiently heard singing still gets feedback and can be retried.
        guard results.allSatisfy({ $0.voicedFrameCount >= 3 && $0.coverage >= 60 }) else { return nil }
        speed = exercise.speed
        pitch = results.map(\.pitchAccuracy).reduce(0, +) / Double(results.count)
        coverage = results.map(\.coverage).reduce(0, +) / Double(results.count)
        var issue: String?
        for (i, result) in results.enumerated() {
            let note = notes[i]
            let name = "Note \(i + 1) · \(result.noteName)"
            if exercise.timing {
                // Include early singing in the preceding rest; clipping it at
                // the bar start would reward a continuous tone as three attacks.
                let earliest = note.start_time - 0.35
                let first = contour.lazy.filter { $0.f0.isFinite && $0.f0 > 0 && $0.time >= earliest && $0.time < note.end_time }.map(\.time).min()
                if let first, abs(first - note.start_time) > 0.09 {
                    issue = "\(name): enter \(first < note.start_time ? "later" : "earlier") (\(Int((abs(first - note.start_time) * 1000).rounded())) ms off)."
                    break
                }
            }
            if result.coverage < 80 {
                issue = "\(name): sustain to the end of the bar."
                break
            }
            if result.pitchAccuracy < 85 {
                let cents = result.averageSignedCents
                let action = abs(cents) <= exercise.level.rawValue ? "steady the pitch" : (cents < 0 ? "aim higher" : "aim lower")
                issue = "\(name): \(action) (\(Int(result.pitchAccuracy))% in tune)."
                break
            }
        }
        metGoal = issue == nil
        cue = issue ?? "Goal met on every note."
    }
}

/// Saved only on the actual song take. A missed note has coverage but no
/// reliable in-tune percentage. Don't interpret missing data as 0% accuracy.
public struct ExerciseReview: Codable, Sendable {
    public let label: String
    public let before: NotePracticeResult
    public let after: NotePracticeResult
    public let repetitions: [ExerciseRepetition]
    /// Older reviews remain displayable, but cannot establish which drill was used.
    public var kind: ExerciseKind? = nil
    public var baselineID: String? = nil

    public var pitchChange: Double? {
        guard [before, after].allSatisfy({ $0.voicedFrameCount >= 3 && $0.coverage >= 60 }) else { return nil }
        return after.pitchAccuracy - before.pitchAccuracy
    }
}