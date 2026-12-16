import AVFoundation
import Combine
import SwiftUI
import PitchLabCore

/// Main-actor playback state for phrase-guided practice.
@MainActor
final class PracticePlaybackController: ObservableObject {
    @Published private var clock = PhrasePlaybackClock()
    var currentTime: Double { clock.time }
    var isPlaying: Bool { clock.isPlaying }
    var isAdvancing: Bool { isPlaying && !clock.isSeeking && player.rate > 0 }
    @Published private(set) var duration: Double = 0
    @Published private(set) var loadedURL: URL?
    @Published private(set) var completedPasses = 0
    @Published var rate: Double = 1

    var captureTiming: PracticeCaptureTiming?
    weak var practiceInput: AudioEngineManager?
    var performanceTick: ((_ host: Double, _ media: Double) -> Void)?
    var playbackFailed: Bool { player.currentItem?.status == .failed || player.status == .failed }
    private var startedAt = Double.infinity
    private var finalAnchor: (host: Double, media: Double, rate: Double)?
    private var pendingCompletion: Task<Void, Never>?
    private var endObserver: AnyCancellable?

    private func cancelCompletion() {
        endObserver = nil
        pendingCompletion?.cancel()
        pendingCompletion = nil
        finalAnchor = nil
        startedAt = .infinity
    }

    private let player = AVPlayer()
    private var notePlayer: AVPlayer?
    private let previewPlayer = VocalPreviewPlayer()
    private var previewTask: Task<Void, Never>?
    private var previewID: UUID?
    private var timeObserver: Any?
    private var loopRange: ClosedRange<Double>?
    private var repeatsPhrase = false
    private var stepSpeed = false
    private var loadedStemKey: [StemVersion?]?
    private static var stems: [(StemVersion, AVURLAsset)] = []
    private var loadID = UUID()

