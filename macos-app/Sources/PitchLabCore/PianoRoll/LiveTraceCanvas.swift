import SwiftUI

extension RollBand {
    var color: Color {
        switch self {
        case .neutral: .teal
        case .inTune: Color(red: 0.08, green: 0.68, blue: 0.39)
        case .near: .orange
        case .off: .red
        }
    }
}

struct LiveTraceCanvas: View {
    let trace: PianoRollTrace
    let range: ClosedRange<Int>
    let window: ClosedRange<Double>
    let time: Double

    var body: some View {
        Canvas { context, size in
            let scale = Double(size.width) / (window.upperBound - window.lowerBound)
            let row = Double(size.height) / Double(range.count)
            let top = Double(range.upperBound) + 0.5
            func project(_ sample: RollVertex) -> CGPoint {
                CGPoint(x: (sample.time - window.lowerBound) * scale, y: (top - sample.midi) * row)
            }

            // One stroke per band, not one draw call per pitch sample. A monotone
            // cubic passes through each measurement and never invents vibrato peaks.
            var paths = Array(repeating: Path(), count: RollBand.allCases.count)
            let points = trace.points.visible(window)
            var lastBand: RollBand?
            for i in points.indices.dropFirst() {
                let point = points[i]
                guard point.joins else { lastBand = nil; continue }
                let prior = points[i - 1]
                let start = project(prior), end = project(point)
                let dx = (end.x - start.x) / 3
                let dt = (point.time - prior.time) / 3
                let first = start.y - CGFloat(points.slope(at: i - 1) * dt * row)
                let second = end.y + CGFloat(points.slope(at: i) * dt * row)
                let index = point.band.rawValue
                if lastBand != point.band { paths[index].move(to: start) }
                paths[index].addCurve(to: end, control1: CGPoint(x: start.x + dx, y: first),
                                     control2: CGPoint(x: end.x - dx, y: second))
                lastBand = point.band
            }
            let stroke = StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
            for band in RollBand.allCases where !paths[band.rawValue].isEmpty {
                context.stroke(paths[band.rawValue], with: .color(band.color), style: stroke)
            }

            guard let current = trace.current(at: time), window.contains(current.time) else { return }
            let center = project(current)
            if center.y < 0 || center.y > size.height {
                // Indicate an off-screen voice without shifting the keyboard or pinning a false pitch.
                let above = center.y < 0
                context.draw(Text(above ? "↑" : "↓").bold().foregroundColor(current.band.color),
                             at: CGPoint(x: center.x, y: above ? 10 : size.height - 10))
            } else {
                let dot = Path(ellipseIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
                context.fill(dot, with: .color(current.band.color))
                context.stroke(dot, with: .color(.white), lineWidth: 1.5)
            }
        }
    }
}