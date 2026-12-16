import Foundation

/// A timing plan from the start of the selected loop, not the current playhead.
public struct PracticeTarget: Identifiable, Sendable {
    public var id: String { note.id }
    public let note: NoteEvent
    public let start: Double
    public let hold: Double
    public let gapBefore: Double

    public static func timeline(notes: [NoteEvent], from start: Double, rate: Double) -> [PracticeTarget] {
        guard rate.isFinite, rate > 0 else { return [] }
        var previousEnd = start
        return notes.map { note in
            defer { previousEnd = max(previousEnd, note.end_time) }
            return PracticeTarget(note: note, start: (note.start_time - start) / rate,
                                  hold: (note.end_time - note.start_time) / rate,
                                  gapBefore: max(0, note.start_time - previousEnd) / rate)
        }
    }
}

/// A transparent estimate of the recording's melody, independent of scoring tolerance.
public struct SongDifficulty: Sendable {
    public enum Level: String, Sendable {
        case beginner = "Beginner", intermediate = "Intermediate", advanced = "Advanced"
    }

    public let level: Level
    public let range: String
    public let span: Int
    public let largestJump: Int
    public let longestHold: Double
    public let fastestRun: Double

    public init?(notes: [NoteEvent]) {
        let melody = notes.filter {
            $0.average_confidence >= 0.6 && $0.end_time > $0.start_time && (0...127).contains($0.midi_note)
        }.sorted { $0.start_time < $1.start_time }
        guard melody.count >= 4,
              let low = melody.min(by: { $0.midi_note < $1.midi_note }),
              let high = melody.max(by: { $0.midi_note < $1.midi_note }) else { return nil }
        range = "\(low.note_name)–\(high.note_name)"
        span = high.midi_note - low.midi_note
        longestHold = melody.map { $0.end_time - $0.start_time }.max() ?? 0
        var jump = 0, speed = 0.0, runStart = 0
        for i in melody.indices.dropFirst() {
            let previous = melody[i - 1], next = melody[i]
            if next.start_time - previous.end_time > 0.5 {
                runStart = i
                continue
            }
            jump = max(jump, abs(next.midi_note - previous.midi_note))
            // Four entrances give three intervals. One short ornament isn't a fast run.
            if i - runStart >= 3 {
                let seconds = next.start_time - melody[i - 3].start_time
                if seconds > 0 { speed = max(speed, 3 / seconds) }
            }
        }
        largestJump = jump
        fastestRun = speed
        func points(_ value: Double, _ medium: Double, _ high: Double) -> Int {
            value >= high ? 2 : (value >= medium ? 1 : 0)
        }
        let factors = [points(Double(span), 12, 19), points(Double(jump), 5, 10),
                       points(speed, 3, 5), points(longestHold, 3, 6)]
        let total = factors.reduce(0, +)
        level = total >= 5 ? .advanced : (total >= 2 ? .intermediate : .beginner)
    }
}