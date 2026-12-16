import SwiftUI
import PitchLabCore

/// Load a fixed history window independent of the number of visible history pages.
struct RangeProgressView: View {
    let rate: Double
    let level: SkillLevel
    let revision: UUID
    var targets: Set<Int>? = nil
    @State private var report: RangeProgress?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let report {
                if let targets {
                    if let exercise = report.priority(in: targets)?.exercise {
                        Text("Current key · \(exercise)").font(.callout).padding(.top, 12)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    overview(report)
                }
            } else if failed {
                Text("Could not load recent takes for range tracking.").foregroundStyle(.secondary)
            } else if targets == nil {
                ProgressView("Reviewing recent takes…")
            }
        }
        .task(id: "\(revision)-\(rate)-\(level.rawValue)") {
            let speed = rate, tolerance = level
            report = nil
            failed = false
            do {
                let summary = try await Task.detached(priority: .utility) {
                    let sessions = try PracticeSessionStore().recentSessions(limit: 200)
                    return RangeProgress(newestFirst: sessions.map(\.result), rate: speed, level: tolerance)
                }.value
                if !Task.isCancelled { report = summary }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func overview(_ summary: RangeProgress) -> some View {
        let confirmed = summary.notes.filter(\.confirmed).map(\.name)
        let improved = summary.notes.filter(\.newlyConfirmed).map(\.name)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Your practiced notes").font(.headline)
            Text("\(Int((rate * 100).rounded()))% speed · ±\(Int(level.rawValue))¢ · up to 5 recent takes per note")
                .foregroundStyle(.secondary)
            if summary.notes.isEmpty {
                Text("Finish a phrase in Match or Sing Along at this speed with other-octave matching off. Rate the take below if you wish.")
            } else {
                Text("Consistent in comfortable takes: \(confirmed.isEmpty ? "Not enough evidence yet" : confirmed.joined(separator: ", "))")
                if !improved.isEmpty {
                    Text("Improved since the preceding five takes: \(improved.joined(separator: ", "))")
                }
                if let note = summary.priority(), let exercise = note.exercise {
                    Text("Practice \(note.name) next").font(.subheadline.bold())
                    Text(exercise)
                }
                DisclosureGroup("See note-by-note evidence") {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(summary.notes) { note in
                            HStack {
                                Text(note.name).bold().frame(width: 48, alignment: .leading)
                                Text("\(note.matches)/\(note.takes) matched · \(note.comfortableMatches) rated comfortable and matched")
                                Spacer()
                                Text(note.focus?.rawValue ?? (note.consistent ? "Consistent" : note.takes < 3 ? "Keep practicing" : "Mixed results"))
                            }
                        }
                    }.padding(.top, 5)
                }
                Text("Ratings describe the whole take. These are practiced targets, not your vocal limits. Untested notes are not inferred.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 11))
    }
}