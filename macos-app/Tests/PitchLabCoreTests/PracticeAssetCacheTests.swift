import Foundation
import Testing
@testable import PitchLabCore
#if canImport(AVFoundation)
import AVFoundation
#endif

struct PracticeAssetCacheTests {
    private actor Counter {
        var calls = 0
        func next() -> Int { calls += 1; return calls }
    }

    @Test("Share a cold load and retain only the most recently used entries within budget")
    func eviction() async throws {
        let counter = Counter()
        let cache = PracticeAssetCache<String, Int>(limit: 4)
        @Sendable func fetch(_ key: String, cost: Int = 2) async throws -> Int {
            try await cache.value(for: key, cost: { _ in cost }) {
                let id = await counter.next()
                await Task.yield()
                return id
            }
        }
        async let first = fetch("A")
        async let concurrent = fetch("A")
        let pair = try await (first, concurrent)
        #expect(pair.0 == 1 && pair.1 == 1)
        #expect(try await fetch("B") == 2)
        #expect(try await fetch("A") == 1)
        #expect(try await fetch("C") == 3)
        #expect(try await fetch("large", cost: 5) == 4)
        #expect(try await fetch("large", cost: 5) == 5)
        #expect(try await fetch("A") == 1)
        #expect(try await fetch("B") == 6)
    }

    @Test("Retry failed loads and replace invalidated renders")
    func invalidation() async throws {
        let cache = PracticeAssetCache<Int, String>(limit: 1)
        do {
            _ = try await cache.value(for: 1) { throw CocoaError(.fileReadNoSuchFile) }
            Issue.record("Missing stem did not fail")
        } catch { #expect((error as? CocoaError)?.code == .fileReadNoSuchFile) }
        let loaded = try await cache.value(for: 1) { "first" }
        let refreshed = try await cache.value(for: 1, valid: { $0 != "first" }) { "replacement" }
        #expect(loaded == "first" && refreshed == "replacement")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1]).write(to: url)
        let before = try StemVersion(url.path)
        try Data([2, 3]).write(to: url, options: .atomic)
        #expect(try StemVersion(url.path) != before)
    }

    #if canImport(AVFoundation)
    @Test("Read a stereo note from its warmed phrase and preserve both channels")
    func decodedPreview() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
        pcm.frameLength = pcm.frameCapacity
        let channels = try #require(pcm.floatChannelData)
        for i in 0..<48000 {
            channels[0][i] = Float(i) / 48000
            channels[1][i] = -channels[0][i]
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: pcm)
        let phrase = 0.125...0.875
        let note = 0.25...0.375
        _ = try await VocalPreview.read(url, range: phrase)
        let clip = try await VocalPreview.read(url, range: note, within: phrase)
        let hit = try await VocalPreview.read(url, range: note)
        #expect(clip === hit)
        #expect(clip.pcm.frameLength == 6000)
        let samples = try #require(clip.pcm.floatChannelData)
        #expect(samples[0][0] == 0.25 && samples[1][0] == -0.25)
        #expect(abs(samples[0][5999] - Float(17999) / 48000) < 1e-6)
    }
    #endif
}