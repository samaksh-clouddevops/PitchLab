import SwiftUI
import PitchLabCore

/// Prepare the envelope and phrase markers once per stem. The transport only
/// moves the playhead and the selection; it never scans audio on a display tick.
struct PracticeWaveform: View {
    let song: SongAnalysis
    let revision: UUID
    private struct GeometryKey: Hashable {
        let stem: StemVersion
        let duration: Double
        let starts: [Double]
    }
    @MainActor private static var paths: [(GeometryKey, Path, Path)] = []
    let selection: [PracticePhrase]
    let time: Double
    @Binding var scrubbing: Bool
    let seek: (Double) -> Void
    @State private var shape = Path()
    @State private var markers = Path()
    @GestureState private var dragging = false

    private var duration: Double { max(song.duration, 0.001) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let scale = width / duration
            ZStack(alignment: .leading) {
                Color.secondary.opacity(0.07)
                if let first = selection.first, let last = selection.last {
                    Rectangle().fill(PitchLabDesign.accent.opacity(0.17))
                        .frame(width: max(1, (last.end_time - first.start_time) * scale))
                        .offset(x: first.start_time * scale)
                }
                Canvas { context, size in
                    let transform = CGAffineTransform(scaleX: size.width, y: size.height)
                    context.stroke(shape.applying(transform), with: .color(PitchLabDesign.secondaryAction), lineWidth: 1)
                    context.stroke(markers.applying(transform), with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                }
                Rectangle().fill(Color.primary).frame(width: 2).offset(x: min(width - 2, max(0, time * scale)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    scrubbing = true
                    seek(min(duration, max(0, value.location.x / scale)))
                }
                .onEnded { value in
                    scrubbing = false
                    seek(min(duration, max(0, value.location.x / scale)))
                })
        }
        .frame(minWidth: 100, height: 34)
        .onChange(of: dragging) { _, active in
            if !active && scrubbing { scrubbing = false; seek(time) }
        }
        .onDisappear { scrubbing = false }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { time }, set: seek), in: 0...duration) { Text("Song position") }
        }
        .help("Vocal waveform · Drag to seek. Lines mark phrases; blue shows the practice range.")
        .task(id: revision) {
            shape = Path()
            let key = (try? StemVersion(song.vocal_stem)).map {
                GeometryKey(stem: $0, duration: duration, starts: song.phrases.map(\.start_time))
            }
            if let key, let index = Self.paths.firstIndex(where: { $0.0 == key }) {
                let hit = Self.paths.remove(at: index)
                Self.paths.append(hit)
                shape = hit.1
                markers = hit.2
                return
            }
            markers = Path { path in
                for phrase in song.phrases {
                    let x = phrase.start_time / duration
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: 1))
                }
            }
            guard let overview = try? await VocalOverview.read(song.vocal_stem), !Task.isCancelled,
                  let maximum = overview.peaks.max(), maximum > 0 else { return }
            shape = Path { path in
                for (i, peak) in overview.peaks.enumerated() where peak > 0 {
                    let x = (Double(i) + 0.5) / Double(overview.peaks.count)
                    let height = Double(peak / maximum) * 0.47
                    path.move(to: CGPoint(x: x, y: 0.5 - height))
                    path.addLine(to: CGPoint(x: x, y: 0.5 + height))
                }
            }
            if let key {
                Self.paths.append((key, shape, markers))
                if Self.paths.count > 24 { Self.paths.removeFirst() }
            }
        }
    }
}