import Foundation

/// Review the same note occurrences the scorer saw, including repeated pitches.
public struct PerformanceReview: Sendable {
    public struct Issue: Identifiable, Sendable {
        public let id: Int
        public let phrase: Int
        public let note: NoteEvent
        public let reason: String
        public var seekTime: Double { max(0, note.start_time - 0.4) }
    }

    public struct Phrase: Identifiable, Sendable {
        public let id: Int
        public let accuracy: Double
        public let change: Double?
    }

    public let issues: [Issue]
    public let phrases: [Phrase]
    public let previous: PracticeSession?
    public var strongest: Phrase? { phrases.max { $0.accuracy < $1.accuracy } }
    public var weakest: Phrase? { phrases.min { $0.accuracy < $1.accuracy } }
    public var improvement: Phrase? {
        phrases.filter { ($0.change ?? 0) > 0 }.max { ($0.change ?? 0) < ($1.change ?? 0) }
    }

    public static func comparable(_ a: PracticeSession, _ b: PracticeSession) -> Bool {
        a.id != b.id && a.fileHash == b.fileHash && a.result.keyContext?.mode == "Performance" &&
            a.result.usedVocalGuide != nil &&
            a.result.keyContext == b.result.keyContext && a.result.usedVocalGuide == b.result.usedVocalGuide &&
            a.result.noteResults.map(\.id) == b.result.noteResults.map(\.id)
    }

    public init(phrases: [PracticePhrase], session: PracticeSession, previous: PracticeSession?) throws {
        let ordered = phrases.enumerated().flatMap { index, phrase in phrase.notes.map { (index, $0) } }
            .sorted { $0.1.start_time < $1.1.start_time }
        let notes = session.result.noteResults
        guard !ordered.isEmpty, session.result.keyContext?.mode == "Performance",
              session.result.keyContext?.phrases == phrases.map(\.id),
              ordered.map({ $0.1.id }) == notes.map(\.id) else { throw PerformanceError.incompatible }
        let prior = previous.flatMap { Self.comparable(session, $0) ? $0 : nil }
        self.previous = prior
        var problems: [Issue] = []
        var totals = [Int: (current: Double, prior: Double, count: Int)]()
        // Mean in-tune coverage, not an invented phrase score or mastery credit.
        func matched(_ result: NotePracticeResult) -> Double { result.pitchAccuracy * result.coverage / 100 }
        for (i, pair) in ordered.enumerated() {
            let (index, note) = pair
            let result = notes[i]
            var total = totals[index] ?? (current: 0.0, prior: 0.0, count: 0)
            total.current += matched(result)
            if let prior { total.prior += matched(prior.result.noteResults[i]) }
            total.count += 1
            totals[index] = total
            var reasons: [String] = []
            if result.voicedFrameCount < 3 { reasons.append("Not clearly heard") }
            else {
                if result.pitchAccuracy < 85 { reasons.append("\(Int(result.pitchAccuracy.rounded()))% in tune") }
                if result.coverage < 85 { reasons.append("\(Int(result.coverage.rounded()))% heard") }
                if let offset = result.firstVoiceOffset, abs(offset) > 0.09 {
                    reasons.append("\(Int((abs(offset) * 1000).rounded())) ms \(offset > 0 ? "late" : "early")")
                }
            }
            if !reasons.isEmpty {
                problems.append(Issue(id: i, phrase: index, note: note, reason: reasons.joined(separator: " · ")))
            }
        }
        issues = problems
        self.phrases = totals.keys.sorted().compactMap { index in
            guard let t = totals[index] else { return nil }
            return Phrase(id: index, accuracy: t.current / Double(t.count),
                          change: prior == nil ? nil : (t.current - t.prior) / Double(t.count))
        }
    }
}