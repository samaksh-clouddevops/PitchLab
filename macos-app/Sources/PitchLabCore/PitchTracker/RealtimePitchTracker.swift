import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Low-latency YIN tracker. Input tap buffers are accumulated into a fixed-size
/// rolling window so devices that deliver smaller chunks still produce readings.
public final class RealtimePitchTracker: @unchecked Sendable {
    public let sampleRate: Float
    public let bufferSize: Int
    private let minFrequency: Float = 65.0
    private let maxFrequency: Float = 1050.0
    private let minPeriod: Int
    private let maxPeriod: Int
    private let hopSize: Int
    private var ringBuffer: [Float]
    private var analysisBuffer: [Float]
    private var differenceScratch: [Float]
    private var differenceBuffer: [Float]
    private var cmndfBuffer: [Float]
    private var writeIndex = 0
    private var samplesAvailable = 0
    private var samplesSinceAnalysis = 0
    /// Read only by the serial analysis consumer.
    private(set) var windowPower: Float = 0
    private(set) var didAnalyzeWindow = false

    public init(sampleRate: Float = 48000.0, bufferSize: Int = 2048) {
        self.sampleRate = sampleRate
        self.bufferSize = max(512, bufferSize)
        self.minPeriod = max(1, Int(sampleRate / maxFrequency))
        self.maxPeriod = min(max(512, bufferSize) / 2, Int(sampleRate / minFrequency))
        self.hopSize = max(1, max(512, bufferSize) / 4)
        self.ringBuffer = [Float](repeating: 0, count: max(512, bufferSize))
        self.analysisBuffer = [Float](repeating: 0, count: max(512, bufferSize))
        self.differenceScratch = [Float](repeating: 0, count: max(512, bufferSize) / 2)
        self.differenceBuffer = [Float](repeating: 0, count: min(max(512, bufferSize) / 2, Int(sampleRate / minFrequency)) + 1)
        self.cmndfBuffer = [Float](repeating: 0, count: min(max(512, bufferSize) / 2, Int(sampleRate / minFrequency)) + 1)
    }

    /// Split large or uneven device blocks exactly at the next analysis boundary.
    var framesUntilAnalysis: Int {
        samplesAvailable < bufferSize ? bufferSize - samplesAvailable : hopSize - samplesSinceAnalysis
    }

    func reset() {
        writeIndex = 0
        samplesAvailable = 0
        samplesSinceAnalysis = 0
        windowPower = 0
        didAnalyzeWindow = false
    }

    /// Accepts any positive chunk length. Returns a new estimate after each hop,
    /// and silence between hops so callers don't duplicate stale readings.
    public func process(samples: UnsafePointer<Float>, count: Int) -> (f0: Float, confidence: Float) {
        windowPower = 0
        didAnalyzeWindow = false
        guard count > 0 else { return (0, 0) }
        let retained = min(count, bufferSize)
        let source = samples.advanced(by: count - retained)
        let first = min(retained, bufferSize - writeIndex)
        ringBuffer.withUnsafeMutableBufferPointer { storage in
            let base = storage.baseAddress!
            base.advanced(by: writeIndex).update(from: source, count: first)
            if first < retained { base.update(from: source.advanced(by: first), count: retained - first) }
        }
        writeIndex = (writeIndex + retained) % bufferSize
        samplesAvailable = min(bufferSize, samplesAvailable + retained)
        samplesSinceAnalysis += count
        guard samplesAvailable == bufferSize, samplesSinceAnalysis >= hopSize else { return (0, 0) }
        samplesSinceAnalysis %= hopSize
        didAnalyzeWindow = true

        // writeIndex points to the oldest sample once the ring is full.
        ringBuffer.withUnsafeBufferPointer { storage in
            analysisBuffer.withUnsafeMutableBufferPointer { ordered in
                let input = storage.baseAddress!, output = ordered.baseAddress!
                output.update(from: input.advanced(by: writeIndex), count: bufferSize - writeIndex)
                if writeIndex > 0 { output.advanced(by: bufferSize - writeIndex).update(from: input, count: writeIndex) }
            }
        }
        return analyzeWindow()
    }

