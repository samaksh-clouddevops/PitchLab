import SwiftUI
import PitchLabCore

struct PerformanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player: PerformancePlayer
    @State private var headphones = false
    @State private var guide = false
    @State private var hideCues = true
    @State private var deleting: PracticeSession?
    let practice: (PracticePhrase) -> Void

    init(song: SongAnalysis, songID: UUID, steps: Int, level: SkillLevel, practice: @escaping (PracticePhrase) -> Void) {
        _player = StateObject(wrappedValue: PerformancePlayer(song: song, songID: songID, steps: steps, level: level))
        self.practice = practice
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Performance").font(.title2.bold())
                Text(URL(fileURLWithPath: player.song.audio_path).deletingPathExtension().lastPathComponent).lineLimit(1)
                Spacer()
                Text(key(player.steps) + " · 100% speed").foregroundStyle(.secondary)
                if player.phase == .reviewing { Button("All takes") { player.stop() } }
                if player.phase != .recording {
                    Button("Done") { player.stop(); dismiss() }.disabled(player.phase == .saving)
                }
            }
            Divider()
            switch player.phase {
            case .library: library
            case .loading: ProgressView("Preparing…")
            case .saving: ProgressView("Saving and scoring on this Mac…")
            case .recording:
                Label("Recording microphone", systemImage: "record.circle.fill").foregroundStyle(.red).font(.headline)
                PerformanceTimeline(playback: player.playback, song: player.song, trace: [], recording: true, hideCues: hideCues)
                Button("Stop and discard") { player.stop() }.keyboardShortcut(.cancelAction)
            case .reviewing:
                if let take = player.selected, let report = player.review, let assets = player.reviewAssets {
                    PerformanceTimeline(playback: player.playback, song: player.song, trace: player.trace,
                                        recording: false, hideCues: false).id(take.id)
                    PerformanceReportView(take: take, report: report, song: player.song, assets: assets, playback: player.playback,
                        isLatest: !player.takes.contains { $0.createdAt > take.createdAt && PerformanceReview.comparable($0, take) },
                        compare: { player.review($0) }, practice: { index in
                            player.stop()
                            practice(player.song.phrases[index])
                            dismiss()
                        }).id(take.id)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20).frame(width: 760, height: 590)
        .interactiveDismissDisabled(player.phase == .recording || player.phase == .saving)
        .onAppear { player.refresh() }
        .onDisappear { player.stop() }
        .alert(item: $deleting) { take in
            Alert(title: Text("Delete this performance?"),
                  message: Text("This permanently removes the microphone audio, pitch trace and score from \(take.createdAt.formatted())."),
                  primaryButton: .destructive(Text("Delete")) { player.refresh(deleting: take) }, secondaryButton: .cancel())
        }
    }

    private func key(_ steps: Int) -> String {
        steps == 0 ? "Original key" : String(format: "%+d semitones", steps)
    }

    @ViewBuilder private var library: some View {
        Text("Record one uninterrupted take").font(.headline)
        Text("Only Record full song turns on the microphone here. A completed take saves your voice, pitch trace and score on this Mac. Stop early to discard it.")
        Text("Exact pitches · ±\(Int(player.level.rawValue))¢ · Use headphones so the microphone hears only you.")
            .foregroundStyle(.secondary)
        HStack {
            Toggle("I'm using headphones", isOn: $headphones)
                .onChange(of: headphones) { _, enabled in if !enabled { guide = false } }
            Toggle("Guide vocal", isOn: $guide).disabled(!headphones)
            Toggle("Hide pitch cues", isOn: $hideCues)
            Spacer()
            Button("Record full song", systemImage: "record.circle") { player.record(guide: headphones && guide) }
                .buttonStyle(.borderedProminent)
        }
        if player.song.separation_mode == "isolated_vocal" {
            Text("Isolated vocal: there is no backing track. With the guide off, you'll sing without accompaniment.").font(.callout)
        }
        if let message = player.message { Text(message).foregroundStyle(.orange) }
        Divider()
        Text("Saved performances").font(.headline)
        if player.takes.isEmpty { Text("No saved performances for this song.").foregroundStyle(.secondary) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(player.takes) { take in
                    let steps = take.result.keyContext?.steps ?? 0
                    HStack {
                        VStack(alignment: .leading) {
                            Text(take.createdAt.formatted(date: .abbreviated, time: .standard))
                            Text(key(steps) + (take.result.usedVocalGuide == true ? " · With guide" : " · Guide off"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(take.result.overallScore.rounded()))% overall")
                        if steps == player.steps { Button("Review") { player.review(take) } }
                        else { Text("Switch key to review").font(.caption) }
                        Button("Delete…", role: .destructive) { deleting = take }
                    }
                }
            }
        }
    }
}

private struct PerformanceTimeline: View {
    @ObservedObject var playback: PracticePlaybackController
    let song: SongAnalysis
    let trace: [(time: Double, f0: Double)]
    let recording: Bool
    let hideCues: Bool
    @State private var voice = true
    @State private var guide = false
    @State private var backing = true

    private var hasBacking: Bool { song.separation_mode != "isolated_vocal" }

