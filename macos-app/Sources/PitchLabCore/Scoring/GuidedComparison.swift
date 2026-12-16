import Foundation

/// Prompts are instructions, not claims that the microphone recognized words or vowels.
public enum ComparisonStep: Int, CaseIterable, Codable, Sendable {
    case hum, oo, ah, words, fullSpeed

    public var rate: Double { self == .fullSpeed ? 1 : 0.8 }
    public var title: String {
        switch self {
        case .hum: "Hum"
        case .oo: "Sing ‘oo’"
        case .ah: "Sing ‘ah’"
        case .words: "Slow lyrics"
        case .fullSpeed: "Full-speed lyrics"
        }
    }
    public var prompt: String {
        switch self {
        case .hum: "Hum the whole melody gently. Keep the same pauses as the recording."
        case .oo: "Replace the hum with ‘oo’ as in ‘moon’. Keep the same rhythm."
        case .ah: "Sing the melody on ‘ah’ as in ‘father’. Keep it easy, without pushing."
        case .words: "Sing the original words at the same slow speed. Keep the vowels on pitch."
        case .fullSpeed: "Sing the same words at the original speed, in your practice key."
        }
    }
}

public struct ComparisonTake: Codable, Sendable {
    public let groupID: UUID
    public let step: ComparisonStep
    public let commonNotes: Int
    public let report: ComparisonReport?
}

/// One selection, one key and one scoring setup. Only explicitly advanced takes
/// become controls for later steps; retrying never adds an extra observation.
public struct GuidedComparison: Sendable {
    public let id = UUID()
    public let originalRate: Double
    private let context: PracticeKeyContext
    private let noteIDs: [String]
    private var controls: [[NotePracticeResult]] = []

    public init?(context: PracticeKeyContext, notes: [NoteEvent]) {
        guard let rate = context.rate, !context.matchOctaves, !context.phrases.isEmpty,
              context.mode == "Match" || context.mode == "Sing Along",
              notes.contains(where: { $0.average_confidence >= 0.6 && $0.duration >= 0.2 }) else { return nil }
        self.context = context
        originalRate = rate
        noteIDs = notes.sorted { $0.start_time < $1.start_time }.map(\.id)
    }

    public var step: ComparisonStep { ComparisonStep.allCases[controls.count] }
    public var next: ComparisonStep? { ComparisonStep(rawValue: controls.count + 1) }

    private func comparableIndices(_ score: ScoreResult) -> [Int] {
        guard score.completedSelection == true, let key = score.keyContext,
              key.songID == context.songID, key.phrases == context.phrases, key.steps == context.steps,
              key.mode == context.mode, key.tolerance == context.tolerance, !key.matchOctaves,
              key.rate == step.rate, score.noteResults.map(\.id) == noteIDs else { return [] }
        func heard(_ note: NotePracticeResult) -> Bool {
            note.rangeEvidence != nil && note.voicedFrameCount >= 3 && note.coverage >= 60
        }
        return noteIDs.indices.filter { index in
            heard(score.noteResults[index]) && controls.allSatisfy { heard($0[index]) }
        }
    }

    /// Tag even rejected attempts so they cannot count toward ordinary progress.
    public func assess(_ score: ScoreResult) -> ComparisonTake {
        let indices = comparableIndices(score)
        let report = step == .fullSpeed && !indices.isEmpty
            ? ComparisonReport.make(takes: controls + [score.noteResults], indices: indices,
                                    tolerance: context.tolerance) : nil
        return ComparisonTake(groupID: id, step: step, commonNotes: indices.count, report: report)
    }

    @discardableResult
    public mutating func advance(using score: ScoreResult) -> Bool {
        guard let tag = score.comparison, tag.groupID == id, tag.step == step, next != nil,
              score.feltComfortable != false, !comparableIndices(score).isEmpty else { return false }
        controls.append(score.noteResults)
        return true
    }
}