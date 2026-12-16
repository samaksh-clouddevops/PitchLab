import AVFoundation

/// Buffers are filled once off the main actor. Only read-only playback and
/// sample copies are allowed after publication; no tap or recording is cached.
package final class VocalPreview: @unchecked Sendable {
    private struct Key: Hashable, Sendable {
        let stem: StemVersion
        let range: ClosedRange<Double>
    }
    private static let clips = PracticeAssetCache<Key, VocalPreview>(limit: 96 * 1024 * 1024)
    package static func apply(_ profile: PracticePerformance) async {
        await clips.resize(to: profile.previewBytes)
    }

    package static func statistics() async -> (used: Int, limit: Int, entries: Int, hits: Int, loads: Int) {
        await clips.snapshot
    }

    let pcm: AVAudioPCMBuffer
    private let startFrame: Int64
    private init(_ pcm: AVAudioPCMBuffer, start: Int64) {
        self.pcm = pcm
        startFrame = start
    }

    package static func read(_ url: URL, range: ClosedRange<Double>,
                             within phrase: ClosedRange<Double>? = nil) async throws -> VocalPreview {
        let key = try Key(stem: StemVersion(url.path), range: range)
        guard range.lowerBound >= 0, range.upperBound.isFinite,
              range.upperBound > range.lowerBound, range.upperBound - range.lowerBound <= 30 else {
            throw CocoaError(.fileReadTooLarge)
        }
        return try await clips.value(for: key, cost: { clip in
            max(64 * 1024, Int(clip.pcm.frameCapacity) * Int(clip.pcm.format.channelCount) * MemoryLayout<Float>.size)
        }) {
            if let phrase, phrase != range, phrase.contains(range.lowerBound), phrase.contains(range.upperBound),
               let source = try? await read(url, range: phrase) {
                return try source.slice(range)
            }
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard (1...2).contains(format.channelCount), format.sampleRate > 0, format.sampleRate <= 192000,
                  range.lowerBound < Double(file.length) / format.sampleRate else { throw CocoaError(.fileReadCorruptFile) }
            let start = Int64((range.lowerBound * format.sampleRate).rounded())
            let end = min(file.length, Int64((range.upperBound * format.sampleRate).rounded()))
            guard end > start, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(end - start))
            else { throw CocoaError(.fileReadUnknown) }
            file.framePosition = start
            try file.read(into: buffer, frameCount: buffer.frameCapacity)
            guard buffer.frameLength == buffer.frameCapacity else { throw CocoaError(.fileReadCorruptFile) }
            return VocalPreview(buffer, start: start)
        }
    }

    private func slice(_ range: ClosedRange<Double>) throws -> VocalPreview {
        let rate = pcm.format.sampleRate
        let offset = Int64((range.lowerBound * rate).rounded()) - startFrame
        let end = min(Int64(pcm.frameLength), Int64((range.upperBound * rate).rounded()) - startFrame)
        guard offset >= 0, end > offset,
              let buffer = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: AVAudioFrameCount(end - offset)),
              let input = pcm.floatChannelData, let output = buffer.floatChannelData else { throw CocoaError(.fileReadUnknown) }
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(pcm.format.channelCount) {
            output[channel].update(from: input[channel].advanced(by: Int(offset)), count: Int(buffer.frameLength))
        }
        return VocalPreview(buffer, start: startFrame + offset)
    }
}

/// Independent of the shared practice clock. Retain the graph between clicks,
/// but pause the hardware after playback and rebuild when routing changes.
@MainActor package final class VocalPreviewPlayer {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var device: String?
    private var ticket = UUID()

    package init() {}

    package func play(_ clip: VocalPreview, output: String?) throws {
        stop()
        if player?.outputFormat(forBus: 0) != clip.pcm.format || device != output {
            engine?.stop()
            let graph = AVAudioEngine()
            if let output, !output.isEmpty { try AudioEngineManager.applyOutput(uniqueID: output, engine: graph) }
            let node = AVAudioPlayerNode()
            graph.attach(node)
            graph.connect(node, to: graph.mainMixerNode, format: clip.pcm.format)
            engine = graph
            player = node
            device = output
        }
        guard let engine, let player else { throw CocoaError(.fileReadUnknown) }
        try engine.start()
        let current = ticket
        player.scheduleBuffer(clip.pcm, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.ticket == current else { return }
                self.stop()
            }
        }
        player.play()
    }

    package func stop() {
        ticket = UUID()
        player?.stop()
        engine?.pause()
    }
}