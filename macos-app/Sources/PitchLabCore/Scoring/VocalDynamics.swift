import Foundation
#if canImport(AVFoundation)
import AVFoundation
import Accelerate
#endif

/// Relative level within one voice, not a comparison of two microphones' gains.
public struct VocalDynamics: Sendable {
    public struct Shape: Sendable {
        public let contrastDB: Double
        public let changeDB: Double
        public let emphasisTime: Double?
    }
    public let singer: Shape
    public let reference: Shape

    public enum Suggestion: Sendable {
        case build, fade, gentlerBuild, gentlerFade, moreContrast
    }

    public var suggestion: Suggestion? {
        let difference = reference.changeDB - singer.changeDB
        if reference.changeDB >= 3, abs(difference) >= 3 {
            return difference > 0 ? .build : .gentlerBuild
        }
        if reference.changeDB <= -3, abs(difference) >= 3 {
            return difference < 0 ? .fade : .gentlerFade
        }
        return reference.contrastDB - singer.contrastDB >= 4 ? .moreContrast : nil
    }

    /// Each element is mean square power in one 50 ms bin, starting at song zero.
    /// Only compare bins with measured pitch on both sides of the comparison.
    static func compare(voice: [Double], reference: [Double], bins: Set<Int>) -> Self? {
        let indices = bins.sorted().filter { i in
            voice.indices.contains(i) && reference.indices.contains(i) && voice[i].isFinite &&
                reference[i].isFinite && voice[i] > 1e-8 && reference[i] > 1e-8
        }
        guard indices.count >= 12, let first = indices.first, let last = indices.last else { return nil }
        let third = (last - first + 1) / 3
        let start = indices.prefix { $0 < first + third }
        let end = indices.suffix(from: indices.firstIndex { $0 > last - third } ?? indices.endIndex)
        guard start.count >= 3, end.count >= 3 else { return nil }
        func shape(_ power: [Double]) -> Shape {
            func median(_ values: ArraySlice<Int>) -> Double {
                let ordered = values.map { power[$0] }.sorted()
                return ordered[ordered.count / 2]
            }
            let levels = indices.map { power[$0] }.sorted()
            let trim = levels.count / 10
            let spread = 10 * log10(levels[levels.count - 1 - trim] / levels[trim])
            let change = 10 * log10(median(end) / median(start))
            // Require a local emphasis across three consecutive bins, not a click.
            var peak = levels[levels.count / 2] * 2
            var emphasis: Double?
            for i in 1..<(indices.count - 1) where indices[i + 1] - indices[i - 1] == 2 {
                let level = median(indices[(i - 1)...(i + 1)])
                if level > peak { peak = level; emphasis = (Double(indices[i]) + 0.5) / 20 }
            }
            return Shape(contrastDB: spread, changeDB: change, emphasisTime: emphasis)
        }
        return Self(singer: shape(voice), reference: shape(reference))
    }

    #if canImport(AVFoundation)
    /// Decode one second at a time, preserving time across different sample rates.
    /// Average channel energies rather than allowing opposite phases to cancel.
    static func power(url: URL) throws -> [Double] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard (8000...192000).contains(format.sampleRate), format.channelCount > 0,
              !format.isInterleaved, format.sampleRate.rounded() == format.sampleRate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate))
        else { throw PerformanceError.incompatible }
        let rate = Int(format.sampleRate)
        var powers: [Double] = []
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { throw PerformanceError.incompatible }
            for bin in 0..<20 {
                let start = bin * rate / 20, end = (bin + 1) * rate / 20
                guard end <= Int(buffer.frameLength) else { break }
                var power = 0.0
                for channel in 0..<Int(format.channelCount) {
                    var value: Float = 0
                    vDSP_measqv(data[channel].advanced(by: start), 1, &value, vDSP_Length(end - start))
                    power += Double(value)
                }
                powers.append(power / Double(format.channelCount))
            }
        }
        return powers
    }
    #endif
}