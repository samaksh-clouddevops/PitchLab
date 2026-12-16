import SwiftUI
import AppKit

/// A viewport-based pitch editor with a piano keyboard, time ruler and tap-to-seek timeline.
public struct PianoRollView: View {
    private let layout: PianoRollLayout
    private let trace: PianoRollTrace
    public let currentTime: Double
    public let visibleDuration: Double
    public let viewportStart: Double?
    public var onSeek: (Double) -> Void

    @State private var extraRows = 0
    @State private var shift = 0
    private var range: ClosedRange<Int> { layout.displayRange(extraRows: extraRows, shift: shift) }
    private var minMidi: Int { range.lowerBound }
    private var maxMidi: Int { range.upperBound }
    private var window: ClosedRange<Double> { windowStart...(windowStart + visibleDuration) }
    private let keyboardWidth: CGFloat = 54
    private let rulerHeight: CGFloat = 26

    public init(
        notes: [NoteEvent],
        pitchContour: [PitchContourPoint],
        techniqueMarkers: [VocalTechniqueMarker] = [],
        liveUserContour: [(time: Double, f0: Double)] = [],
        currentTime: Double = 0.0,
        visibleDuration: Double = 6.0,
        viewportStart: Double? = nil,
        onSeek: @escaping (Double) -> Void = { _ in }
    ) {
        let layout = PianoRollLayout(notes: notes, pitchContour: pitchContour, techniqueMarkers: techniqueMarkers)
        var trace = PianoRollTrace()
        for sample in liveUserContour {
            trace.append(time: sample.time, hz: sample.f0, cue: nil, level: .intermediate)
        }
        self.init(layout: layout, trace: trace, currentTime: currentTime, visibleDuration: visibleDuration,
                  viewportStart: viewportStart, onSeek: onSeek)
    }

