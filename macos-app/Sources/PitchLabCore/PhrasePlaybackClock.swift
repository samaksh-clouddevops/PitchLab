import Foundation

/// Song-relative seconds, shared by playback and the piano roll. Only the latest
/// seek may resume audio. A queued observer tick cannot overwrite its target.
public struct PhrasePlaybackClock: Sendable {
    public private(set) var time = 0.0
    public private(set) var isPlaying = false
    public private(set) var isSeeking = false
    private var revision = 0

    public init() {}

    public mutating func beginSeek(to seconds: Double, play: Bool) -> Int {
        revision += 1
        time = seconds
        isPlaying = play
        isSeeking = true
        return revision
    }

    public mutating func finishSeek(_ ticket: Int, finished: Bool) -> Bool {
        guard isSeeking, ticket == revision else { return false }
        isSeeking = false
        if !finished { isPlaying = false }
        return isPlaying
    }

    public mutating func pause() { isPlaying = false }

    public mutating func reset() {
        revision += 1
        isPlaying = false
        isSeeking = false
        time = 0
    }

    public mutating func update(mediaTime: Double) {
        guard isPlaying, !isSeeking, mediaTime.isFinite else { return }
        time = max(time, mediaTime)
    }

    /// Sample absolute song seconds at redraw, not the last periodic notification.
    /// AVPlayer already accounts for playback speed. Never extrapolate through a stall.
    public func displayTime(mediaTime: Double, end: Double) -> Double {
        guard isPlaying, !isSeeking, mediaTime.isFinite else { return time }
        return min(end, max(time, mediaTime))
    }
}