    var body: some View {
        let time = playback.currentTime
        if !hideCues {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playback.isPlaying)) { _ in
                let position = playback.displayTime()
                PianoRollView(notes: song.notes, pitchContour: song.pitch_contour, liveUserContour: visibleTrace(position),
                              currentTime: position, visibleDuration: 9, onSeek: { playback.seek(to: $0) })
            }
            .frame(height: recording ? 300 : 176).allowsHitTesting(!recording)
        }
        HStack {
            if recording {
                if !playback.isPlaying && time == 0 { Text("Measuring room noise · stay quiet") }
                ProgressView(value: min(time, playback.duration), total: playback.duration)
            }
            else {
                Button(playback.isPlaying ? "Pause" : "Play") {
                    if playback.isPlaying { playback.pause() } else { playback.play(range: 0...playback.duration) }
                }.disabled(!playback.isPlaying && !voice && !guide && !(backing && hasBacking))
                Slider(value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }), in: 0...playback.duration)
                    .accessibilityLabel("Review position")
            }
            Text("\(stamp(time)) / \(stamp(playback.duration))").monospacedDigit()
        }
        if !recording {
            HStack {
                Toggle("My voice", isOn: $voice)
                Toggle("Reference vocal", isOn: $guide)
                if hasBacking { Toggle("Backing", isOn: $backing) }
            }.onChange(of: [voice, guide, backing]) { _, _ in
                playback.setReviewTracks(voice: voice, guide: guide, backing: backing && hasBacking)
                if !voice && !guide && !(backing && hasBacking) { playback.pause() }
            }
        }
    }

    // Avoid rebuilding a full song's pitch path on each display tick.
    private func visibleTrace(_ time: Double) -> [(time: Double, f0: Double)] {
        var low = 0, high = trace.count
        while low < high {
            let mid = (low + high) / 2
            if trace[mid].time < time - 3 { low = mid + 1 } else { high = mid }
        }
        return Array(trace[low...].prefix { $0.time <= time + 9 })
    }
}

private func stamp(_ seconds: Double) -> String {
    String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
}

private struct PerformanceReportView: View {
    let take: PracticeSession
    let report: PerformanceReview
    let song: SongAnalysis
    let assets: PerformanceAssets
    let playback: PracticePlaybackController
    let isLatest: Bool
    let compare: (PracticeSession) -> Void
    let practice: (Int) -> Void
    @State private var showingExpression = false
    @State private var expression: PerformanceExpression?
    @State private var retests: [TechniqueRetest] = []
    @State private var studio: PerformanceExpression.Phrase?
    @State private var returnPhrase: Int?

    var body: some View {
        Picker("Review", selection: $showingExpression) {
            Text("Score and notes").tag(false)
            Text("Expression").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if showingExpression {
            if let expression {
                ExpressionReviewView(report: expression, retests: retests, play: { time in
                    playback.play(range: 0...playback.duration, from: time)
                }, practice: practice, studio: { phrase in
                    playback.pause()
                    studio = phrase
                })
                .sheet(item: $studio, onDismiss: {
                    if let index = returnPhrase {
                        returnPhrase = nil
                        practice(index)
                    }
                }) { phrase in
                    if let context = take.result.keyContext {
                        TechniqueStudio(song: song, review: phrase, context: context,
                                        baselineID: isLatest ? take.id : nil, previous: report.previous) {
                            returnPhrase = phrase.id
                        }
                    }
                }
            } else {
                ProgressView("Comparing the two voices on this Mac…")
                    .task {
                        let result = try? await PerformanceExpression.review(song: song, assets: assets,
                                                                             take: take, previous: report.previous)
                        if !Task.isCancelled, let result {
                            retests = result.retests
                            expression = result.expression
                        }
                    }
            }
        } else {
            scoreSummary
        }
    }

    @ViewBuilder private var scoreSummary: some View {
        let score = take.result
        Text("Overall \(percent(score.overallScore)) · Pitch \(percent(score.pitchAccuracy)) · Timing \(percent(score.timingAccuracy)) · Coverage \(percent(score.durationAccuracy))").font(.headline)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text("\(take.createdAt.formatted()) · ±\(Int(score.keyContext?.tolerance ?? 0))¢ · \(score.usedVocalGuide == true ? "With guide" : "Guide off")")
                if let prior = report.previous {
                    HStack {
                        let delta = score.overallScore - prior.result.overallScore
                        Text(String(format: "%+.1f points overall vs. previous comparable take", delta))
                        Button("Review previous") { compare(prior) }
                    }
                } else { Text("No earlier take with the same targets, key, tolerance and guide setting.").font(.caption) }
                if let best = report.strongest, let worst = report.weakest {
                    HStack {
                        Text("In-tune coverage: strongest P\(best.id + 1) · \(percent(best.accuracy)), weakest P\(worst.id + 1) · \(percent(worst.accuracy))")
                        Button("Practice P\(worst.id + 1)") { practice(worst.id) }
                    }
                }
                if let improved = report.improvement, let change = improved.change {
                    Text("Most improved: phrase \(improved.id + 1) · +\(change, specifier: "%.1f") points of in-tune coverage")
                }
                Text(report.issues.isEmpty ? "No flagged notes" : "Notes to revisit (\(report.issues.count))").font(.headline)
                ForEach(report.issues) { issue in
                    HStack {
                        Button("Jump to \(stamp(issue.note.start_time))") { playback.seek(to: issue.seekTime) }
                        Text("P\(issue.phrase + 1) · \(issue.note.note_name) · \(issue.reason)")
                        Spacer()
                        Button("Practice phrase") { practice(issue.phrase) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.id(take.id)
    }

    private func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }
}