import Foundation

/// Capture playback conditions over the whole pass, not just at the last frame.
public struct PracticePass: Sendable {
    public let automaticLoop: Bool
    public private(set) var usedVocalGuide: Bool

    public init(automaticLoop: Bool = false, guideEnabled: Bool = false) {
        self.automaticLoop = automaticLoop
        usedVocalGuide = guideEnabled
    }

    public mutating func observeGuide(_ enabled: Bool) {
        usedVocalGuide = usedVocalGuide || enabled
    }
}

/// A repeating take can finish scoring while the next one is already being sung.
/// Keep that feedback separate from the current take so it never blocks scoring.
public struct PracticeFeedback: Sendable {
    public private(set) var score: ScoreResult?
    public private(set) var previousPass: ScoreResult?
    public private(set) var missedVoice = false
    public var isScoring: Bool { pending != nil && !isRepeat }
    private var pending: UUID?
    private var isRepeat = false

    public init() {}

    public mutating func begin(repeating: Bool) -> UUID {
        let ticket = UUID()
        pending = ticket
        isRepeat = repeating
        missedVoice = false
        if !repeating { previousPass = nil }
        return ticket
    }

    @discardableResult
    public mutating func finish(_ ticket: UUID, result: ScoreResult) -> Bool {
        guard ticket == pending else { return false }
        pending = nil
        if isRepeat { previousPass = result } else { score = result }
        return true
    }

    public mutating func markSilent() {
        self = PracticeFeedback()
        missedVoice = true
    }
}