    private func analyzeWindow() -> (f0: Float, confidence: Float) {
        let rms = analysisBuffer.withUnsafeBufferPointer { pointer -> Float in
            guard let base = pointer.baseAddress else { return 0 }
            var value: Float = 0
            #if canImport(Accelerate)
            vDSP_rmsqv(base, 1, &value, vDSP_Length(bufferSize))
            #else
            for i in 0..<bufferSize { value += base[i] * base[i] }
            value = sqrt(value / Float(bufferSize))
            #endif
            return value
        }
        windowPower = rms * rms
        // Laptop and headset mic gain varies widely. Let quieter vocals reach
        // YIN; the periodicity/confidence checks below still reject most noise.
        guard rms >= 0.0025 else { return (0, 0) }

        let n = bufferSize / 2
        analysisBuffer.withUnsafeBufferPointer { input in
            differenceScratch.withUnsafeMutableBufferPointer { scratch in
                guard let base = input.baseAddress, let scratchBase = scratch.baseAddress else { return }
                // Normalization below needs every lag, even outside the search range.
                for tau in 1...maxPeriod {
                    var difference: Float = 0
                    #if canImport(Accelerate)
                    vDSP_vsub(base.advanced(by: tau), 1, base, 1, scratchBase, 1, vDSP_Length(n))
                    vDSP_svesq(scratchBase, 1, &difference, vDSP_Length(n))
                    #else
                    for i in 0..<n {
                        let delta = base[i] - base[i + tau]
                        difference += delta * delta
                    }
                    #endif
                    differenceBuffer[tau] = difference
                }
            }
        }

        cmndfBuffer[0] = 1
        var runningSum: Float = 0
        for tau in 1...maxPeriod {
            runningSum += differenceBuffer[tau]
            cmndfBuffer[tau] = runningSum > 0 ? differenceBuffer[tau] / (runningSum / Float(tau)) : 1
        }

        let threshold: Float = 0.20
        var bestTau = 0
        for tau in minPeriod..<maxPeriod where cmndfBuffer[tau] < threshold {
            var localTau = tau
            while localTau + 1 < maxPeriod && cmndfBuffer[localTau + 1] < cmndfBuffer[localTau] { localTau += 1 }
            bestTau = localTau
            break
        }
        if bestTau == 0 {
            var minValue: Float = 1
            for tau in minPeriod..<maxPeriod where cmndfBuffer[tau] < minValue {
                minValue = cmndfBuffer[tau]
                bestTau = tau
            }
            if minValue > 0.40 { return (0, 0) }
        } else {
            // As in the offline tracker, reject a half-cycle match only when
            // twice the lag is a substantially better local minimum.
            let first = cmndfBuffer[bestTau]
            let doubled = 2 * bestTau
            let radius = max(2, doubled / 50)
            let left = doubled - radius
            let right = min(maxPeriod - 1, doubled + radius)
            if first >= 0.025, left > bestTau, left <= right {
                var longer = left
                for lag in left...right where cmndfBuffer[lag] < cmndfBuffer[longer] {
                    longer = lag
                }
                let value = cmndfBuffer[longer]
                if value <= first * 0.4, first - value >= 0.025,
                   value <= cmndfBuffer[longer - 1], value <= cmndfBuffer[longer + 1] {
                    bestTau = longer
                }
            }
        }
        guard bestTau > 0 else { return (0, 0) }

        var interpolatedTau = Float(bestTau)
        if bestTau < maxPeriod {
            let s0 = cmndfBuffer[bestTau - 1]
            let s1 = cmndfBuffer[bestTau]
            let s2 = cmndfBuffer[bestTau + 1]
            let denominator = 2 * (s0 - 2 * s1 + s2)
            if abs(denominator) > 1e-6 { interpolatedTau += (s0 - s2) / denominator }
        }

        let detectedF0 = sampleRate / interpolatedTau
        let confidence = max(0, min(1, 1 - cmndfBuffer[bestTau]))
        guard detectedF0 >= minFrequency, detectedF0 <= maxFrequency else { return (0, 0) }
        return (detectedF0, confidence)
    }
}