    public init(layout: PianoRollLayout, trace: PianoRollTrace, currentTime: Double,
                visibleDuration: Double, viewportStart: Double? = nil,
                onSeek: @escaping (Double) -> Void = { _ in }) {
        self.layout = layout
        self.trace = trace
        self.currentTime = currentTime
        self.visibleDuration = max(0.1, visibleDuration)
        self.viewportStart = viewportStart
        self.onSeek = onSeek
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                scaleMenu.frame(width: keyboardWidth, height: rulerHeight)
                timeRuler.frame(height: rulerHeight)
            }
            HStack(spacing: 0) {
                CachedRollLayer(layout: layout, range: range) { keyboard }.equatable()
                    .frame(width: keyboardWidth)
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        CachedRollLayer(layout: layout, range: range) { drawGrid }.equatable()
                        CachedRollLayer(layout: layout, range: range, window: window) {
                            ZStack {
                                drawTargetNotes
                                drawTechniqueMarkers
                                drawReferenceContour
                            }
                        }.equatable()
                        activeHighlight
                        if !trace.points.isEmpty {
                            LiveTraceCanvas(trace: trace, range: range, window: window, time: currentTime)
                        }
                        playhead(size: geometry.size)
                            .transaction { $0.animation = nil }
                        if !trace.points.isEmpty {
                            livePitchLegend
                                .padding(8)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        let fraction = min(1, max(0, value.location.x / max(geometry.size.width, 1)))
                        onSeek(windowStart + fraction * visibleDuration)
                    })
                    .clipped()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Pitch timeline")
                    .accessibilityHint("Click or tap to move the playhead")
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 0.5)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5))
    }

    private var windowStart: Double { viewportStart ?? max(0, currentTime - visibleDuration * 0.3) }

    private var scaleMenu: some View {
        Menu {
            Button("Zoom in") { extraRows -= 2 }.disabled(range.count <= 9)
            Button("Zoom out") { extraRows += 2 }.disabled(range.count >= 128)
            Button("Show higher notes") { shift += 3 }.disabled(maxMidi == 127)
            Button("Show lower notes") { shift -= 3 }.disabled(minMidi == 0)
            Button("Fit melody") { shift = 0; extraRows = 0 }
        } label: { Image(systemName: "arrow.up.and.down") }
        .menuStyle(.borderlessButton).padding(.horizontal, 6)
        .accessibilityLabel("Pitch range").help("Zoom or move the pitch range")
    }

    private var keyboard: some View {
        GeometryReader { geometry in
            let rowHeight = geometry.size.height / CGFloat(maxMidi - minMidi + 1)
            VStack(spacing: 0) {
                ForEach((minMidi...maxMidi).reversed(), id: \.self) { midi in
                    let pitchClass = midi % 12
                    let isC = pitchClass == 0
                    let isBlack = [1, 3, 6, 8, 10].contains(pitchClass)
                    HStack(spacing: 3) {
                        if isC {
                            Text("C\(midi / 12 - 1)")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 5)
                    .frame(height: rowHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isBlack ? Color(nsColor: .controlBackgroundColor) : Color(nsColor: .textBackgroundColor))
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color(nsColor: .separatorColor).opacity(isC ? 0.45 : 0.18)).frame(height: isC ? 0.8 : 0.35)
                    }
                }
            }
            .overlay(alignment: .trailing) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 0.5) }
        }
        .accessibilityHidden(true)
    }

    private var timeRuler: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let step = rulerStep
                var tick = floor(windowStart / step) * step
                while tick <= windowStart + visibleDuration {
                    let x = timeToX(time: tick, width: size.width)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: size.height - 8))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(line, with: .color(Color(nsColor: .tertiaryLabelColor)), lineWidth: 0.7)
                    let label = String(format: "%.1f", tick)
                    context.draw(Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Color(nsColor: .secondaryLabelColor)), at: CGPoint(x: x + 18, y: 8), anchor: .leading)
                    tick += step
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                let fraction = min(1, max(0, value.location.x / max(geometry.size.width, 1)))
                onSeek(windowStart + fraction * visibleDuration)
            })
        }
    }

    private var rulerStep: Double {
        if visibleDuration > 20 { return 5 }
        if visibleDuration > 8 { return 2 }
        if visibleDuration > 3 { return 1 }
        return 0.5
    }

    private var drawGrid: some View {
        Canvas { context, canvasSize in
            let rowHeight = canvasSize.height / CGFloat(maxMidi - minMidi + 1)
            for row in 0...maxMidi - minMidi {
                let midi = maxMidi - row
                let y = CGFloat(row) * rowHeight
                let pitchClass = midi % 12
                let isBlackKey = [1, 3, 6, 8, 10].contains(pitchClass)
                if isBlackKey {
                    let rect = CGRect(x: 0, y: y, width: canvasSize.width, height: rowHeight)
                    context.fill(Path(rect), with: .color(Color(nsColor: .controlBackgroundColor).opacity(0.44)))
                }
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: canvasSize.width, y: y))
                context.stroke(line, with: .color(Color(nsColor: .separatorColor).opacity(pitchClass == 0 ? 0.42 : 0.17)), lineWidth: pitchClass == 0 ? 0.8 : 0.4)
            }
        }
    }

    private var drawTargetNotes: some View {
        Canvas { context, canvasSize in
            let rowHeight = canvasSize.height / CGFloat(maxMidi - minMidi + 1)
            for note in layout.visibleNotes(window) {
                guard (minMidi...maxMidi).contains(note.midi_note) else { continue }
                let x = timeToX(time: note.start_time, width: canvasSize.width)
                let width = timeToX(time: note.end_time, width: canvasSize.width) - x
                guard x + width >= 0, x <= canvasSize.width else { continue }
                let y = midiToY(midi: Double(note.midi_note), height: canvasSize.height)
                let rect = CGRect(x: x, y: y - rowHeight * 0.38, width: max(1, width), height: rowHeight * 0.76)
                let shape = Path(roundedRect: rect, cornerRadius: min(4, rowHeight * 0.2))
                context.fill(shape, with: .color(Color.accentColor.opacity(0.24)))
                context.stroke(shape, with: .color(Color.accentColor.opacity(0.62)), lineWidth: 0.8)
                if rect.width > 14 {
                    let labelSize = min(9, max(6, rect.width * 0.30))
                    context.draw(Text(note.note_name).font(.system(size: labelSize, weight: .semibold)).foregroundColor(Color.primary.opacity(0.9)), at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                }
            }
        }
    }

    private var activeHighlight: some View {
        Canvas { context, size in
            guard let note = layout.activeNote(at: currentTime), range.contains(note.midi_note) else { return }
            let row = size.height / CGFloat(range.count)
            let x = timeToX(time: note.start_time, width: size.width)
            let y = midiToY(midi: Double(note.midi_note), height: size.height)
            let width = timeToX(time: note.end_time, width: size.width) - x
            let rect = CGRect(x: x, y: y - row * 0.38, width: max(1, width), height: row * 0.76)
            let path = Path(roundedRect: rect, cornerRadius: min(4, row * 0.2))
            context.fill(path, with: .color(Color.accentColor.opacity(0.2)))
            context.stroke(path, with: .color(.accentColor), lineWidth: 2)
        }
    }

    private var drawTechniqueMarkers: some View {
        Canvas { context, canvasSize in
            let rowHeight = canvasSize.height / CGFloat(maxMidi - minMidi + 1)
            for marker in layout.markers {
                if marker.start > window.upperBound { break }
                guard marker.end >= windowStart, range.contains(marker.midi) else { continue }
                let x0 = max(0, timeToX(time: marker.start, width: canvasSize.width))
                let x1 = min(canvasSize.width, timeToX(time: marker.end, width: canvasSize.width))
                let noteY = midiToY(midi: Double(marker.midi), height: canvasSize.height)
                let labelHeight = max(12, rowHeight * 0.72)
                let labelWidth: CGFloat = 48
                let labelX = min(max(2, x0), max(2, canvasSize.width - labelWidth - 2))
                let labelRect = CGRect(x: labelX, y: max(2, noteY - rowHeight * 1.05), width: labelWidth, height: labelHeight)

                var bracket = Path()
                bracket.move(to: CGPoint(x: x0, y: noteY - rowHeight * 0.18))
                bracket.addLine(to: CGPoint(x: max(x0 + 4, x1), y: noteY - rowHeight * 0.18))
                context.stroke(bracket, with: .color(Color.orange.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                context.fill(Path(roundedRect: labelRect, cornerRadius: 4), with: .color(Color.orange.opacity(0.92)))
                context.draw(Text("Vibrato").font(.system(size: 8, weight: .semibold)).foregroundColor(.white),
                             at: CGPoint(x: labelRect.midX, y: labelRect.midY))
            }
        }
    }

    private var drawReferenceContour: some View {
        Canvas { context, canvasSize in
            var path = Path()
            var started = false
            let origin = windowStart
            let scale = Double(canvasSize.width) / visibleDuration
            let row = Double(canvasSize.height) / Double(range.count)
            let top = Double(maxMidi) + 0.5
            for point in layout.reference.visible(window) {
                let x = (point.time - origin) * scale
                let y = (top - point.midi) * row
                if !started || !point.joins { path.move(to: CGPoint(x: x, y: y)); started = true }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(Color(red: 0.61, green: 0.57, blue: 0.88).opacity(0.95)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }

    private var livePitchLegend: some View {
        HStack(spacing: 10) {
            if !layout.reference.isEmpty {
                legendItem(color: Color(red: 0.61, green: 0.57, blue: 0.88), title: "Reference")
            }
            legendItem(color: RollBand.inTune.color, title: "In tune")
            legendItem(color: RollBand.near.color, title: "Near")
            legendItem(color: RollBand.off.color, title: "Off")
            legendItem(color: RollBand.neutral.color, title: "No target")
        }
        .font(.system(size: 10, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
        }
    }

    private func playhead(size: CGSize) -> some View {
        let x = timeToX(time: currentTime, width: size.width)
        return Rectangle()
            .fill(Color.primary.opacity(0.82))
            .frame(width: 1, height: size.height)
            .overlay(alignment: .top) { Circle().fill(Color.primary.opacity(0.9)).frame(width: 5, height: 5).offset(y: -2) }
            .offset(x: x)
            .accessibilityHidden(true)
    }

    private func midiToY(midi: Double, height: CGFloat) -> CGFloat {
        let normalized = (midi - Double(minMidi) + 0.5) / Double(maxMidi - minMidi + 1)
        return height * CGFloat(1 - normalized)
    }

    private func timeToX(time: Double, width: CGFloat) -> CGFloat {
        width * CGFloat((time - windowStart) / visibleDuration)
    }
}

/// The keyboard and grid do not depend on time. In phrase mode even the melody
/// stays fixed. GeometryReader and Canvas still respond to resizing and appearance.
private struct CachedRollLayer<Content: View>: View, Equatable {
    let layout: PianoRollLayout
    let range: ClosedRange<Int>
    let window: ClosedRange<Double>?
    let content: () -> Content

    init(layout: PianoRollLayout, range: ClosedRange<Int>, window: ClosedRange<Double>? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.layout = layout
        self.range = range
        self.window = window
        self.content = content
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout === rhs.layout && lhs.range == rhs.range && lhs.window == rhs.window
    }

    var body: some View { content() }
}
