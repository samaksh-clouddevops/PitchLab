import Foundation
#if canImport(AVFoundation)
import AVFoundation
import Accelerate
#endif

/// Bounded, song-relative waveform. Keep the loudest sample in each column
/// across all channels, including opposite-phase stereo and partial reads.
public struct VocalOverview: Sendable {
    public private(set) var peaks: [Float]
    private let frames: Int

    init(frames: Int, columns: Int = 1536) {
        self.frames = frames
        peaks = Array(repeating: 0, count: max(0, min(columns, frames)))
    }

    mutating func include(_ samples: UnsafeBufferPointer<Float>, at start: Int) {
        guard !peaks.isEmpty, start >= 0, let base = samples.baseAddress else { return }
        var frame = start
        let end = min(frames, start + samples.count)
        while frame < end {
            let index = frame * peaks.count / frames
            let next = min(end, ((index + 1) * frames + peaks.count - 1) / peaks.count)
            let pointer = base.advanced(by: frame - start)
            var value: Float = 0
            #if canImport(AVFoundation)
            vDSP_maxmgv(pointer, 1, &value, vDSP_Length(next - frame))
            #else
            for i in 0..<(next - frame) { value = max(value, abs(pointer[i])) }
            #endif
            if value.isFinite { peaks[index] = max(peaks[index], value) }
            frame = next
        }
    }

    #if canImport(AVFoundation)
    private static let cache = PracticeAssetCache<StemVersion, VocalOverview>(limit: 48)

    public static func read(_ path: String, cacheResult: Bool = true) async throws -> VocalOverview {
        // A private microphone recording should not outlive its review sheet.
        if !cacheResult { return try await decode(path) }
        let key = try StemVersion(path)
        return try await cache.value(for: key) { try await decode(path) }
    }

    private static func decode(_ path: String) async throws -> VocalOverview {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32768) else { throw CocoaError(.fileReadUnknown) }
        var result = VocalOverview(frames: Int(file.length), columns: 12288)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            let start = Int(file.framePosition)
            try file.read(into: buffer, frameCount: buffer.frameCapacity)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            for channel in 0..<Int(format.channelCount) {
                result.include(UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)), at: start)
            }
        }
        return result
    }
    #endif
}