import Foundation

public enum PerformanceError: LocalizedError {
    case length, interrupted, silent, incompatible
    public var errorDescription: String? {
        switch self {
        case .length: "This song is too long for the microphone format. Recording is limited to 96 MiB of mono audio."
        case .interrupted: "Playback or microphone input was interrupted. No recording was saved. Check your devices and try again."
        case .silent: "No clear sung pitch was detected. Check your microphone and try again. Nothing was saved."
        case .incompatible: "The recording doesn't match this song and key, or its files are missing."
        }
    }
}

/// At 1× every advancing media timestamp must imply the same song start.
/// Reject a stalled player instead of shifting the second half of the recording.
public struct PerformanceClock: Sendable {
    private var origin: Double?
    public private(set) var interrupted = false

    public init() {}

    public mutating func observe(host: Double, media: Double) {
        guard host.isFinite, media.isFinite, media > 0 else { return }
        let start = host - media
        if let origin {
            if abs(start - origin) > 0.08 { interrupted = true }
        } else { origin = start }
    }

    public func songStart() throws -> Double {
        guard !interrupted, let origin else { throw PerformanceError.interrupted }
        return origin
    }
}

/// An uninterrupted, normal-speed take. The input tap only writes into a bounded
/// preallocated buffer. No file I/O, resampling or main-thread queue of PCM blocks.
public final class PerformanceCapture: @unchecked Sendable {
    public let duration: Double
    private let lock = NSLock()
    private var rate = 0
    private var samples: [Int16] = []
    private var origin: Double?
    private var written = 0
    private var closed = false

    public init(duration: Double) { self.duration = duration }

    func prepare(sampleRate: Double) throws {
        lock.lock(); defer { lock.unlock() }
        // Allow time for the initial seek, device calibration and the last tap.
        guard rate == 0, !closed, (8_000...192_000).contains(sampleRate),
              sampleRate.rounded() == sampleRate, duration > 0,
              (duration + 6) * sampleRate <= 48 * 1024 * 1024 else { throw PerformanceError.length }
        rate = Int(sampleRate)
        samples = Array(repeating: 0, count: Int(ceil((duration + 6) * sampleRate)))
    }

    func append(_ input: UnsafePointer<Float>, frames: Int, host: Double) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard !closed, rate > 0, frames > 0, host.isFinite else { return }
        let first = origin ?? host
        origin = first
        let position = (host - first) * Double(rate)
        guard position >= 0, position < Double(samples.count) else { closed = true; return }
        let offset = Int(position.rounded())
        // Ignore tiny host-time jitter; never concatenate across a device dropout.
        guard abs(offset - written) <= rate / 10 else { closed = true; return }
        let start = abs(offset - written) <= rate / 1000 ? written : max(offset, written)
        guard frames <= samples.count - start else { closed = true; return }
        for i in 0..<frames {
            let sample = input[i]
            samples[start + i] = sample.isFinite ? Int16(max(-1, min(1, sample)) * 32767).littleEndian : 0
        }
        written = start + frames
    }

    /// The media clock and calibrated device offset are also used for the f0
    /// contour. Trim startup/tail audio, leaving silence for any missing edge.
    public func finish(songStartHost: Double, timing: PracticeCaptureTiming) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed, let origin, songStartHost.isFinite else { throw PerformanceError.interrupted }
        closed = true
        defer { samples.removeAll() }
        let seconds = songStartHost - origin + Double(timing.milliseconds) / 1000
        guard (-0.5...5.5).contains(seconds) else { throw PerformanceError.interrupted }
        let first = Int((seconds * Double(rate)).rounded())
        let count = Int((duration * Double(rate)).rounded())
        let low = max(0, first), high = min(written, first + count)
        // Negative calibration can legitimately put the start before the first
        // tap. It must never excuse a missing tail after the input was flushed.
        guard high > low, first + count - high <= rate / 20 else { throw PerformanceError.interrupted }
        var wav = Data(capacity: 44 + count * 2)
        func field<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8); field(UInt32(36 + count * 2))
        wav.append(contentsOf: "WAVEfmt ".utf8); field(UInt32(16)); field(UInt16(1)); field(UInt16(1))
        field(UInt32(rate)); field(UInt32(rate * 2)); field(UInt16(2)); field(UInt16(16))
        wav.append(contentsOf: "data".utf8); field(UInt32(count * 2))
        wav.append(Data(count: (low - first) * 2))
        samples.withUnsafeBytes { wav.append(contentsOf: $0[(low * 2)..<(high * 2)]) }
        wav.append(Data(count: (first + count - high) * 2))
        return wav
    }
}