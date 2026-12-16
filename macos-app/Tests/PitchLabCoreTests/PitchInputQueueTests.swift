import Foundation
import Testing
@testable import PitchLabCore

struct PitchInputQueueTests {
    @MainActor private final class Results {
        var samples: [(Float, Double)] = []
        var gaps: [Bool] = []
    }

    @Test("Queue owns samples, rejects overflow without blocking and marks the next block after wrap")
    @MainActor func overflow() async {
        let results = Results()
        let resume = DispatchSemaphore(value: 0)
        let input = PitchInputQueue(capacity: 4, depth: 2) { pointer, count, start, gap in
            if start == 1 { _ = resume.wait(timeout: .now() + 5) }
            let sample = pointer[count - 1]
            DispatchQueue.main.async {
                results.samples.append((sample, start))
                results.gaps.append(gap)
            }
        }
        var buffer: [Float] = [1, 2, 3, 4]
        #expect(input.submit(buffer, frames: 4, start: 1))
        buffer[3] = 9
        #expect(input.submit(buffer, frames: 4, start: 2))
        #expect(!input.submit(buffer, frames: 4, start: 3))
        resume.signal()
        await input.flush()
        #expect(results.samples.map { $0.0 } == [4, 9])
        #expect(input.submit(buffer, frames: 1, start: 4))
        #expect(input.submit(buffer, frames: 2, start: 5))
        await input.flush()
        #expect(results.samples.map { $0.1 } == [1, 2, 4, 5])
        #expect(results.gaps == [false, false, true, false])
        let stats = await input.statistics()
        #expect(stats.wait.count == 4)
        #expect(stats.dropped == 1)
        #expect(stats.wait.stats != nil)
    }

    @Test("Uneven tap blocks retain every hop, window center, and onset at both device rates")
    @MainActor func pitchTiming() async throws {
        for rate in [44100.0, 48000.0] {
            let results = Results()
            let input = PitchInputQueue.live(sampleRate: rate, roomUntil: 9, detected: nil,
                timestamped: { hz, _, time in DispatchQueue.main.async { results.samples.append((hz, time)) } },
                exercise: nil)
            let tone = (0..<6144).map { Float(0.2 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
            var index = 0
            for count in [577, 1536, 13, 4018] {
                let accepted = tone.withUnsafeBufferPointer { samples in
                    input.submit(samples.baseAddress!.advanced(by: index), frames: count, start: 10 + Double(index) / rate)
                }
                #expect(accepted)
                index += count
            }
            await input.flush()
            try #require(results.samples.count == 9)
            for (i, result) in results.samples.enumerated() {
                #expect(abs(result.0 - 220) < 0.2)
                #expect(abs(result.1 - (10 + Double(1024 + i * 512) / rate)) < 1e-9)
            }
            // No window or partially confirmed onset may bridge lost audio.
            #expect(!input.submit(tone, frames: 0, start: 12))
            #expect(input.submit(tone, frames: 2048, start: 12))
            await input.flush()
            #expect(results.samples.count == 9)
        }
    }
}