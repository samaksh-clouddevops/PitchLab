import SwiftUI
import PitchLabCore

struct VocalCoachView: View {
    let revision: UUID
    let prepare: (VocalCoachReport.Plan) -> Void
    @State private var summary: VocalCoachReport?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Vocal Coach", systemImage: "chart.line.uptrend.xyaxis").font(.title2.bold())
            if let summary {
                Text("\(summary.practiceDays) practice days in the last 7 · Based on up to 500 saved takes and 200 Studio sets.")
                    .font(.callout).foregroundStyle(.secondary)
                if let week = summary.weekly {
                    Text("Previous 7 days → last 7 days · \(week.targets) matching targets").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                        metric("Pitch accuracy", week.prior.pitch, week.recent.pitch)
                        metric("Timing", week.prior.timing, week.recent.timing)
                        metric("Voiced coverage", week.prior.coverage, week.recent.coverage)
                    }.monospacedDigit()
                    Text("Last complete, non-loop take per day. Each matched target counts equally.").font(.caption)
                } else {
                    Text("To see weekly changes, repeat the same notes in both weeks with the same mode, key, speed, tolerance and vocal guide. Use exact pitches without looping.")
                }
                Divider()
                Text("Your practice plan").font(.headline)
                if summary.rest {
                    Text("You reported discomfort today. Rest for now. Return only when singing feels comfortable.")
                } else if summary.plans.isEmpty {
                    Text("Finish a single phrase in Match or Sing Along without looping. Only recent targets without an unresolved discomfort report are suggested.")
                } else {
                    ForEach(summary.plans) { plan in activity(plan) }
                }
                if !summary.drills.isEmpty {
                    DisclosureGroup("Technique Studio · previous matching set → latest") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Median of three repetitions. A dash means no comparable set or insufficient evidence.")
                            ForEach(summary.drills) { drill in
                                Text("\(drill.kind.rawValue) · P\(drill.phrase + 1) · \(drill.pitches.joined(separator: " → "))").bold()
                                Text(label(drill.kind) + ": " + number(drill.previous) + " → " + number(drill.current))
                            }
                            Text("For song results, open Expression on your next matching full performance.")
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                }
                if !summary.records.isEmpty {
                    DisclosureGroup("Personal bests and consistency · recent history") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(summary.records) { record in
                                Text("\(record.latest.songName) · \(record.latest.phraseName) · \(settings(record.latest))").bold()
                                Text("Best \(number(record.best.result.overallScore))% on \(record.best.createdAt.formatted(date: .abbreviated, time: .omitted)) · Latest \(number(record.latest.result.overallScore))% · \(number(record.spread)) points between highest and lowest daily finish over \(record.days) practice days")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                }
            } else if failed { Text("Can't load coaching history. Reopen Progress to try again.") }
            else { ProgressView("Comparing saved takes…") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .task(id: revision) {
            summary = nil
            failed = false
            do {
                let value = try await Task.detached(priority: .utility) { try PracticeSessionStore().vocalCoach() }.value
                if !Task.isCancelled { summary = value }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private func metric(_ title: String, _ before: Double, _ after: Double) -> some View {
        GridRow {
            Text(title)
            Text("\(number(before))% → \(number(after))%")
            Text(String(format: "%+.1f points", after - before))
        }
    }

    private func activity(_ plan: VocalCoachReport.Plan) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(plan.take.songName) · \(plan.take.phraseName)").bold()
            Text("Last take: \(settings(plan.take))").foregroundStyle(.secondary)
            if let kind = plan.recurring {
                let scope = plan.songCount == 1 ? "this song" : "\(plan.songCount) songs"
                Text("\(kind.difficulty) repeated on different days · \(scope) · Try \(kind.title)").bold()
            }
            if plan.ready {
                Text("Two comfortable practice days at goal. Try the next speed if available, or connect another phrase at full speed.")
            } else if let lesson = plan.take.result.lesson, lesson.noteID != nil || plan.take.result.timingAccuracy < 80 {
                Text(lesson.exercise)
                Text("Retest: " + lesson.goal)
            } else {
                Text("Repeat at a comfortable pace and rate how it felt. Aim for 85% pitch, 80% timing and 80% coverage on two different days.")
            }
            Button("Prepare \(plan.context.mode) at \(Int((plan.rate * 100).rounded()))%") { prepare(plan) }
            Text("Opens Lesson without starting the mic. Re-enable the guide only with headphones.").font(.caption)
        }.padding(.vertical, 4)
    }

    private func settings(_ take: PracticeSession) -> String {
        guard let key = take.result.keyContext, let rate = key.rate else { return "" }
        let guide = take.result.usedVocalGuide == true ? "With guide" : "Guide off"
        return "\(key.mode) · \(key.steps) semitones · \(Int((rate * 100).rounded()))% · ±\(Int(key.tolerance))¢ · \(guide)"
    }

    private func label(_ kind: TechniqueDrill.Kind) -> String {
        switch kind {
        case .steady: "Absolute drift (¢)"
        case .swell: "Smaller of build and fade (dB) · aim for at least 3, not maximum volume"
        case .landing: "Absolute landing error (¢)"
        case .legato: "Longest detected pitch gap ≥120 ms (ms)"
        }
    }

    private func number(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }
}