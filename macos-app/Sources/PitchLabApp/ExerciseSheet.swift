import SwiftUI
import PitchLabCore

struct ExerciseSheet: View {
    @StateObject private var player: ExercisePlayer<CorrectiveExercise>
    @Environment(\.dismiss) private var dismiss
    let retest: (CorrectiveExercise) -> Void

    init(exercise: CorrectiveExercise, retest: @escaping (CorrectiveExercise) -> Void) {
        _player = StateObject(wrappedValue: ExercisePlayer(exercise: exercise))
        self.retest = retest
    }

    var body: some View {
        let exercise = player.exercise
        let active = player.start != nil
        let notes = exercise.notes
        let duration = exercise.duration
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(exercise.kind.title) · \(exercise.label)").font(.title2.bold())
                Spacer()
                Text("\(exercise.repetitions.count) of \(CorrectiveExercise.count) done").monospacedDigit()
            }
            Text(notes.map(\.note_name).joined(separator: " → ") + " · \(exercise.speed)% speed · \(Int((60 / exercise.beat).rounded())) BPM")
                .font(.headline)
            Text(exercise.prompt)
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { _ in
                let now = ProcessInfo.processInfo.systemUptime
                let time = player.start.map { min(duration, max(0, now - $0)) } ?? 0
                VStack(alignment: .leading) {
                    PianoRollView(notes: notes, pitchContour: [], liveUserContour: player.contour,
                                  currentTime: time, visibleDuration: duration, viewportStart: 0)
                        .frame(height: 218).allowsHitTesting(false)
                    Text(player.status(at: now, notes: notes)).font(.headline).monospacedDigit()
                }
            }
            Text("Each note: 85% in tune (±\(Int(exercise.level.rawValue))¢) and 80% heard."
                 + (exercise.timing ? " Enter within 90 ms." : "") + " Stop if uncomfortable.")
                .font(.callout).foregroundStyle(.secondary)
            RepetitionList(results: exercise.repetitions)
            if let message = player.message { Text(message).foregroundStyle(.orange) }
            Spacer(minLength: 0)
            HStack {
                if active {
                    Button("Stop") { player.stop() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Hear exercise") { player.begin(practice: false) }
                    if !exercise.complete {
                        Button("Practice exercise") { player.begin(practice: true) }.buttonStyle(.borderedProminent)
                    }
                    if !exercise.repetitions.isEmpty { Button("Retry last") { player.retry() } }
                }
                Spacer()
                Button(exercise.complete ? "Close without retest" : "Return to song") {
                    player.stop()
                    dismiss()
                }
                if exercise.complete {
                    Button("Return to song & retest") {
                        player.stop()
                        retest(exercise)
                        dismiss()
                    }.buttonStyle(.borderedProminent).disabled(active)
                }
            }
        }
        .padding(22).frame(width: 730, height: 576)
        .onDisappear { player.stop() }
    }
}

private struct RepetitionList: View {
    let results: [ExerciseRepetition]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(results.indices, id: \.self) { index in
                let rep = results[index]
                Text("\(index + 1) · \(rep.speed)% speed · \(Int(rep.pitch.rounded()))% in tune · \(Int(rep.coverage.rounded()))% heard — \(rep.cue)")
            }
        }.font(.caption).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}

struct ExerciseReviewView: View {
    let review: ExerciseReview

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Song retest · \(review.label)").bold()
            if let kind = review.kind { Text("Exercise: \(kind.title)") }
            let first = review.before, last = review.after
            if let change = review.pitchChange {
                Text("In tune: \(Int(first.pitchAccuracy.rounded()))% → \(Int(last.pitchAccuracy.rounded()))% (\(String(format: "%+.1f", change)) points)")
            } else {
                Text("Not enough of the note was heard on both takes to compare pitch.")
            }
            Text("Heard: \(Int(first.coverage.rounded()))% → \(Int(last.coverage.rounded()))%")
            if let a = first.firstVoiceOffset, let b = last.firstVoiceOffset {
                Text("Entry in song time: \(Int((a * 1000).rounded())) → \(Int((b * 1000).rounded())) ms (+ late, − early)")
            }
            Text("One before-and-after pair. Repeat to check consistency.").foregroundStyle(.secondary)
            DisclosureGroup("Exercise repetitions") { RepetitionList(results: review.repetitions) }
        }.font(.caption).fixedSize(horizontal: false, vertical: true)
    }
}