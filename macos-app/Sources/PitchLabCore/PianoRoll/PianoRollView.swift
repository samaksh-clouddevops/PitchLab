import SwiftUI
import AppKit

/// A viewport-based pitch editor with a piano keyboard, time ruler and tap-to-seek timeline.
public struct PianoRollView: View {
    public let notes: [NoteEvent]
    public let pitchContour: [PitchContourPoint]
    public let techniqueMarkers: [VocalTechniqueMarker]
    public let liveUserContour: [(time: Double, f0: Double)]
    public let currentTime: Double
    public let visibleDuration: Double
    public let viewportStart: Double?
    public var onSeek: (Double) -> Void

    private let minMidi: Int
    private let maxMidi: Int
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
        self.notes = notes
        self.pitchContour = pitchContour
        self.techniqueMarkers = techniqueMarkers
        self.liveUserContour = liveUserContour
        self.currentTime = currentTime
        self.visibleDuration = max(0.1, visibleDuration)
        self.viewportStart = viewportStart
        self.onSeek = onSeek
        // Compute these once per view update, not for every point in each Canvas.
        let bounds = Self.midiBounds(notes: notes, liveUserContour: liveUserContour)
        self.minMidi = bounds.lowerBound
        self.maxMidi = bounds.upperBound
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: keyboardWidth, height: rulerHeight)
                timeRuler.frame(height: rulerHeight)
            }
            HStack(spacing: 0) {
                keyboard
                    .frame(width: keyboardWidth)
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        drawGrid(size: geometry.size)
                        drawTargetNotes(size: geometry.size)
                        drawTechniqueMarkers(size: geometry.size)
                        drawReferenceContour(size: geometry.size)
                        drawLiveUserContour(size: geometry.size)
                        playhead(size: geometry.size)
                            .transaction { $0.animation = nil }
                        if !liveUserContour.isEmpty {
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

    private static func midiBounds(notes: [NoteEvent], liveUserContour: [(time: Double, f0: Double)]) -> ClosedRange<Int> {
        let targets = notes.map { Double($0.midi_note) }
        let live = liveUserContour.compactMap { point -> Double? in
            guard point.f0 > 0 else { return nil }
            return 69 + 12 * log2(point.f0 / 440)
        }
        let pitches = targets + live
        guard let low = pitches.min(), let high = pitches.max() else { return 48...76 }
        var lower = max(24, Int(floor(low)) - 4)
        var upper = min(96, Int(ceil(high)) + 4)
        if upper - lower < 18 {
            let missing = 18 - (upper - lower)
            lower = max(24, lower - missing / 2)
            upper = min(96, upper + missing - missing / 2)
            if upper - lower < 18 { lower = max(24, upper - 18) }
        }
        return lower...upper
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

    private func drawGrid(size: CGSize) -> some View {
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

    private func drawTargetNotes(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let rowHeight = canvasSize.height / CGFloat(maxMidi - minMidi + 1)
            for note in notes {
                guard (minMidi...maxMidi).contains(note.midi_note) else { continue }
                let x = timeToX(time: note.start_time, width: canvasSize.width)
                let width = timeToX(time: note.end_time, width: canvasSize.width) - x
                guard x + width >= 0, x <= canvasSize.width else { continue }
                let y = midiToY(midi: Double(note.midi_note), height: canvasSize.height)
                let rect = CGRect(x: x, y: y - rowHeight * 0.38, width: max(1, width), height: rowHeight * 0.76)
                let shape = Path(roundedRect: rect, cornerRadius: min(4, rowHeight * 0.2))
                let active = currentTime >= note.start_time && currentTime < note.end_time
                context.fill(shape, with: .color(Color.accentColor.opacity(active ? 0.42 : 0.24)))
                context.stroke(shape, with: .color(Color.accentColor.opacity(active ? 1 : 0.62)), lineWidth: active ? 2 : 0.8)
                if rect.width > 14 {
                    let labelSize = min(9, max(6, rect.width * 0.30))
                    context.draw(Text(note.note_name).font(.system(size: labelSize, weight: .semibold)).foregroundColor(Color.primary.opacity(0.9)), at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                }
            }
        }
    }

    private func drawTechniqueMarkers(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let rowHeight = canvasSize.height / CGFloat(maxMidi - minMidi + 1)
            for marker in techniqueMarkers where marker.kind == "vibrato" {
                guard marker.end_time >= windowStart,
                      marker.start_time <= windowStart + visibleDuration else { continue }
                let overlappingNotes = notes.filter {
                    $0.start_time < marker.end_time && $0.end_time > marker.start_time
                }
                let note = overlappingNotes.first ?? notes.min {
                    abs(($0.start_time + $0.end_time) / 2 - (marker.start_time + marker.end_time) / 2)
                        < abs(($1.start_time + $1.end_time) / 2 - (marker.start_time + marker.end_time) / 2)
                }
                guard let note, (minMidi...maxMidi).contains(note.midi_note) else { continue }

                let x0 = max(0, timeToX(time: marker.start_time, width: canvasSize.width))
                let x1 = min(canvasSize.width, timeToX(time: marker.end_time, width: canvasSize.width))
                let noteY = midiToY(midi: Double(note.midi_note), height: canvasSize.height)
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

    private func drawReferenceContour(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            var path = Path()
            var started = false
            var previousTime: Double?
            // Contour timestamps are sorted, even across silent gaps. Skip the
            // preceding song instead of scanning it on every display tick.
            var low = 0, high = pitchContour.count
            while low < high {
                let mid = (low + high) / 2
                if pitchContour[mid].t < windowStart { low = mid + 1 } else { high = mid }
            }
            for point in pitchContour[low...] {
                if point.t > windowStart + visibleDuration { break }
                let midi = point.f0 > 0 ? 69 + 12 * log2(point.f0 / 440) : -1
                guard point.f0 > 0, point.c >= 0.3, (Double(minMidi)...Double(maxMidi)).contains(midi) else {
                    started = false
                    previousTime = nil
                    continue
                }
                let x = timeToX(time: point.t, width: canvasSize.width)
                let y = midiToY(midi: midi, height: canvasSize.height)
                if let previousTime, point.t - previousTime > 0.05 { started = false }
                if !started { path.move(to: CGPoint(x: x, y: y)); started = true }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
                previousTime = point.t
            }
            context.stroke(path, with: .color(Color(red: 0.61, green: 0.57, blue: 0.88).opacity(0.95)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawLiveUserContour(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            var path = Path()
            var started = false
            var previousTime: Double?
            var previousMidi: Double?
            for point in liveUserContour {
                let midi = point.f0 > 0 ? 69 + 12 * log2(point.f0 / 440) : -1
                guard point.f0 > 0, (Double(minMidi)...Double(maxMidi)).contains(midi) else {
                    started = false
                    previousTime = nil
                    continue
                }
                let x = timeToX(time: point.time, width: canvasSize.width)
                let y = midiToY(midi: midi, height: canvasSize.height)
                if let previousTime, point.time <= previousTime || point.time - previousTime > 0.06 { started = false }
                // Don't draw a fictitious slide through every intervening note.
                if let previousMidi, abs(midi - previousMidi) > 1.5 { started = false }
                if !started { path.move(to: CGPoint(x: x, y: y)); started = true }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
                previousTime = point.time
                previousMidi = midi
            }
            let liveColor = Color(red: 0.08, green: 0.62, blue: 0.39)
            context.stroke(path, with: .color(liveColor), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

            // A live point makes the user's current pitch visible even when it
            // closely follows and overlaps the original vocal contour.
            if let point = liveUserContour.last,
               abs(currentTime - point.time) <= 0.12,
               point.time >= windowStart, point.time <= windowStart + visibleDuration {
                let midi = 69 + 12 * log2(point.f0 / 440)
                if (Double(minMidi)...Double(maxMidi)).contains(midi) {
                    let center = CGPoint(x: timeToX(time: point.time, width: canvasSize.width),
                                         y: midiToY(midi: midi, height: canvasSize.height))
                    let marker = CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
                    context.fill(Path(ellipseIn: marker), with: .color(liveColor))
                    context.stroke(Path(ellipseIn: marker), with: .color(.white), lineWidth: 1.5)
                }
            }
        }
    }

    private var livePitchLegend: some View {
        HStack(spacing: 10) {
            legendItem(color: Color(red: 0.61, green: 0.57, blue: 0.88), title: "Original vocal")
            legendItem(color: Color(red: 0.08, green: 0.62, blue: 0.39), title: "Your pitch")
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
