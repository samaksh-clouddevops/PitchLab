#if os(macOS)
import AVFoundation
import Foundation
import Testing
@testable import PitchLabCore

// Opt in by supplying the five independently verified recordings described in the README.
private let recordedSteps = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent(".build/comparison-fixtures", isDirectory: true)

@Suite("Locally recorded comparison")
struct RecordedComparisonTests {
    @Test("Real A3 controls and deliberately lower lyrics",
          .enabled(if: FileManager.default.fileExists(atPath: recordedSteps.path)))
    func recordedWords() throws {
        let song = UUID()
        func context(_ rate: Double) -> PracticeKeyContext {
            PracticeKeyContext(songID: song, phrases: ["held"], steps: 0, rate: rate,
                               tolerance: .beginner, mode: "Match", matchOctaves: false)
        }
        let note = NoteEvent(start_time: 0, end_time: 1, duration: 1, midi_note: 57,
                             fractional_midi: 57, note_name: "A3", frequency_hz: 220,
                             target_frequency_hz: 220, pitch_deviation_cents: 0, average_confidence: 1)
        var drill = try #require(GuidedComparison(context: context(1), notes: [note]))
        for step in ComparisonStep.allCases {
            let url = recordedSteps.appendingPathComponent("\(step.rawValue + 1).wav")
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            try #require(format.channelCount == 1 && format.sampleRate == 48000)
            try #require(abs(Double(file.length) / format.sampleRate - 1 / step.rate) < 0.05)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
            let tracker = RealtimePitchTracker(sampleRate: 48000, bufferSize: 2048)
            var contour: [(time: Double, f0: Double)] = []
            while file.framePosition < file.length {
                try file.read(into: buffer, frameCount: 1024)
                try #require(buffer.frameLength > 0)
                let samples = try #require(buffer.floatChannelData)
                let reading = tracker.process(samples: samples[0], count: Int(buffer.frameLength))
                if reading.confidence >= 0.65, reading.f0 > 0 {
                    let center = Double(file.framePosition - 1024) / format.sampleRate
                    contour.append((center * step.rate, Double(reading.f0)))
                }
            }
            var score = PitchScorer.evaluateAttempt(userContour: contour, targetNotes: [note], tolerance: .beginner)
            score.keyContext = context(step.rate)
            score.completedSelection = true
            score.comparison = drill.assess(score)
            if step == .fullSpeed {
                #expect(score.comparison?.report?.focus == .words)
            } else {
                let accepted = drill.advance(using: score)
                try #require(accepted)
            }
        }
    }
}
#endif