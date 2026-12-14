import AVFoundation
import SwiftUI

/// Main-actor playback state for phrase-guided practice.
@MainActor
final class PracticePlaybackController: ObservableObject {
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var loadedURL: URL?
    @Published private(set) var loopCount = 0
    @Published var rate: Double = 1

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var loopRange: ClosedRange<Double>?
    private var repeatsPhrase = false
    private var isSeekingLoop = false
    private var loadedStemKey: String?
    private var vocalTrack: AVMutableCompositionTrack?
    private var instrumentalTrack: AVMutableCompositionTrack?
    private var vocalsEnabled = true
    private var instrumentalEnabled = true

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.updateTime(time.seconds)
            }
        }
    }

    func load(url: URL) {
        guard loadedURL != url || loadedStemKey != nil else { return }
        player.pause()
        isPlaying = false
        loopRange = nil
        loopCount = 0
        loadedStemKey = nil
        vocalTrack = nil
        instrumentalTrack = nil
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .spectral
        player.replaceCurrentItem(with: item)
        loadedURL = url
        currentTime = 0
        duration = 0
    }

    /// Load the separated vocal and backing tracks in one shared media clock.
    /// Each source remains independently switchable without restarting playback.
    func load(vocalURL: URL, instrumentalURL: URL, vocalsEnabled: Bool, instrumentalEnabled: Bool) async throws {
        self.vocalsEnabled = vocalsEnabled
        self.instrumentalEnabled = instrumentalEnabled
        let key = vocalURL.path + "|" + instrumentalURL.path
        if loadedStemKey == key {
            setStemPlayback(vocalsEnabled: vocalsEnabled, instrumentalEnabled: instrumentalEnabled)
            return
        }

        let vocalAsset = AVURLAsset(url: vocalURL)
        let instrumentalAsset = AVURLAsset(url: instrumentalURL)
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
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        try vocalTrack.insertTimeRange(range, of: vocalSource, at: .zero)
        try instrumentalTrack.insertTimeRange(range, of: instrumentalSource, at: .zero)

        self.vocalTrack = vocalTrack
        self.instrumentalTrack = instrumentalTrack
        loadedStemKey = key
        loadedURL = vocalURL
        player.pause()
        isPlaying = false
        loopRange = nil
        loopCount = 0
        let item = AVPlayerItem(asset: composition)
        player.replaceCurrentItem(with: item)
        item.audioTimePitchAlgorithm = .spectral
        // `load` suspends while AVFoundation opens both stems. A switch may
        // change during that wait, so apply the latest requested state here.
        applyStemLevels(to: item)
        currentTime = 0
        self.duration = duration
    }

    func setStemPlayback(vocalsEnabled: Bool, instrumentalEnabled: Bool) {
        self.vocalsEnabled = vocalsEnabled
        self.instrumentalEnabled = instrumentalEnabled
        guard let item = player.currentItem,
              vocalTrack != nil || instrumentalTrack != nil else { return }
        applyStemLevels(to: item)
    }

    private func applyStemLevels(to item: AVPlayerItem) {
        let mix = AVMutableAudioMix()
        var parameters: [AVAudioMixInputParameters] = []
        if let vocalTrack {
            let vocalParameters = AVMutableAudioMixInputParameters(track: vocalTrack)
            vocalParameters.setVolume(vocalsEnabled ? 1 : 0, at: .zero)
            parameters.append(vocalParameters)
        }
        if let instrumentalTrack {
            let instrumentalParameters = AVMutableAudioMixInputParameters(track: instrumentalTrack)
            instrumentalParameters.setVolume(instrumentalEnabled ? 1 : 0, at: .zero)
            parameters.append(instrumentalParameters)
        }
        mix.inputParameters = parameters
        item.audioMix = mix
    }

    func setOutputDevice(uniqueID: String?) {
        player.audioOutputDeviceUniqueID = uniqueID?.isEmpty == false ? uniqueID : nil
    }

    func play(range: ClosedRange<Double>? = nil, repeats: Bool = false) {
        guard player.currentItem != nil else { return }
        loopRange = range
        repeatsPhrase = repeats
        isSeekingLoop = false
        let start = range?.lowerBound ?? currentTime
        if let range, currentTime < range.lowerBound || currentTime >= range.upperBound {
            seekAndPlay(start)
        } else {
            player.playImmediately(atRate: Float(rate))
            isPlaying = true
        }
    }

    /// Update repeat behavior without requiring the user to stop and restart.
    func setRepeatsPhrase(_ repeats: Bool) {
        repeatsPhrase = repeats
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func stop() {
        player.pause()
        isPlaying = false
        loopRange = nil
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = 0
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), duration > 0 ? duration : max(seconds, 0))
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    /// Read AVPlayer's media clock directly for capture alignment. `currentTime`
    /// is intentionally updated at display cadence and can lag by one UI tick.
    func currentMediaTime() -> Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : currentTime
    }

    func setRate(_ newRate: Double) {
        rate = min(1.0, max(0.65, newRate))
        if isPlaying { player.rate = Float(rate) }
    }

    private func updateTime(_ seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = max(0, seconds)
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite {
            duration = itemDuration
        }
        guard isPlaying, !isSeekingLoop else { return }
        if let loopRange, seconds >= loopRange.upperBound {
            if repeatsPhrase {
                loopCount += 1
                isSeekingLoop = true
                seekAndPlay(loopRange.lowerBound)
            } else {
                pause()
            }
        } else if duration > 0, seconds >= duration {
            pause()
        }
    }

    private func seekAndPlay(_ seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.currentTime = seconds
                self.isSeekingLoop = false
                self.player.playImmediately(atRate: Float(self.rate))
                self.isPlaying = true
            }
        }
    }
}
