import Foundation
import Testing
#if canImport(AVFoundation)
import AVFoundation
#endif
@testable import PitchLabCore

@Suite("Full-song performance")
struct PerformanceTests {
    private let songID = UUID()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Performance-\(UUID())")
    private var database: URL { folder.appendingPathComponent("practice.sqlite3") }
    private var song: SongAnalysis {
        let phrases = [0.0, 1.0].map { start in
            let note = NoteEvent(start_time: start, end_time: start + 0.8, duration: 0.8,
                midi_note: 69, fractional_midi: 69, note_name: "A4", frequency_hz: 440,
                target_frequency_hz: 440, pitch_deviation_cents: 0, average_confidence: 1)
            return PracticePhrase(id: note.id, section: "Test", start_time: start, end_time: start + 0.8,
                                  duration: 0.8, note_count: 1, notes: [note])
        }
        return SongAnalysis(status: "success", separation_mode: "isolated_vocal", file_hash: "fixture",
            audio_path: "Synthetic.wav", original_mix_path: nil, vocal_stem: "voice", instrumental_stem: "backing",
            duration: 2, sample_rate: 8000, estimated_key: nil, estimated_bpm: nil, alternate_bpm: nil,
            beat_offset_seconds: nil, vocal_range: VocalRange(min_hz: 440, max_hz: 440), note_count: 2,
            phrase_count: 2, notes: phrases.flatMap(\.notes), phrases: phrases, pitch_contour: [], technique_markers: nil)
    }

    @Test("Media stalls invalidate the entire clock, even after playback catches up")
    func interrupted() throws {
        var clock = PerformanceClock()
        #expect(throws: PerformanceError.self) { try clock.songStart() }
        clock.observe(host: 10.25, media: 0.25)
        clock.observe(host: 12.01, media: 2)
        #expect(try clock.songStart() == 10)
        clock.observe(host: 13.2, media: 3)
        clock.observe(host: 14, media: 4)
        #expect(throws: PerformanceError.self) { try clock.songStart() }
        let large = PerformanceCapture(duration: 2000)
        #expect(throws: PerformanceError.self) { try large.prepare(sampleRate: 48_000) }
        let capture = PerformanceCapture(duration: 1)
        try capture.prepare(sampleRate: 8000)
        let block = [Float](repeating: 0, count: 3200)
        capture.append(block, frames: block.count, host: 10)
        capture.append(block, frames: block.count, host: 10.6)
        #expect(throws: PerformanceError.self) { try capture.finish(songStartHost: 10, timing: .init(milliseconds: 0)) }
        let disconnected = PerformanceCapture(duration: 1)
        try disconnected.prepare(sampleRate: 8000)
        disconnected.append(block, frames: block.count, host: 10)
        disconnected.append(block, frames: block.count, host: 10.4)
        #expect(throws: PerformanceError.self) { try disconnected.finish(songStartHost: 10, timing: .init(milliseconds: 0)) }
    }

    @Test("Trim warm-up, apply delay once, pad missing leading audio, clip safely", arguments: [-100, 100])
    func wave(delay: Int) throws {
        let capture = PerformanceCapture(duration: 1)
        try capture.prepare(sampleRate: 8000)
        var block = [Float](repeating: 0, count: 9600)
        block[1600 + delay * 8] = 1.5
        block[1601 + delay * 8] = .nan
        block[9599] = -1
        capture.append(block, frames: block.count, host: 10)
        let wav = try capture.finish(songStartHost: 10, timing: .init(milliseconds: delay))
        #expect(wav.count == 44 + 16000)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(Array(wav[24..<28]) == [64, 31, 0, 0])
        #expect(Array(wav[3244..<3248]) == [255, 127, 0, 0])
        #expect(wav[44..<3244].allSatisfy { $0 == 0 })
        #expect(wav[3248...].allSatisfy { $0 == 0 })
        #expect(throws: PerformanceError.self) { try capture.finish(songStartHost: 10, timing: .init(milliseconds: 0)) }
    }

