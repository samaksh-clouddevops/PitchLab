import Foundation

public enum PracticePerformance: String, CaseIterable, Sendable {
    case maximum = "Maximum", balanced = "Balanced", battery = "Battery Saver"

    public static let preference = "pitchlab.practice.performance"
    public var minimumInterval: Double? {
        switch self {
        case .maximum: nil
        case .balanced: 1.0 / 60
        case .battery: 1.0 / 30
        }
    }
    public var preloadOffsets: [Int] {
        switch self {
        case .maximum: [0, 1, -1, 2, -2]
        case .balanced: [0, 1, -1]
        case .battery: []
        }
    }
    public var previewBytes: Int {
        switch self {
        case .maximum: 128 * 1024 * 1024
        case .balanced: 96 * 1024 * 1024
        case .battery: 16 * 1024 * 1024
        }
    }
}

/// Rolling seconds, with bounded storage and no sorting on the hot path.
package struct TimingWindow: Sendable {
    private var values: [Double] = []
    private var next = 0
    package private(set) var count = 0
    package init() { values.reserveCapacity(240) }

    package mutating func record(_ seconds: Double) {
        guard seconds >= 0, seconds.isFinite else { return }
        count += 1
        if values.count < 240 { values.append(seconds) }
        else { values[next] = seconds; next = (next + 1) % 240 }
    }

    package var stats: (mean: Double, p95: Double, max: Double)? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return (values.reduce(0, +) / Double(values.count),
                sorted[Int(ceil(0.95 * Double(values.count))) - 1], sorted[sorted.count - 1])
    }
}