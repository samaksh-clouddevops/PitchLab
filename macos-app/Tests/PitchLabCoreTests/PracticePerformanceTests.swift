import Foundation
import Testing
@testable import PitchLabCore

struct PracticePerformanceTests {
    @Test func switchingProfilesTrimsLeastRecentPreviews() async throws {
        let high = PracticePerformance.maximum, low = PracticePerformance.battery
        #expect(high.minimumInterval == nil && low.preloadOffsets.isEmpty)
        #expect(PracticePerformance.balanced.preloadOffsets == [0, 1, -1])
        #expect(low.minimumInterval == 1.0 / 30)
        let cache = PracticeAssetCache<Int, Int>(limit: high.previewBytes)
        for key in 0..<10 {
            _ = try await cache.value(for: key, cost: { _ in low.previewBytes }) { key }
        }
        let full = await cache.snapshot
        #expect(full.used == high.previewBytes && full.entries == 8 && full.loads == 10)
        _ = try await cache.value(for: 5) { -1 }
        await cache.resize(to: low.previewBytes)
        let kept = try await cache.value(for: 5) { -1 }
        let reduced = await cache.snapshot
        #expect(kept == 5 && reduced.entries == 1 && reduced.hits == 2)
        #expect(reduced.used == low.previewBytes && reduced.limit == low.previewBytes)
    }

    @Test func percentileForRecentIntervalsOnly() throws {
        var window = TimingWindow()
        window.record(.nan)
        window.record(-1)
        #expect(window.stats == nil)
        window.record(5)
        for i in 1...240 { window.record(Double(i) / 1000) }
        let stats = try #require(window.stats)
        #expect(window.count == 241)
        #expect(stats.max == 0.24 && stats.p95 == 0.228)
        #expect(abs(stats.mean - 0.1205) < 1e-9)
    }

    @Test("30 minutes of synthetic vibrato: bounded display buffers, complete reference and timed viewport lookups")
    func longSession() throws {
        let hops = 1800 * 48000 / 512
        let contour = (0..<hops).map { index -> PitchContourPoint in
            let t = Double(index * 512) / 48000.0
            let cents = 35 * sin(2 * Double.pi * 5 * t)
            return PitchContourPoint(t: t, f0: 440 * pow(2, cents / 1200), c: 1)
        }
        var trace = PianoRollTrace(), timing = TimingWindow()
        var largest = 0, visible = 0
        let elapsed = ContinuousClock().measure {
            let layout = PianoRollLayout(notes: [], pitchContour: contour)
            for point in contour {
                trace.append(time: point.t, hz: point.f0, cue: nil, level: .intermediate, rolling: true)
                timing.record(point.t)
                let window = (point.t - 6)...(point.t + 6)
                visible += layout.reference.visible(window).count + trace.points.visible(window).count
                largest = max(largest, trace.points.count)
            }
        }
        print("Practice benchmark: \(hops) hops, \(visible) visible vertices, peak \(largest) live vertices, \(elapsed)")
        #expect(timing.count == 168750 && largest <= 1501)
        #expect(visible > 1600 * hops)
        #expect(trace.points.last?.time == contour.last?.t)
        let stats = try #require(timing.stats)
        #expect(stats.p95 > 1799 && stats.max < 1800)
    }
}