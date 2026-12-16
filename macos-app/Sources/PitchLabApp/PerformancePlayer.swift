import AVFoundation
import SwiftUI
import PitchLabCore

@MainActor
final class PerformancePlayer: ObservableObject {
    enum Phase { case library, loading, recording, saving, reviewing }
    let song: SongAnalysis
    let songID: UUID
    let steps: Int
    let level: SkillLevel
    let playback = PracticePlaybackController()
    @Published private(set) var phase = Phase.library
    @Published private(set) var takes: [PracticeSession] = []
    @Published private(set) var selected: PracticeSession?
    @Published private(set) var review: PerformanceReview?
    private(set) var reviewAssets: PerformanceAssets?
    @Published private(set) var message: String?
    let layout: PianoRollLayout
    private(set) var trace = PianoRollTrace()
    private let audio = AudioEngineManager()
    private var operation: Task<Void, Never>?
    private var samples: [PitchContourPoint] = []
    private var clock = PerformanceClock()
    private var ticket = UUID()

    init(song: SongAnalysis, songID: UUID, steps: Int, level: SkillLevel) {
        self.song = song
        self.songID = songID
        self.steps = steps
        self.level = level
        layout = PianoRollLayout(notes: song.phrases.flatMap(\.notes), pitchContour: song.pitch_contour)
    }

    func stop() {
        ticket = UUID()
        operation?.cancel()
        operation = nil
        stopInput()
        playback.stop()
        samples = []
        trace = PianoRollTrace()
        selected = nil
        review = nil
        reviewAssets = nil
        phase = .library
    }

    private func stopInput() {
        audio.stop()
        audio.onLivePitchSampleDetected = nil
        playback.performanceTick = nil
        playback.captureTiming = nil
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        stop()
        message = nil
        phase = .loading
        operation = Task {
            do {
                try Task.checkCancellation()
                try await action()
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                message = error.localizedDescription
            }
        }
    }

    func refresh(deleting take: PracticeSession? = nil) {
        run { [self] in
            let list = try await Task.detached(priority: .userInitiated) { [song, songID] in
                let store = try PracticeSessionStore()
                if let take { try store.deletePerformance(take) }
                return try store.performances(fileHash: song.file_hash, songID: songID)
            }.value
            try Task.checkCancellation()
            takes = list
            phase = .library
        }
    }

    private func load(guide: Bool, voice: URL? = nil) async throws {
        playback.setOutputDevice(uniqueID: UserDefaults.standard.string(forKey: "pitchlab.audioOutputUID"))
        try await playback.load(vocalURL: URL(fileURLWithPath: song.vocal_stem),
            instrumentalURL: URL(fileURLWithPath: song.instrumental_stem), vocalsEnabled: guide,
            instrumentalEnabled: song.separation_mode != "isolated_vocal", recordingURL: voice)
        try Task.checkCancellation()
        guard abs(playback.duration - song.duration) < 0.5 else { throw PerformanceError.incompatible }
    }

    func record(guide: Bool) {
        run { [self] in
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw NSError(domain: "PitchLabAudio", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Allow PitchLab microphone access in System Settings → Privacy & Security."])
            }
            try Task.checkCancellation()
            try await load(guide: guide)
            let defaults = UserDefaults.standard
            let input = defaults.string(forKey: "pitchlab.audioInputUID") ?? ""
            let output = defaults.string(forKey: "pitchlab.audioOutputUID") ?? ""
            let key = AudioDeviceManager.timingKey(input: input, output: output)
            let timing = PracticeCaptureTiming(milliseconds: defaults.integer(forKey: key))
            try audio.selectInputDevice(uniqueID: input)
            let capture = PerformanceCapture(duration: playback.duration)
            let current = ticket
            clock = PerformanceClock()
            playback.performanceTick = { [weak self] host, media in self?.clock.observe(host: host, media: media) }
            playback.captureTiming = timing
            audio.onLivePitchSampleDetected = { [weak self] hz, confidence, host in
                guard hz.isFinite, hz > 0, confidence >= 0.65 else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket == current, self.phase == .recording else { return }
                    self.samples.append(PitchContourPoint(t: host, f0: Double(hz), c: Double(confidence)))
                }
            }
            try audio.startLiveInputMonitoring(channel: defaults.integer(forKey: "pitchlab.inputChannel"), recording: capture)
            phase = .recording
            try await Task.sleep(for: .seconds(AudioEngineManager.roomToneSeconds))
            try Task.checkCancellation()
            try await playOnce()
            await audio.flushPitch()
            try Task.checkCancellation()
            stopInput()
            phase = .saving
            let origin = try clock.songStart()
            let take = try await Task.detached(priority: .userInitiated) { [song, songID, steps, level, samples] in
                try PracticeSessionStore().savePerformance(song: song, songID: songID, steps: steps, level: level,
                    guide: guide, capture: capture, songStartHost: origin, timing: timing, samples: samples)
            }.value
            try Task.checkCancellation()
            samples = []
            takes.insert(take, at: 0)
            try await open(take)
        }
    }

    private func playOnce() async throws {
        let passes = playback.completedPasses
        playback.play(range: 0...playback.duration, from: 0)
        // AVPlayer drives the clock. This watchdog also catches a failed seek or
        // a disconnected output that stops producing periodic time callbacks.
        var last = 0.0, stalled = 0
        while playback.completedPasses == passes {
            try await Task.sleep(for: .milliseconds(200))
            if playback.completedPasses != passes { break }
            stalled = playback.currentTime > last ? 0 : stalled + 1
            last = playback.currentTime
            guard playback.isPlaying, !playback.playbackFailed, !clock.interrupted, stalled < 20
            else { throw PerformanceError.interrupted }
        }
        // Allow the final tap to arrive. The playback controller already waits
        // for a positive device offset plus 100 ms before completing a pass.
        let tail = (playback.captureTiming?.milliseconds ?? 0) > 0 ? 50 : 150
        try await Task.sleep(for: .milliseconds(tail))
        try Task.checkCancellation()
    }

    func review(_ take: PracticeSession) {
        run { [self] in try await open(take) }
    }

    private func open(_ take: PracticeSession) async throws {
        guard take.result.keyContext?.steps == steps, let index = takes.firstIndex(where: { $0.id == take.id })
        else { throw PerformanceError.incompatible }
        let previous = takes.dropFirst(index + 1).first { PerformanceReview.comparable(take, $0) }
        let report = try PerformanceReview(phrases: song.phrases, session: take, previous: previous)
        let savedLevel = take.result.keyContext.flatMap { SkillLevel(rawValue: $0.tolerance) } ?? level
        let (assets, display) = try await Task.detached(priority: .userInitiated) { [layout, song] in
            let assets = try PracticeSessionStore().performanceAssets(take)
            let display = PianoRollTrace(recorded: assets.contour, layout: layout,
                                         reference: song.pitch_contour, level: savedLevel)
            return (assets, display)
        }.value
        try Task.checkCancellation()
        playback.stop()
        try await load(guide: false, voice: assets.voice)
        playback.setReviewTracks(voice: true, guide: false, backing: song.separation_mode != "isolated_vocal")
        trace = display
        reviewAssets = assets
        selected = take
        review = report
        phase = .reviewing
    }
}