import Foundation

/// Describes one continuous run of oscillation. A missing estimate does not
/// mean a straight tone or a vocal problem. Times are in song seconds.
public struct VibratoEstimate: Sendable {
    public let onset: Double
    public let rateHz: Double
    public let depthCents: Double
    public let periodVariation: Double

    static func measure(_ points: [PitchContourPoint]) -> Self? {
        guard points.count >= 18, let first = points.first, let last = points.last,
              last.t - first.t >= 0.55 else { return nil }
        // Remove gradual drift before finding peaks. Use actual capture times,
        // not frame indices: microphone callbacks are not uniformly spaced.
        let times = points.map { $0.t - first.t }
        let pitch = points.map { PitchScorer.centsDeviation(userHz: $0.f0, refHz: first.f0) }
        let n = Double(points.count)
        let center = times.reduce(0, +) / n
        let mean = pitch.reduce(0, +) / n
        var covariance = 0.0, variance = 0.0
        for i in times.indices {
            let dt = times[i] - center
            covariance += dt * (pitch[i] - mean)
            variance += dt * dt
        }
        guard variance > 0 else { return nil }
        let slope = covariance / variance
        let residual = times.indices.map { pitch[$0] - mean - slope * (times[$0] - center) }
        let peaks = (1..<(points.count - 1)).filter { i in
            residual[i] >= 8 && residual[i] >= residual[i - 1] && residual[i] > residual[i + 1]
        }
        var run: [(start: Double, period: Double, depth: Double)] = []
        var longest = run
        for (a, b) in zip(peaks, peaks.dropFirst()) {
            let period = times[b] - times[a]
            let low = residual[a...b].min() ?? 0
            let depth = ((residual[a] + residual[b]) / 2 - low) / 2
            guard (0.11...0.27).contains(period), low <= -8, (12...100).contains(depth),
                  b - a >= 4, (a..<b).allSatisfy({ times[$0 + 1] - times[$0] <= 0.055 }) else {
                if run.count > longest.count { longest = run }
                run.removeAll(keepingCapacity: true)
                continue
            }
            run.append((points[a].t, period, depth))
        }
        if run.count > longest.count { longest = run }
        guard longest.count >= 3 else { return nil }
        let count = Double(longest.count)
        let period = longest.map(\.period).reduce(0, +) / count
        let variation = sqrt(longest.reduce(0.0) { $0 + pow($1.period - period, 2) } / count) / period
        guard variation <= 0.2, (4...8.5).contains(1 / period) else { return nil }
        let depth = longest.map(\.depth).sorted()[longest.count / 2]
        return Self(onset: max(first.t, longest[0].start - period / 4), rateHz: 1 / period,
                    depthCents: depth, periodVariation: variation)
    }
}