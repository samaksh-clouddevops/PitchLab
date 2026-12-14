import Foundation
import PitchLabCore

@main
struct PitchLabCliMain {
    static func main() async {
        print("PitchLab Swift Core Engine Initialized.")
        
        let tracker = RealtimePitchTracker(sampleRate: 48000.0, bufferSize: 2048)
        
        // Synthesize test 440.0 Hz sine wave in memory
        let count = 2048
        var testBuffer = [Float](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = Float(i) / 48000.0
            testBuffer[i] = 0.5 * sin(2.0 * .pi * 440.0 * t)
        }
        
        testBuffer.withUnsafeBufferPointer { ptr in
            let res = tracker.process(samples: ptr.baseAddress!, count: count)
            print("Real-time Tracker Benchmark on 440Hz: detected=\(res.f0) Hz, confidence=\(res.confidence)")
            let centsErr = PitchScorer.centsDeviation(userHz: Double(res.f0), refHz: 440.0)
            print("Cents error: \(String(format: "%.2f", centsErr)) cents")
        }
    }
}