    private func save(guide: Bool = false, first: Double = 440, second: Double = 466, silent: Bool = false) throws -> PracticeSession {
        let capture = PerformanceCapture(duration: 2)
        try capture.prepare(sampleRate: 8000)
        var pcm = [Float](repeating: 0, count: 18400)
        var contour: [PitchContourPoint] = []
        for (index, hz) in [first, second].enumerated() where !silent {
            let start = 2400 + index * 8000
            for i in 0..<6400 { pcm[start + i] = Float(0.5 * sin(2 * .pi * hz * Double(i) / 8000)) }
            for frame in 0..<40 {
                let t = 10.3 + Double(index) + Double(frame) * 0.02
                contour.append(PitchContourPoint(t: t, f0: hz, c: 1))
            }
        }
        capture.append(pcm, frames: pcm.count, host: 10)
        return try PracticeSessionStore(databaseURL: database).savePerformance(song: song, songID: songID,
            steps: 0, level: .intermediate, guide: guide, capture: capture, songStartHost: 10.2,
            timing: .init(milliseconds: 100), samples: contour)
    }

    @Test("Persist and remove only the selected recording; ordinary scores and other imports are isolated")
    func storage() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: PerformanceError.self) { try save(silent: true) }
        let take = try save()
        let store = try PracticeSessionStore(databaseURL: database)
        let library = try store.performances(fileHash: "fixture", songID: songID)
        #expect(library.map(\.id) == [take.id])
        #expect(try store.performances(fileHash: "fixture", songID: UUID()).isEmpty)
        let assets = try store.performanceAssets(try #require(library.first))
        #expect(assets.contour.count == 80)
        #expect(abs(assets.contour[0].t) < 0.00001)
        #expect(try Data(contentsOf: assets.voice).count == 32044)
        #expect(take.result.alignmentOffset == 0)
        var score = take.result
        score.keyContext = nil
        let ordinary = try store.save(songName: "Test", fileHash: "fixture", phraseName: "Practice", result: score)
        #expect(throws: PerformanceError.self) { try store.deletePerformance(ordinary) }
        try store.deletePerformance(take)
        #expect(!FileManager.default.fileExists(atPath: assets.voice.deletingLastPathComponent().path))
        #expect(try store.recentSessions().map(\.id) == [ordinary.id])
    }

    @Test("Repeated A4 occurrences keep distinct seeks; only matching guide settings earn comparisons")
    func comparison() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let older = try save(first: 466)
        let guided = try save(guide: true)
        let take = try save()
        let report = try PerformanceReview(phrases: song.phrases, session: take, previous: older)
        #expect(report.issues.map(\.phrase) == [1])
        #expect(report.issues.first?.seekTime == 0.6)
        #expect(report.weakest?.id == 1)
        #expect(report.strongest?.id == 0)
        #expect(report.improvement?.id == 0)
        #expect(!PerformanceReview.comparable(take, take))
        let other = try PerformanceReview(phrases: song.phrases, session: take, previous: guided)
        #expect(other.previous == nil && other.improvement == nil)
        #expect(throws: PerformanceError.self) {
            try PerformanceReview(phrases: Array(song.phrases.reversed()), session: take, previous: nil)
        }
    }

    #if canImport(AVFoundation)
    @Test("AVFoundation can reopen the saved two-second mono vocal without the recorder's pre-roll")
    func nativePlaybackAsset() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try save()
        let assets = try PracticeSessionStore(databaseURL: database).performanceAssets(take)
        let power = try VocalDynamics.power(url: assets.voice)
        try #require(power.count == 40)
        #expect(abs(power[0] - 0.125) < 0.001)
        #expect(power[18] == 0)
        #expect(abs(power[20] - 0.125) < 0.002)
        let file = try AVAudioFile(forReading: assets.voice)
        #expect(file.length == 16000)
        #expect(file.processingFormat.channelCount == 1)
        #expect(file.processingFormat.sampleRate == 8000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000))
        try file.read(into: buffer)
        let pcm = try #require(buffer.floatChannelData)[0]
        #expect(abs(pcm[4] - 0.49114) < 0.001)
        #expect(pcm[7200] == 0)
        #expect(abs(pcm[8004]) > 0.45)
    }
    #endif
}