import SwiftUI
import PitchLabCore

/// The stored microphone WAVs are already aligned to the song clock.
struct VoiceComparison: View {
    let song: SongAnalysis
    let assets: PerformanceAssets
    let take: PracticeSession
    let previous: PracticeSession?
    @ObservedObject var playback: PracticePlaybackController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                Text("Click a waveform to seek · Independent peak scales · Note averages: blue flat, orange sharp, green in tolerance, gray unheard")
                    .font(.caption)
                row("Reference", path: song.vocal_stem, session: nil)
                row("This take", path: assets.voice.path, session: take)
                if let previous { row("Previous", path: nil, session: previous) }
                else { Text("No previous comparable take").font(.caption) }
            }
        }
    }

    private func row(_ title: String, path: String?, session: PracticeSession?) -> some View {
        HStack {
            Text(title).frame(width: 80, alignment: .leading)
            ComparisonWave(path: path, session: session, notes: song.notes, duration: song.duration,
                           time: playback.currentTime, seek: { playback.seek(to: $0) })
        }
    }
}

private struct ComparisonWave: View {
    let path: String?
    let session: PracticeSession?
    let notes: [NoteEvent]
    let duration, time: Double
    let seek: (Double) -> Void
    @State private var wave: Path?
    @State private var bands: [(CGRect, Color)] = []
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            if let wave {
                Canvas { context, size in
                    let scale = CGAffineTransform(scaleX: size.width, y: size.height - 7)
                    context.stroke(wave.applying(scale), with: .color(.secondary), lineWidth: 1)
                    for (rect, color) in bands {
                        context.fill(Path(rect.applying(scale)), with: .color(color))
                    }
                }
                .overlay(alignment: .leading) {
                    Rectangle().frame(width: 2).offset(x: geometry.size.width * time / duration)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    seek(duration * min(1, max(0, value.location.x / max(1, geometry.size.width))))
                })
            } else if failed { Text("Waveform unavailable") }
            else { ProgressView().controlSize(.small) }
        }.frame(height: 38)
        .task {
            do {
                let file: String
                if let path { file = path }
                else if let session {
                    file = try await Task.detached(priority: .utility) {
                        try PracticeSessionStore().performanceAssets(session).voice.path
                    }.value
                } else { return }
                let overview = try await VocalOverview.read(file, cacheResult: session == nil)
                try Task.checkCancellation()
                wave = overview.envelope(columns: 1280)
                guard let score = session?.result, let tolerance = score.keyContext?.tolerance else { return }
                let byID = Dictionary(score.noteResults.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                bands = notes.compactMap { note in
                    guard let result = byID[note.id] else { return nil }
                    let cents = result.averageSignedCents
                    let color: Color = result.voicedFrameCount == 0 ? .gray :
                        abs(cents) <= tolerance ? .green : cents < 0 ? .blue : .orange
                    return (CGRect(x: note.start_time / duration, y: 1, width: note.duration / duration, height: 0.2), color)
                }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}