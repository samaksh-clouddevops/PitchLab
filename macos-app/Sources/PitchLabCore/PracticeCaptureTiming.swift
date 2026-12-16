import Foundation

/// Residual device delay in real milliseconds, independent of song speed.
public struct PracticeCaptureTiming: Sendable {
    public static let limits = -300...300
    public let milliseconds: Int

    public init(milliseconds: Int) {
        self.milliseconds = min(Self.limits.upperBound, max(Self.limits.lowerBound, milliseconds))
    }

    public static func settingsKey(input: String, output: String) -> String {
        // Device UIDs can contain separators. Prefix the first one's byte count.
        "pitchlab.delayMS.\(input.utf8.count):\(input)\(output)"
    }

    /// A valid tap timestamp marks the first sample. Without it, the callback
    /// time approximates the end of the buffer, not its beginning.
    public static func windowCenter(bufferStart: Double?, callback: Double, frames: Int,
                                    window: Int, sampleRate: Double) -> Double {
        let bufferEnd = bufferStart.map { $0 + Double(frames) / sampleRate } ?? callback
        return bufferEnd - Double(window) / (2 * sampleRate)
    }

    /// The anchor is a simultaneous reading of the player and host clocks.
    /// Freeze it at the phrase end to timestamp any delayed final samples.
    public func songTime(sample: Double, anchorHost: Double, anchorMedia: Double,
                         rate: Double, startedAt: Double, end: Double) -> Double? {
        guard sample.isFinite, sample >= startedAt, rate.isFinite, rate > 0 else { return nil }
        let corrected = sample - Double(milliseconds) / 1000
        guard corrected >= startedAt else { return nil }
        let seconds = anchorMedia + (corrected - anchorHost) * rate
        guard seconds.isFinite, seconds >= 0, seconds <= end else { return nil }
        return seconds
    }
}