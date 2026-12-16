import SwiftUI
import PitchLabCore

struct LessonExerciseCard: View {
    let fileHash: String
    let context: PracticeKeyContext
    let notes: [NoteEvent]
    let revision: UUID
    let score: ScoreResult?
    let baselineID: String?
    let sing: () -> Void
    let open: (CorrectiveExercise) -> Void

    private struct Request: Equatable {
        let context: PracticeKeyContext
        let revision: UUID
        let baselineID: String?
    }
    @State private var loaded: Request?
    @State private var suggestion: ExerciseRecommendation?
    @State private var failed = false

    var body: some View {
        let request = Request(context: context, revision: revision, baselineID: baselineID)
        let current = loaded == request ? suggestion : nil
        VStack(alignment: .leading, spacing: 7) {
            if let current {
                Text("Recurring difficulty · \(current.label)").bold()
                Text("\(current.difficulty.difficulty) was the focus in \(current.occurrences) of \(current.assessments) recent \(current.guided ? "comparisons" : "takes") at these settings.")
                Text("Try: \(current.exercise.title)").bold()
                if current.retests > 0 {
                    Text("\(current.improvements) of \(current.retests) retests after this exercise showed \(metric(current.exercise)). That doesn’t establish cause.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Based on the repeated difficulty, not on measured exercise results yet.").foregroundStyle(.secondary)
                }
                if score == nil {
                    Text("Sing the phrase first for a fresh comparison.")
                    Button("Sing phrase", action: sing)
                }
            }
            if let score, let original = CorrectiveExercise(score: score, notes: notes, baselineID: baselineID) {
                if let current, let adapted = CorrectiveExercise(score: score, notes: notes, baselineID: baselineID,
                                                                preferred: current.exercise), adapted.kind != original.kind {
                    Button("Practice \(adapted.kind.title) · 3 reps") { open(adapted) }.buttonStyle(.borderedProminent)
                    Button("Use last lesson: \(original.kind.title)") { open(original) }
                } else {
                    Button("Practice \(original.label) · 3 reps") { open(original) }.buttonStyle(.borderedProminent)
                }
            }
            if loaded == request && failed { Text("Couldn’t load recent exercises.").foregroundStyle(.secondary) }
        }
        .font(.caption).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: request) {
            let hash = fileHash, key = context, targets = notes, result = score
            do {
                let summary = try await Task.detached(priority: .utility) {
                    let history = try PracticeSessionStore().recentSessions(limit: 200, fileHash: hash)
                    return ExerciseRecommendation(context: key, notes: targets, newestFirst: history, current: result)
                }.value
                guard !Task.isCancelled else { return }
                suggestion = summary
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                suggestion = nil
                failed = true
            }
            loaded = request
        }
    }

    private func metric(_ kind: ExerciseKind) -> String {
        switch kind {
        case .entry: "at least 50 ms less entry error"
        case .hold: "at least 15 points more coverage"
        default: "at least 10 points more in tune"
        }
    }
}