    // Keep AVFoundation's loaded tracks/durations, not a mutable mix or player item.
    private static func asset(_ url: URL, version: StemVersion) -> AVURLAsset {
        if let index = stems.firstIndex(where: { $0.0 == version }) {
            let hit = stems.remove(at: index)
            stems.append(hit)
            return hit.1
        }
        let asset = AVURLAsset(url: url)
        stems.append((version, asset))
        if stems.count > 18 { stems.removeFirst() }
        return asset
    }
    private var vocalTrack: AVMutableCompositionTrack?
    private var instrumentalTrack: AVMutableCompositionTrack?
    private var mixTrack: AVMutableCompositionTrack?
    private var recordingTrack: AVMutableCompositionTrack?
    private var recordingEnabled = true
    private var vocalsEnabled = true
    private var instrumentalEnabled = true

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // The callback time can predate a seek or a busy render pass.
                self?.updateTime()
            }
        }
    }

    func load(url: URL) {
        loadID = UUID()
        guard loadedURL != url || loadedStemKey != nil else { return }
        stopNotePreview()
        cancelCompletion()
        player.pause()
        clock.reset()
        loopRange = nil
        loadedStemKey = nil
        vocalTrack = nil
        instrumentalTrack = nil
        mixTrack = nil
        recordingTrack = nil
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .spectral
        player.replaceCurrentItem(with: item)
        loadedURL = url
        duration = 0
    }

    /// Load the separated vocal and backing tracks in one shared media clock.
    /// Each source remains independently switchable without restarting playback.
    func load(vocalURL: URL, instrumentalURL: URL, originalURL: URL? = nil, vocalsEnabled: Bool,
              instrumentalEnabled: Bool, recordingURL: URL? = nil) async throws {
        self.vocalsEnabled = vocalsEnabled
        self.instrumentalEnabled = instrumentalEnabled
        let request = UUID()
        loadID = request
        let voice = try StemVersion(vocalURL.path)
        let backing = try StemVersion(instrumentalURL.path)
        let original = try originalURL.map { try StemVersion($0.path) }
        let key = [voice, backing, original, try recordingURL.map { try StemVersion($0.path) }]
        if loadedStemKey == key {
            setStemPlayback(vocalsEnabled: vocalsEnabled, instrumentalEnabled: instrumentalEnabled)
            return
        }

        stopNotePreview()
        let vocalAsset = Self.asset(vocalURL, version: voice)
        let instrumentalAsset = Self.asset(instrumentalURL, version: backing)
        let vocalSources = try await vocalAsset.loadTracks(withMediaType: .audio)
        let instrumentalSources = try await instrumentalAsset.loadTracks(withMediaType: .audio)
        guard let vocalSource = vocalSources.first, let instrumentalSource = instrumentalSources.first else {
            throw NSError(domain: "PitchLabPlayback", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "The vocal or instrumental stem has no playable audio track. Reanalyze the song and try again."])
        }
        let vocalDuration = try await vocalAsset.load(.duration).seconds
        let instrumentalDuration = try await instrumentalAsset.load(.duration).seconds
        let durations = [vocalDuration, instrumentalDuration].filter { $0.isFinite && $0 > 0 }
        guard let duration = durations.min() else {
            throw NSError(domain: "PitchLabPlayback", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The separated song tracks have no valid duration."])
        }

        let composition = AVMutableComposition()
        guard let vocalTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let instrumentalTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "PitchLabPlayback", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "PitchLab could not prepare the separate song tracks."])
        }
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 60000))
        try vocalTrack.insertTimeRange(range, of: vocalSource, at: .zero)
        try instrumentalTrack.insertTimeRange(range, of: instrumentalSource, at: .zero)

        // With both switches on, use the original stereo signal, not a lossy sum of stems.
        var originalTrack: AVMutableCompositionTrack?
        if let originalURL, let original {
            let asset = Self.asset(originalURL, version: original)
            if let source = try await asset.loadTracks(withMediaType: .audio).first,
               let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let length = try await asset.load(.duration)
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
                originalTrack = track
            }
        }

        var recorded: AVMutableCompositionTrack?
        if let recordingURL {
            let asset = AVURLAsset(url: recordingURL)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw PerformanceError.incompatible }
            let length = try await asset.load(.duration)
            guard abs(length.seconds - duration) < 0.05 else { throw PerformanceError.incompatible }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
            recorded = track
        }
        try Task.checkCancellation()
        guard request == loadID else { throw CancellationError() }
        self.recordingTrack = recorded
        self.recordingEnabled = true
        self.mixTrack = originalTrack
        self.vocalTrack = vocalTrack
        self.instrumentalTrack = instrumentalTrack
        loadedStemKey = key
        loadedURL = vocalURL
        cancelCompletion()
        player.pause()
        let position = currentTime
        clock.reset()
        loopRange = nil
        let item = AVPlayerItem(asset: composition)
        player.replaceCurrentItem(with: item)
        item.audioTimePitchAlgorithm = .spectral
        // `load` suspends while AVFoundation opens both stems. A switch may
        // change during that wait, so apply the latest requested state here.
        applyStemLevels(to: item)
        self.duration = duration
        if position > 0 { seek(to: position) }
    }

    func setStemPlayback(vocalsEnabled: Bool, instrumentalEnabled: Bool) {
        self.vocalsEnabled = vocalsEnabled
        self.instrumentalEnabled = instrumentalEnabled
        guard let item = player.currentItem,
              vocalTrack != nil || instrumentalTrack != nil else { return }
        applyStemLevels(to: item)
    }

    func setReviewTracks(voice: Bool, guide: Bool, backing: Bool) {
        recordingEnabled = voice
        setStemPlayback(vocalsEnabled: guide, instrumentalEnabled: backing)
    }

    private func applyStemLevels(to item: AVPlayerItem) {
        let mix = AVMutableAudioMix()
        var parameters: [AVAudioMixInputParameters] = []
        let useMix = mixTrack != nil && vocalsEnabled && instrumentalEnabled
        if let recordingTrack {
            let recorded = AVMutableAudioMixInputParameters(track: recordingTrack)
            recorded.setVolume(recordingEnabled ? 1 : 0, at: .zero)
            parameters.append(recorded)
        }
        if let mixTrack {
            let original = AVMutableAudioMixInputParameters(track: mixTrack)
            original.setVolume(useMix ? 1 : 0, at: .zero)
            parameters.append(original)
        }
        if let vocalTrack {
            let vocalParameters = AVMutableAudioMixInputParameters(track: vocalTrack)
            vocalParameters.setVolume(vocalsEnabled && !useMix ? 1 : 0, at: .zero)
            parameters.append(vocalParameters)
        }
        if let instrumentalTrack {
            let instrumentalParameters = AVMutableAudioMixInputParameters(track: instrumentalTrack)
            instrumentalParameters.setVolume(instrumentalEnabled && !useMix ? 1 : 0, at: .zero)
            parameters.append(instrumentalParameters)
        }
        mix.inputParameters = parameters
        item.audioMix = mix
    }

    func setOutputDevice(uniqueID: String?) {
        stopNotePreview()
        player.audioOutputDeviceUniqueID = uniqueID?.isEmpty == false ? uniqueID : nil
    }

    /// Audition a note on the current vocal stem without moving the practice
    /// playhead, changing track switches, or completing a scored pass.
    func previewNote(_ note: NoteEvent, vocalURL: URL) {
        guard !isPlaying, note.end_time > note.start_time else { return }
        previewVocal(vocalURL, range: max(0, note.start_time - 0.15)...note.end_time)
    }

    func previewVocal(_ vocalURL: URL, range: ClosedRange<Double>) {
        guard !isPlaying else { return }
        stopNotePreview()
        let ticket = UUID()
        previewID = ticket
        previewTask = Task { [weak self] in
            var clip: VocalPreview?
            if self?.rate == 1 { clip = try? await VocalPreview.read(vocalURL, range: range) }
            guard let self, !Task.isCancelled, previewID == ticket, !isPlaying else { return }
            if rate == 1, let clip {
                do {
                    try previewPlayer.play(clip, output: player.audioOutputDeviceUniqueID)
                    return
                } catch { previewPlayer.stop() }
            }
            streamPreview(vocalURL, range: range, ticket: ticket)
        }
    }

    /// Preserve spectral time stretching for slower speeds and stream long clips.
    private func streamPreview(_ vocalURL: URL, range: ClosedRange<Double>, ticket: UUID) {
        let item = AVPlayerItem(url: vocalURL)
        item.audioTimePitchAlgorithm = .spectral
        item.forwardPlaybackEndTime = CMTime(seconds: range.upperBound, preferredTimescale: 60000)
        let preview = AVPlayer(playerItem: item)
        preview.audioOutputDeviceUniqueID = player.audioOutputDeviceUniqueID
        notePlayer = preview
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 60000)
        preview.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, finished, self.previewID == ticket, !self.isPlaying else { return }
                self.notePlayer?.playImmediately(atRate: Float(self.rate))
            }
        }
    }

    func stopNotePreview() {
        previewID = nil
        previewTask?.cancel()
        previewTask = nil
        previewPlayer.stop()
        notePlayer?.pause()
        notePlayer = nil
    }

    func play(range: ClosedRange<Double>, repeats: Bool = false, from position: Double? = nil,
              stepSpeed: Bool = false) {
        guard player.currentItem != nil else { return }
        loopRange = range
        repeatsPhrase = repeats
        self.stepSpeed = stepSpeed
        let start = position ?? currentTime
        let end = duration > 0 ? min(duration, range.upperBound) : range.upperBound
        seek(to: start >= range.lowerBound && start < end ? start : range.lowerBound, play: true)
    }

    /// Update repeat behavior without requiring the user to stop and restart.
    func setRepeatsPhrase(_ repeats: Bool) {
        repeatsPhrase = repeats
    }

    func pause() {
        clock.update(mediaTime: displayTime())
        cancelCompletion()
        stopNotePreview()
        player.pause()
        clock.pause()
    }

    func stop() {
        cancelCompletion()
        stopNotePreview()
        player.pause()
        clock.reset()
        loopRange = nil
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// While dragging, hold the audio and ignore old callbacks. Only the release
    /// commits the seek, after the app has selected the correct phrase range.
    func previewSeek(to seconds: Double) {
        guard seconds.isFinite else { return }
        cancelCompletion()
        stopNotePreview()
        let resume = isPlaying
        player.pause()
        _ = clock.beginSeek(to: seconds, play: resume)
    }

    func seek(to seconds: Double) {
        seek(to: seconds, play: isPlaying)
    }

    private func seek(to seconds: Double, play: Bool) {
        guard seconds.isFinite, let item = player.currentItem else { return }
        cancelCompletion()
        stopNotePreview()
        let clamped = min(max(0, seconds), duration > 0 ? duration : max(seconds, 0))
        player.pause()
        let ticket = clock.beginSeek(to: clamped, play: play)
        // Bound the audio itself. A delayed main-queue callback must not let
        // the next phrase sound while the roll still shows this selection.
        item.forwardPlaybackEndTime = .invalid
        if play, let loopRange {
            item.forwardPlaybackEndTime = CMTime(seconds: loopRange.upperBound, preferredTimescale: 60000)
            endObserver = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.updateTime(reachedEnd: true) }
        }
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.clock.finishSeek(ticket, finished: finished) else { return }
                self.startedAt = ProcessInfo.processInfo.systemUptime
                self.player.playImmediately(atRate: Float(self.rate))
            }
        }
    }

    /// Called by the display timeline without publishing another view update.
    func displayTime() -> Double {
        guard isPlaying, !clock.isSeeking, finalAnchor == nil, let loopRange else { return currentTime }
        let end = duration > 0 ? min(duration, loopRange.upperBound) : loopRange.upperBound
        return clock.displayTime(mediaTime: player.currentTime().seconds, end: end)
    }

    /// Read AVPlayer's media clock directly for capture alignment. `currentTime`
    /// is intentionally updated at display cadence and can lag by one UI tick.
    func currentMediaTime() -> Double {
        guard !clock.isSeeking else { return currentTime }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : currentTime
    }

    func captureTime(for sample: Double) -> Double? {
        guard let captureTiming, let loopRange, isAdvancing || finalAnchor != nil else { return nil }
        let anchor = finalAnchor ?? (host: ProcessInfo.processInfo.systemUptime, media: currentMediaTime(), rate: rate)
        return captureTiming.songTime(sample: sample, anchorHost: anchor.host, anchorMedia: anchor.media,
            rate: anchor.rate, startedAt: startedAt, end: loopRange.upperBound)
    }

    func setRate(_ newRate: Double) {
        rate = min(1.0, max(0.65, newRate))
        if isPlaying && !clock.isSeeking && finalAnchor == nil { player.rate = Float(rate) }
    }

    private func updateTime(reachedEnd: Bool = false) {
        guard isPlaying, !clock.isSeeking, finalAnchor == nil, let loopRange else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return }
        if seconds > 0, player.rate > 0 { performanceTick?(ProcessInfo.processInfo.systemUptime, seconds) }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite,
           itemDuration > 0, itemDuration != duration {
            duration = itemDuration
        }
        let end = duration > 0 ? min(duration, loopRange.upperBound) : loopRange.upperBound
        // The item can stop a fraction of a sample short of the requested time.
        let finished = seconds >= end || (reachedEnd && end - seconds < 0.002)
        clock.update(mediaTime: finished ? end : seconds)
        guard finished else { return }
        guard let delay = captureTiming?.milliseconds, delay > 0 || practiceInput != nil else {
            completePass()
            return
        }
        // Keep the microphone open for the delayed last note and a tap buffer.
        // Freeze the media anchor so the next phrase never plays during this wait.
        finalAnchor = (ProcessInfo.processInfo.systemUptime, seconds, rate)
        player.pause()
        pendingCompletion = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(max(0, delay) + 100))
            guard !Task.isCancelled else { return }
            await self?.practiceInput?.flushPitch()
            guard !Task.isCancelled else { return }
            self?.completePass()
        }
    }

    private func completePass() {
        guard let loopRange else { return }
        completedPasses += 1
        if repeatsPhrase {
            if stepSpeed { rate = GuidedLoop.nextSpeed(rate) }
            seek(to: loopRange.lowerBound, play: true)
        } else {
            pause()
        }
    }
}
