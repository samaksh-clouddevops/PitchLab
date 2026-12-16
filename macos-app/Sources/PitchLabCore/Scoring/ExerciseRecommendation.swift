import Foundation

/// A repeated coaching priority, not a diagnosis. Guided comparisons and
/// ordinary lessons have different controls and never share a denominator.
public struct ExerciseRecommendation: Sendable {
    public let label: String
    public let noteID: String
    public let difficulty: ExerciseKind
    public let guided: Bool
    public let occurrences: Int
    public let assessments: Int
    public let exercise: ExerciseKind
    public let improvements: Int
    public let retests: Int

    private struct Focus: Equatable {
        let id: String
        let kind: ExerciseKind
    }

    public init?(context: PracticeKeyContext, notes: [NoteEvent], newestFirst: [PracticeSession],
                 current: ScoreResult? = nil) {
        guard let rate = context.rate, rate > 0, rate.isFinite, !context.matchOctaves,
              !context.phrases.isEmpty, context.mode == "Match" || context.mode == "Sing Along" else { return nil }
        let ordered = notes.sorted { $0.start_time < $1.start_time }
        let ids = ordered.map(\.id)
        guard !ids.isEmpty, Set(ids).count == ids.count else { return nil }
        func eligible(_ score: ScoreResult) -> Bool {
            score.completedSelection == true && score.isLoopPass != true && score.feltComfortable != false &&
            score.keyContext == context && score.noteResults.map(\.id) == ids
        }
        func focus(_ score: ScoreResult) -> Focus? {
            guard let kind = ExerciseKind.suggested(by: score),
                  let id = score.comparison?.report?.noteID ?? score.lesson?.noteID,
                  let result = score.noteResults.first(where: { $0.id == id }),
                  result.voicedFrameCount >= 3, result.coverage >= (kind == .hold ? 30 : 60) else { return nil }
            return Focus(id: id, kind: kind)
        }
        let live = current.flatMap(focus)
        if let current, !eligible(current) || live == nil { return nil }
        var seen = Set<String>()
        let sessions = newestFirst.filter { seen.insert($0.id).inserted && eligible($0.result) }
        var groups = Set<UUID>()
        var comparisons: [Focus?] = [], ordinary: [Focus?] = []
        for session in sessions {
            let score = session.result
            guard score.exerciseReview == nil else { continue }
            if let comparison = score.comparison {
                guard comparisons.count < 5, comparison.step == .fullSpeed, comparison.report != nil,
                      groups.insert(comparison.groupID).inserted else { continue }
                comparisons.append(focus(score)) // An unclear report is not a hit.
            } else if ordinary.count < 5, score.noteResults.contains(where: { $0.voicedFrameCount >= 3 }) {
                ordinary.append(focus(score)) // Successful takes also age out old issues.
            }
        }

        // Require a strict majority, including at least one of the last two.
        // Prefer a controlled contrast to a generic pitch lesson on the same note.
        for (controlled, window) in [(true, comparisons), (false, ordinary)] where window.count >= 3 {
            for candidate in window.prefix(2).compactMap({ $0 }) {
                let hits = window.filter { $0 == candidate }.count
                guard hits * 2 > window.count, let index = ids.firstIndex(of: candidate.id),
                      ordered[index].duration >= 0.2, ordered[index].average_confidence >= 0.6 else { continue }
                if let live {
                    guard live.id == candidate.id, live.kind.goal == candidate.kind.goal else { continue }
                    if current?.comparison != nil && (!controlled || live != candidate) { continue }
                }
                let outcomes = Self.outcomes(sessions, index: index, goal: candidate.kind.goal, rate: rate)
                let preferred = current?.comparison != nil ? candidate.kind : outcomes.preferred ?? candidate.kind
                let changes = outcomes.byKind[preferred] ?? []
                label = "Note \(index + 1) · \(ordered[index].note_name)"
                noteID = candidate.id
                difficulty = candidate.kind
                guided = controlled
                occurrences = hits
                assessments = window.count
                exercise = preferred
                improvements = changes.filter { $0 }.count
                retests = changes.count
                return
            }
        }
        return nil
    }

    private struct Outcomes {
        var byKind: [ExerciseKind: [Bool]] = [:]
        var preferred: ExerciseKind? {
            // At most five pairs: two independent improvements and a strict
            // majority. Don't break an equal record by dictionary iteration order.
            let successes = byKind.mapValues { $0.filter { $0 }.count }
            let qualified = successes.filter { kind, hits in
                hits >= 2 && hits * 2 > (byKind[kind]?.count ?? 0)
            }
            let best = qualified.filter { $0.value == qualified.values.max() }
            return best.count == 1 ? best.first?.key : nil
        }
    }

    private static func outcomes(_ sessions: [PracticeSession], index: Int, goal: ExerciseKind.Goal,
                                 rate: Double) -> Outcomes {
        let baselines = Dictionary(uniqueKeysWithValues: sessions.filter { $0.result.exerciseReview == nil }.map { ($0.id, $0) })
        var used = Set<String>(), result = Outcomes()
        for session in sessions {
            let score = session.result
            guard let review = score.exerciseReview, let kind = review.kind, kind.goal == goal,
                  review.repetitions.count == CorrectiveExercise.count,
                  let id = review.baselineID, let baseline = baselines[id], baseline.createdAt <= session.createdAt,
                  baseline.result.comparison?.groupID == score.comparison?.groupID,
                  score.comparison == nil || (score.comparison?.step == .fullSpeed && baseline.result.comparison?.step == .fullSpeed),
                  review.before.id == baseline.result.noteResults[index].id, review.after.id == score.noteResults[index].id,
                  let improved = review.improved(for: goal, rate: rate),
                  used.insert(score.comparison?.groupID.uuidString ?? id).inserted else { continue }
            result.byKind[kind, default: []].append(improved)
            if used.count == 5 { break }
        }
        return result
    }
}

private extension ExerciseReview {
    func improved(for goal: ExerciseKind.Goal, rate: Double) -> Bool? {
        guard before.voicedFrameCount >= 3, after.voicedFrameCount >= 3 else { return nil }
        switch goal {
        case .pitch: return pitchChange.map { $0 >= 10 }
        case .timing:
            guard pitchChange != nil, let a = before.firstVoiceOffset, let b = after.firstVoiceOffset else { return nil }
            return (abs(a) - abs(b)) / rate >= 0.05
        case .coverage:
            guard min(before.coverage, after.coverage) >= 30 else { return nil }
            return after.coverage - before.coverage >= 15
        }
    }
}