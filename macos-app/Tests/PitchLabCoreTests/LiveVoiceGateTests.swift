import Foundation
import Testing
@testable import PitchLabCore

@Suite("Live microphone gate")
struct LiveVoiceGateTests {
    @Test("Room hum, clicks, low confidence and changing noise do not draw notes")
    func quietRoom() {
        let gate = LiveVoiceGate(roomUntil: 0.4)
        var trace = [Float]()
        func feed(_ i: Int, _ hz: Float, _ power: Float, _ confidence: Float = 0.99) {
            gate.observe(.init(hz: hz, confidence: confidence, time: Double(i) / 50, power: power)) {
                trace.append($0.hz)
            }
        }
        for i in 0..<20 { feed(i, 120, i == 7 ? 0.1 : 0.0001) }
        for i in 20..<45 { feed(i, 120, 0.0002) }
        for i in 45..<60 { feed(i, 250, 0.002, 0.71) }
        for i in 60..<80 { feed(i, i.isMultiple(of: 2) ? 300 : 150, 0.002) }
        feed(80, 510, 0.1)
        feed(81, 0, 0, 0)
        #expect(trace.isEmpty)
        for i in 82..<86 { feed(i, 220, 0.001) }
        #expect(trace == [220, 220, 220, 220])
    }

    @Test("Confirm quiet singing and real jumps without delaying or flattening the onset")
    func voice() {
        let gate = LiveVoiceGate(roomUntil: 0)
        var trace = [LiveVoiceGate.Frame]()
        func feed(_ time: Double, _ hz: Float, _ confidence: Float = 0.95) {
            gate.observe(.init(hz: hz, confidence: confidence, time: time, power: 0.0000125)) { trace.append($0) }
        }
        feed(12.01, 220); feed(12.03, 222)
        #expect(trace.isEmpty)
        feed(12.05, 218); feed(12.07, 219, 0.75)
        feed(12.09, 440) // one isolated octave error
        feed(12.11, 221); feed(12.13, 220); feed(12.15, 218)
        #expect(trace.map(\.hz) == [220, 222, 218, 219, 221, 220, 218])
        #expect(trace.first?.time == 12.01)
        feed(12.17, 440); feed(12.19, 441); feed(12.21, 439)
        #expect(trace.suffix(3).map(\.time) == [12.17, 12.19, 12.21])
        feed(12.23, 0, 0); feed(12.25, 438); feed(12.27, 440)
        feed(12.4, 440); feed(12.42, .nan)
        #expect(trace.last?.time == 12.21)
    }

    #if canImport(Accelerate)
    @Test("Actual YIN windows reject room tone and retain sung tones", arguments: [44100, 48000])
    func syntheticMic(rate: Int) {
        let tracker = RealtimePitchTracker(sampleRate: Float(rate))
        let gate = LiveVoiceGate(roomUntil: 0.4)
        var trace = [LiveVoiceGate.Frame]()
        for offset in stride(from: 0, to: 2 * rate, by: 512) {
            let buffer = (offset..<(offset + 512)).map { index -> Float in
                let t = Double(index) / Double(rate)
                let voice = (0.9..<1.5).contains(t) ? 0.08 * sin(2 * Double.pi * 220 * t) : 0
                return Float(voice + 0.008 * sin(2 * Double.pi * 120 * t))
            }
            let estimate = buffer.withUnsafeBufferPointer { tracker.process(samples: $0.baseAddress!, count: $0.count) }
            guard tracker.didAnalyzeWindow else { continue }
            let center = Double(offset + 512 - tracker.bufferSize / 2) / Double(rate)
            gate.observe(.init(hz: estimate.f0, confidence: estimate.confidence, time: center, power: tracker.windowPower)) {
                trace.append($0)
            }
        }
        #expect(trace.count > 40)
        #expect(trace.allSatisfy { (0.87...1.53).contains($0.time) })
        #expect(trace.filter { abs($0.hz - 220) < 3 }.count > 40)
    }
    #endif
}