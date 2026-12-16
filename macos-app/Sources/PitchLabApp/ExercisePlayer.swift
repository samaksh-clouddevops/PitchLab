import Foundation
import SwiftUI
import PitchLabCore

/// Owns only the sheet's audio. A late tap callback cannot cross into a new
/// repetition or the song, even when the sheet closes during the count-in.
@MainActor
final class ExercisePlayer: ObservableObject {
    @Published private(set) var exercise: CorrectiveExercise
    @Published private(set) var contour: [(time: Double, f0: Double)] = []
    @Published private(set) var message: String?
    @Published private(set) var start: Double?
    private(set) var listening = false
    private let audio = AudioEngineManager()
    private var ticket = UUID()
    private var completion: Task<Void, Never>?
    private var guidance = LivePitchGuidance()

    init(exercise: CorrectiveExercise) { self.exercise = exercise }

    func begin(practice: Bool) {
        guard start == nil, !practice || !exercise.complete else { return }
        let current = UUID()
        ticket = current
        contour.removeAll(keepingCapacity: true)
        message = nil
        guidance = LivePitchGuidance()
        let defaults = UserDefaults.standard
        let output = defaults.string(forKey: "pitchlab.audioOutputUID") ?? ""
        let duration = exercise.duration
        let anchor: Double
        let tail: Double
        do {
            if practice {
                let input = defaults.string(forKey: "pitchlab.audioInputUID") ?? ""
                try audio.selectInputDevice(uniqueID: input)
                let key = AudioDeviceManager.timingKey(input: input, output: output)
                let timing = PracticeCaptureTiming(milliseconds: defaults.integer(forKey: key))
                let notes = exercise.notes
                audio.onLivePitchSampleDetected = { [weak self] hz, confidence, sample in
                    guard hz.isFinite, hz > 0, confidence >= 0.65 else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.ticket == current, let start = self.start,
                              let time = timing.songTime(sample: sample, anchorHost: start, anchorMedia: 0,
                                                         rate: 1, startedAt: start, end: duration) else { return }
                        self.contour.append((time, Double(hz)))
                        let cue = PitchScorer.guidance(at: time, userHz: Double(hz), notes: notes,
                                                       reference: [], tolerance: self.exercise.level, matchOctaves: false)
                        self.guidance.observe(cue, at: sample)
                    }
                }
                try audio.startLiveInputMonitoring(channel: defaults.integer(forKey: "pitchlab.inputChannel"))
                anchor = ProcessInfo.processInfo.systemUptime
                tail = max(0, Double(timing.milliseconds) / 1000) + 0.1
            } else {
                try audio.selectMetronomeOutputDevice(uniqueID: output)
                anchor = try audio.previewExercise(exercise)
                tail = 0
            }
        } catch {
            stop()
            message = error.localizedDescription
            return
        }
        listening = practice
        start = anchor
        let delay = max(0, anchor + duration + tail - ProcessInfo.processInfo.systemUptime)
        completion = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, ticket == current else { return }
            stop()
            guard practice else { return }
            let speed = exercise.speed
            if exercise.record(contour) == nil {
                message = "Not counted. Check your microphone and sing at least 60% of each bar."
            } else if speed != exercise.speed {
                // The previous trace no longer shares this roll's time axis.
                contour.removeAll()
            }
        }
    }

    func stop() {
        ticket = UUID()
        completion?.cancel()
        completion = nil
        audio.stop()
        audio.onLivePitchSampleDetected = nil
        audio.stopMetronome()
        listening = false
        start = nil
    }

    func retry() {
        guard start == nil else { return }
        exercise.retryLast()
        contour.removeAll()
        message = nil
    }

    func status(at now: Double, notes: [NoteEvent]) -> String {
        guard let start else {
            return exercise.complete ? "Ready to retest the song." : "Two visual beats, then follow the bars. Practice is unaccompanied."
        }
        let elapsed = max(0, now - start)
        let action = listening ? "Sing" : "Listen"
        if elapsed < 2 * exercise.beat { return "\(action) in \(elapsed < exercise.beat ? 2 : 1)…" }
        guard let note = notes.first(where: { $0.start_time <= elapsed && elapsed < $0.end_time }) else { return "Rest" }
        guard listening, case .cue(let cue) = guidance.state(at: now), cue.noteStart == note.start_time else {
            return "\(action) · \(note.note_name)"
        }
        let hint = cue.direction == .inTune ? "In tune" : (cue.direction == .higher ? "Aim higher" : "Aim lower")
        return "\(note.note_name) · \(hint)"
    }
}