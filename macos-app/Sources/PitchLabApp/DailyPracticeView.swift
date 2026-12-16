import SwiftUI
import PitchLabCore

struct DailyPracticeView: View {
    let song: SongAnalysis
    let songID: UUID
    let steps: Int
    let mode: String
    let level: SkillLevel
    let revision: UUID
    let preview: (NoteEvent) -> Void
    let practice: (DailyPracticePlan.Session, CorrectiveExercise?) -> Void
    let rateComfort: (Bool, PracticeSession) -> Void

    private struct Request: Equatable, Sendable {
        let hash: String
        let songID: UUID
        let steps: Int
        let mode: String
        let level: SkillLevel
        let revision: UUID
        let clock: UUID
    }
    @State private var clock = UUID()
    @State private var loaded: Request?
    @State private var plan: DailyPracticePlan?

    var body: some View {
        let request = Request(hash: song.file_hash, songID: songID, steps: steps, mode: mode,
                              level: level, revision: revision, clock: clock)
        VStack(alignment: .leading, spacing: 10) {
            Label("Today's practice", systemImage: "calendar").font(.headline)
            if loaded != request {
                ProgressView("Checking recent takes…")
            } else if let plan {
                switch plan {
                case .noTargets:
                    Text("No reliable phrase targets in this recording. Try a different song.")
                case .rest:
                    Text("Rest for now. You marked practice in this key uncomfortable. Don't push through discomfort. When ready, choose a comfortable key.")
                case .waiting(let days):
                    Text(days == 1 ? "Next review tomorrow." : "Next review in \(days) days.").bold()
                    Text("No phrases are due at these settings. You can still listen or use Lesson.")
                case .session(let session):
                    sessionView(session)
                }
            } else {
                Text("Couldn't read practice history.")
                Button("Try again") { clock = UUID() }
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clock = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in clock = UUID() }
        .task(id: request) {
            let phrases = song.phrases
            do {
                let result = try await Task.detached(priority: .utility) {
                    let history = try PracticeSessionStore().recentSessions(limit: 200, fileHash: request.hash)
                    return DailyPracticePlan(fileHash: request.hash, songID: request.songID, phrases: phrases,
                                             steps: request.steps, mode: request.mode, level: request.level,
                                             newestFirst: history)
                }.value
                guard !Task.isCancelled else { return }
                plan = result
            } catch {
                guard !Task.isCancelled else { return }
                plan = nil
            }
            loaded = request
        }
    }

    @ViewBuilder private func sessionView(_ session: DailyPracticePlan.Session) -> some View {
        let speed = Int((session.rate * 100).rounded())
        Text("Phrase \(session.number) · \(mode) · \(speed)% speed").bold()
        if let days = session.daysSince, let prior = session.previousRate {
            let elapsed = days == 1 ? "yesterday" : "\(days) days ago"
            Text("Last practiced \(elapsed) at \(Int((prior * 100).rounded()))%.")
                .font(.caption).foregroundStyle(.secondary)
            if session.rate > prior {
                Text("You met the goal at that speed. Try one step faster if it feels easy.")
            } else if session.rate < prior {
                Text("Pitch or coverage fell short last time. Try one step slower.")
            }
        } else {
            Text("New in recent history · start slowly.").font(.caption)
        }
        Text("Goal: two comfortable takes with ≥85% in tune, ≥80% coverage and every note heard.")
        ProgressView(value: Double(min(2, session.successes)), total: 2)
        Text("\(session.successes) met goal · \(session.takes.count) matching takes today").font(.caption)
        if let take = session.takes.first {
            let result = take.result
            Text("Last: \(Int(result.pitchAccuracy))% in tune · \(Int(result.durationAccuracy))% heard").bold()
            if let review = result.exerciseReview { ExerciseReviewView(review: review) }
        }
        Divider()
        switch session.stage {
        case .finished:
            Label("Goal met. Rest and come back for a later review.", systemImage: "checkmark.circle")
        case .takeBreak:
            Text("Four takes today. Stop here and give your voice a break. Review the results in Progress.")
        case .checkComfort:
            if let take = session.takes.first {
                Text("Pause and breathe. How did that last take feel?").bold()
                HStack {
                    Button("Comfortable") { rateComfort(true, take) }
                    Button("Not comfortable") { rateComfort(false, take) }
                }
                Text("You can also stop here without rating it.").font(.caption)
            }
        case .sing:
            practiceActions(session, speed: speed)
        }
    }

    @ViewBuilder private func practiceActions(_ session: DailyPracticePlan.Session, speed: Int) -> some View {
        if session.takes.isEmpty {
            Text("Warm up · about 2 min").bold()
            if let note = session.warmup {
                Text("You've matched \(note.note_name) in comfortable takes. Listen, then hum gently and rest between tries.")
                Button("Hear \(note.note_name)") { preview(note) }
            } else {
                Text("Hum gently on an easy pitch of your choice. There isn't enough comfort history to suggest a note yet.")
            }
        }
        if let advice = session.recommendation {
            Text("\(advice.difficulty.difficulty) · \(advice.label)").bold()
            Text("Focus in \(advice.occurrences) of \(advice.assessments) recent \(advice.guided ? "comparisons" : "takes").")
        }
        if let exercise = session.exercise {
            Text("Optional drill · \(exercise.label)").bold()
            Text("Do three repetitions, then return to the song to retest.")
            Button(exercise.kind.title) { practice(session, exercise) }.buttonStyle(.borderedProminent)
        } else if let last = session.takes.first {
            Text(last.result.feedback)
        }
        Button("Sing phrase \(session.number) at \(speed)%") { practice(session, nil) }
            .buttonStyle(.borderedProminent)
        Text("Allow up to 15 minutes including rests. Stop sooner if tired or uncomfortable. Your key stays the same.")
            .font(.caption).foregroundStyle(.secondary)
    }
}