import Foundation

/// Presentation only. Never substitute filtered values for the recorded contour.
public struct LivePitchGuidance: Sendable {
    public enum State: Sendable {
        case waiting, listening, rest
        case cue(PitchScorer.Guidance)
    }

    private var lastVoice: Double?
    private var noteStart: Double?
    private var pending: (direction: PitchScorer.Guidance.Direction, since: Double)?
    private var displayed: PitchScorer.Guidance?

    public init() {}

    public func state(at hostTime: Double) -> State {
        guard let lastVoice, hostTime >= lastVoice, hostTime - lastVoice <= 0.18 else { return .waiting }
        guard noteStart != nil else { return .rest }
        if let displayed { return .cue(displayed) }
        return .listening
    }

    /// Called once per voiced measurement, not once per display refresh.
    public mutating func observe(_ cue: PitchScorer.Guidance?, at hostTime: Double) {
        guard hostTime.isFinite else { return }
        if let lastVoice {
            guard hostTime > lastVoice else { return }
            if hostTime - lastVoice > 0.18 || noteStart != cue?.noteStart {
                displayed = nil
                pending = nil
            }
        }
        lastVoice = hostTime
        noteStart = cue?.noteStart
        guard let cue else { return }

        // Reward a match immediately. A correction must persist in one direction
        // for 100 ms, longer than a typical one-sided vibrato excursion.
        if cue.direction == .inTune || displayed?.direction == cue.direction {
            displayed = cue
            pending = nil
        } else if let candidate = pending, candidate.direction == cue.direction {
            if hostTime - candidate.since >= 0.1 - 1e-9 {
                displayed = cue
                pending = nil
            }
        } else {
            pending = (cue.direction, hostTime)
            // Never tell the singer to move further in the wrong direction.
            if displayed?.direction != .inTune { displayed = nil }
        }
    }
}