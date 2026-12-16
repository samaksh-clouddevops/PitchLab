import SwiftUI
import PitchLabCore

struct SongMasteryView: View {
    let song: SongAnalysis
    let songID: UUID
    let steps: Int
    let rate: Double
    let mode: String
    let level: SkillLevel
    let revision: UUID
    let selected: String
    let count: Int
    let guideEnabled: Bool
    let prepare: (SongMastery.Selection) -> Void

    private struct Request: Equatable, Sendable {
        let hash: String
        let songID: UUID
        let steps: Int
        let rate: Double
        let mode: String
        let level: SkillLevel
        let revision: UUID
        let retry: UUID
    }
    @State private var retry = UUID()
    @State private var loaded: Request?
    @State private var report: SongMastery?

    var body: some View {
        let request = Request(hash: song.file_hash, songID: songID, steps: steps, rate: rate,
                              mode: mode, level: level, revision: revision, retry: retry)
        VStack(alignment: .leading, spacing: 10) {
            Label("Song mastery", systemImage: "chart.bar.fill").font(.headline)
            Text("\(mode) · \(Int((rate * 100).rounded()))% speed · \(steps) semitones · ±\(Int(level.rawValue))¢")
                .font(.caption).foregroundStyle(.secondary)
            if loaded != request {
                ProgressView("Checking saved performances…")
            } else if let report {
                Text("\(report.percent)% · \(report.mastered) of \(report.rows.count) phrases mastered").bold()
                ProgressView(value: Double(report.percent), total: 100)
                timeline(report)
                guidance(report)
                Divider()
                results(report)
            } else {
                Text("Couldn't read practice history.")
                Button("Try again") { retry = UUID() }
            }
        }
        .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        .task(id: request) {
            let phrases = song.phrases
            let worker = Task.detached(priority: .utility) {
                try SongMastery(store: PracticeSessionStore(), fileHash: request.hash, songID: request.songID,
                                phrases: phrases, steps: request.steps, rate: request.rate,
                                level: request.level, mode: request.mode)
            }
            let value = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            report = value
            loaded = request
        }
    }

    private func timeline(_ report: SongMastery) -> some View {
        let start = song.phrases.firstIndex { $0.id == selected } ?? 0
        return VStack(alignment: .leading, spacing: 5) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(report.rows) { row in
                        let phrase = song.phrases[row.id]
                        let active = (start..<(start + count)).contains(row.id)
                        let color = tint(row.status)
                        Button { prepare(.init(start: row.id)) } label: {
                            Text("\(row.id + 1)\(row.declining ? "↓" : "")").monospacedDigit()
                                .frame(width: CGFloat(min(96, max(34, phrase.duration * 9))), height: 30)
                                .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? Color.primary : color, lineWidth: active ? 2 : 1))
                        }.buttonStyle(.plain).disabled(row.status == .unavailable || report.stage == .rest)
                            .help("Phrase \(row.id + 1) · \(row.status.rawValue) · \(Int(phrase.start_time))s")
                            .accessibilityLabel("Phrase \(row.id + 1), \(row.status.rawValue)")
                    }
                }.padding(2)
            }.frame(height: 42)
            Text("Selected: \(count == 1 ? "phrase \(start + 1)" : "phrases \(start + 1)–\(start + count)") · Guide \(guideEnabled ? "on" : "off")")
                .font(.caption)
        }
    }

    @ViewBuilder private func guidance(_ report: SongMastery) -> some View {
        if report.stage == .rest {
            Text("You marked a take uncomfortable. Rest now. When ready, try a comfortable key rather than pushing through.")
        } else {
            if report.rows.count > 2 { Text("Transitions: \(report.connected)/\(report.rows.count - 1)") }
            Text("Full runs: \(report.fullPasses)/2 · Guide off: \(report.guideOffPasses)/2")
            if let next = report.next {
                switch report.stage {
                case .phrases:
                    let row = report.rows[next.start]
                    Text("Next: phrase \(row.id + 1) · \(row.focus)").bold()
                    Button(report.weakest == nil ? "Set up first take" : "Practice weakest phrase") { prepare(next) }
                case .connect:
                    Text("Link these phrases twice without stopping. \(report.nextPairPasses)/2 met the goal.")
                    Button("Connect phrases \(next.start + 1)–\(next.start + next.count)") { prepare(next) }
                case .fullSong:
                    Text("Sing all phrases in one take, twice.")
                    Button("Set up full song") { prepare(next) }
                case .tryWithoutGuide:
                    Text("Ready to try without the vocal guide. Keep Vocals off throughout both runs.")
                    Button("Set up full song without guide") { prepare(next) }
                default: EmptyView()
                }
            } else if report.stage == .independent {
                Label("Two comfortable full runs without the guide at this speed.", systemImage: "checkmark.circle")
            } else {
                Text("Missing reliable targets. Full-song readiness can't be assessed.")
            }
            if let review = report.review {
                Button("Review mastered phrase \(review.id + 1)") { prepare(.init(start: review.id)) }
            }
            Text("Choose a target, then press Play. Repeat turns off. Rate comfort after singing.").font(.caption)
        }
    }

    @ViewBuilder private func results(_ report: SongMastery) -> some View {
        Text("Pitch ≥85% · Timing ≥80% · Coverage ≥85%").bold()
        Text("Pass on every measure with every note heard. Two passes in a row = consistent. Three with at least two comfortable ratings = mastered. Transitions and full runs need two comfortable passes in a row.")
        Text("Averages of up to three recent takes. ✓ met the goal three times. ↓ dropped at least 10 points vs. the previous three.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Text("Phrase").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(["Pitch", "Timing", "Coverage"], id: \.self) { Text($0).frame(width: 58) }
        }.font(.caption.bold())
        ForEach(report.rows) { row in
            Button { prepare(.init(start: row.id)) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(row.id + 1) · \(row.attempts)/3").frame(maxWidth: .infinity, alignment: .leading)
                        metric(row.pitch)
                        metric(row.timing)
                        metric(row.coverage)
                    }.monospacedDigit()
                    Text(row.status.rawValue).foregroundStyle(tint(row.status)).bold()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(row.status == .unavailable || report.stage == .rest)
            Divider()
        }
    }

    private func metric(_ metric: SongMastery.Metric) -> some View {
        let value = metric.mean.map { "\(Int($0.rounded()))%" } ?? "—"
        let change = metric.decline.map { "Down \(Int($0.rounded())) percentage points" } ?? ""
        return Text("\(value)\(metric.mastered ? "✓" : "")\(metric.decline == nil ? "" : "↓")")
            .font(.caption).foregroundStyle(metric.decline == nil ? Color.primary : .orange)
            .frame(width: 58).help(change)
    }

    private func tint(_ status: SongMastery.Status) -> Color {
        switch status {
        case .untried, .unavailable: .secondary
        case .practicing: .orange
        case .consistent: .blue
        case .mastered: .green
        case .rest: .red
        }
    }
}