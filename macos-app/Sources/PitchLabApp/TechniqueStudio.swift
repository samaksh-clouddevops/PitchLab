import SwiftUI
import PitchLabCore

struct TechniqueStudio: View {
    let song: SongAnalysis
    let review: PerformanceExpression.Phrase
    let context: PracticeKeyContext
    let baselineID: String?
    let previous: PracticeSession?
    let practice: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var options: [TechniqueDrill]?
    @State private var selected: TechniqueDrill?
    @State private var prior: PerformanceExpression.Phrase?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Technique Studio · Phrase \(review.id + 1)").font(.title2.bold())
                Spacer()
                Button("Back to review") { dismiss() }
            }
            if let selected {
                TechniqueSetView(drill: selected, practice: { practice(); dismiss() }, back: {
                    self.selected = nil
                    refreshOptions()
                }).id(selected.id)
            } else if let options {
                Text("Choose a comfortable exercise. Each set has three unaccompanied repetitions. Rest between attempts and stop if uncomfortable.")
                if options.isEmpty {
                    Text("No clear targets within range. Try a different phrase or review your calibrated comfort range.")
                }
                ForEach(options) { drill in
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(drill.kind.rawValue + " · " + drill.notes.map(\.note_name).joined(separator: " → ")).bold()
                            if let reason = drill.reason {
                                Text((drill.recurring ? "This and the previous comparable take: " : "This take: ") + reason)
                                    .foregroundStyle(.secondary)
                            }
                            Text(drill.prompt).font(.callout)
                        }
                        Spacer()
                        Button("Choose") { selected = drill }.accessibilityLabel("Choose \(drill.kind.rawValue)")
                    }
                }
                Spacer()
                Text(baselineID == nil
                     ? "Only Practice uses the mic. No audio is saved. For a song retest, start from the latest comparable performance."
                     : "Only Practice uses the mic. No audio is saved. Save a set, then record the full song with the same settings to compare in Expression.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView("Checking this phrase…").task { await prepare() }
            }
        }
        .padding(20).frame(width: 712, height: 550, alignment: .topLeading)
    }

    private func prepare() async {
        // PerformanceReview has already checked the import, note IDs, key, tolerance and guide.
        if let previous, let assets = try? await Task.detached(priority: .utility, operation: {
            try PracticeSessionStore().performanceAssets(previous)
        }).value, !Task.isCancelled {
            let report = try? await PerformanceExpression.analyze(song: song, assets: assets)
            guard !Task.isCancelled else { return }
            prior = report?.phrases.first { $0.id == review.id }
        }
        guard !Task.isCancelled else { return }
        refreshOptions()
    }

    private func refreshOptions() {
        options = TechniqueDrill.options(phrase: song.phrases[review.id], review: review, previous: prior,
                                         context: context, profile: UserProfileStore.shared.currentProfile, baselineID: baselineID)
    }
}