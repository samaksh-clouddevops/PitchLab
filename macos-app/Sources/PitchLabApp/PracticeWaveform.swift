import SwiftUI
import PitchLabCore

struct WaveformTools {
    var zoom = 1
    var center = 0.0
    var drawing = false
    var grid = true
    var countIn = false
    var stepSpeed = false
}

struct LoopControls: View {
    @Binding var tools: WaveformTools
    let duration, time: Double
    let loop: GuidedLoop?
    let hasTempo, busy: Bool
    let setRange: (Double, Double) -> Void
    let clear: () -> Void

    var body: some View {
        let window = WaveformWindow(duration: duration, zoom: tools.zoom, center: tools.center)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button("Earlier", systemImage: "chevron.left") { tools.center = window.start }
                    .labelStyle(.iconOnly).disabled(window.start <= 0)
                Picker("Zoom", selection: $tools.zoom) {
                    ForEach([1, 2, 4, 8, 16], id: \.self) { Text("\($0)×").tag($0) }
                }.frame(width: 100).onChange(of: tools.zoom) { _, _ in tools.center = time }
                Button("Later", systemImage: "chevron.right") { tools.center = window.time(at: 1) }
                    .labelStyle(.iconOnly).disabled(window.time(at: 1) >= duration)
                Button("Center") { tools.center = time }.disabled(tools.zoom == 1)
                Toggle("Beats", isOn: $tools.grid).disabled(!hasTempo)
                Group {
                    Toggle("Draw A–B", isOn: $tools.drawing).toggleStyle(.button)
                    if let loop {
                        let a = loop.range.lowerBound, b = loop.range.upperBound
                        Stepper("A \(a, specifier: "%.2f")", value: Binding(get: { a }, set: { setRange($0, b) }),
                                in: 0...max(0, b - 0.1), step: 0.05)
                        Stepper("B \(b, specifier: "%.2f")", value: Binding(get: { b }, set: { setRange(a, $0) }),
                                in: min(duration, a + 0.1)...duration, step: 0.05)
                        Toggle("+5% per repeat", isOn: $tools.stepSpeed)
                        Button("Clear A–B", action: clear)
                    } else if tools.drawing { Text("Drag ≥ 0.1 s on the waveform") }
                    Toggle("4-beat count-in", isOn: $tools.countIn).disabled(!hasTempo)
                        .help("Before manual starts, at the selected speed")
                }.disabled(busy)
            }.fixedSize().controlSize(.small).monospacedDigit().padding(.horizontal, 14)
        }.padding(.vertical, 4)
    }
}

extension VocalOverview {
    func envelope(columns: Int) -> Path {
        guard let peak = peaks.max(), peak > 0 else { return Path() }
        let count = min(columns, peaks.count)
        return Path { path in
            for i in 0..<count {
                let indices = (i * peaks.count / count)..<((i + 1) * peaks.count / count)
                let height = Double((peaks[indices].max() ?? 0) / peak) * 0.47
                let x = (Double(i) + 0.5) / Double(count)
                path.move(to: CGPoint(x: x, y: 0.5 - height))
                path.addLine(to: CGPoint(x: x, y: 0.5 + height))
            }
        }
    }
}

/// Prepare the envelope and phrase markers once per stem. The transport only
/// moves the playhead and the selection; it never scans audio on a display tick.
struct PracticeWaveform: View {
    let song: SongAnalysis
    let revision: UUID
    private struct GeometryKey: Hashable {
        let stem: StemVersion
        let duration: Double
        let starts: [Double]
        let zoom: Int
    }
    @MainActor private static var paths: [(GeometryKey, Path, Path)] = []
    let selection: [PracticePhrase]
    let time: Double
    let tools: WaveformTools
    let bpm: Double?
    let setRange: (Double, Double) -> Void
    @Binding var scrubbing: Bool
    let seek: (Double) -> Void
    @State private var shape = Path()
    @State private var markers = Path()
    @GestureState private var dragging = false
    @GestureState private var draft: ClosedRange<Double>?

    private var duration: Double { max(song.duration, 0.001) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let window = WaveformWindow(duration: duration, zoom: tools.zoom, center: tools.center)
            let scale = width / window.span
            let left = draft?.lowerBound ?? selection.first?.start_time ?? 0
            let right = draft?.upperBound ?? selection.last?.end_time ?? 0
            ZStack(alignment: .leading) {
                Color.secondary.opacity(0.07)
                Canvas { context, size in
                    let highlight = CGRect(x: (left - window.start) * scale, y: 0,
                                           width: max(1, (right - left) * scale), height: size.height)
                    context.fill(Path(highlight), with: .color(PitchLabDesign.accent.opacity(draft == nil ? 0.17 : 0.35)))
                    let transform = CGAffineTransform(translationX: -window.start * scale, y: 0)
                        .scaledBy(x: duration * scale, y: size.height)
                    context.stroke(shape.applying(transform), with: .color(PitchLabDesign.secondaryAction), lineWidth: 1)
                    context.stroke(markers.applying(transform), with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                    if tools.grid {
                        for beat in window.beats(bpm: bpm, offset: song.beat_offset_seconds ?? 0, width: width) {
                            let x = (beat - window.start) * scale
                            context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.25)))
                        }
                    }
                }
                Rectangle().fill(Color.primary).frame(width: 2).offset(x: (time - window.start) * scale)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .updating($draft) { value, range, _ in
                    guard tools.drawing else { return }
                    let a = window.time(at: value.startLocation.x / width), b = window.time(at: value.location.x / width)
                    range = min(a, b)...max(a, b)
                }
                .onChanged { value in
                    guard !tools.drawing else { return }
                    scrubbing = true
                    seek(window.time(at: value.location.x / width))
                }
                .onEnded { value in
                    scrubbing = false
                    let end = window.time(at: value.location.x / width)
                    if tools.drawing { setRange(window.time(at: value.startLocation.x / width), end) }
                    else { seek(end) }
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
        .help(tools.drawing ? "Drag to select at least 0.1 seconds" : "Drag to seek. Lines mark phrases and estimated beats; blue shows the practice range.")
        .task(id: "\(revision):\(tools.zoom)") {
            shape = Path()
            let key = (try? StemVersion(song.vocal_stem)).map {
                GeometryKey(stem: $0, duration: duration, starts: song.phrases.map(\.start_time), zoom: tools.zoom)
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
            guard let overview = try? await VocalOverview.read(song.vocal_stem), !Task.isCancelled else { return }
            shape = overview.envelope(columns: 1536 * tools.zoom)
            if let key {
                Self.paths.append((key, shape, markers))
                if Self.paths.count > 24 { Self.paths.removeFirst() }
            }
        }
    }
}