import Foundation

public struct ScoreResult: Codable, Sendable {
    public let overallScore: Double       // 0 to 100
    public let pitchAccuracy: Double      // 0 to 100
    public let timingAccuracy: Double     // 0 to 100; phrase onset consistency
    public let durationAccuracy: Double   // 0 to 100; voiced coverage of target notes
    public let averageCentsError: Double  // in cents
    public let feedback: String
    public let noteResults: [NotePracticeResult]
    /// Shift applied to captured timestamps to account for a learner starting early/late.
    /// Optional so scores saved by older app versions remain readable.
    public let alignmentOffset: Double?
    public var lesson: TakeLesson? = nil
    public var comparison: ComparisonTake? = nil
    public var exerciseReview: ExerciseReview? = nil
    public var keyContext: PracticeKeyContext? = nil
    public var completedSelection: Bool? = nil
    public var isLoopPass: Bool? = nil
    /// True if the vocal guide was enabled at any point; absent in older history.
    public var usedVocalGuide: Bool? = nil
    /// The singer's assessment of the whole take, never inferred from pitch.
    public var feltComfortable: Bool? = nil
}

public struct NotePracticeResult: Codable, Identifiable, Sendable {
    public let id: String
    public let noteName: String
    public let pitchAccuracy: Double
    public let averageSignedCents: Double
    public let coverage: Double
    public let voicedFrameCount: Int
    /// First assigned voiced frame minus reference start, in unshifted song seconds.
    /// Only reported for distinct entries, not syllable boundaries or connected notes.
    public var firstVoiceOffset: Double? = nil
    public var rangeEvidence: RangeEvidence? = nil
}

public enum SkillLevel: Double, CaseIterable, Sendable {
    case beginner = 50.0
    case intermediate = 30.0
    case advanced = 15.0

    public init(profileTier: String) {
        self = Self.allCases.first { String(describing: $0) == profileTier.lowercased() } ?? .intermediate
    }
}

public struct PitchScorer: Sendable {
    public struct Guidance: Sendable {
        public enum Direction: Sendable { case higher, lower, inTune }
        public let noteStart: Double
        public let noteName: String
        public let cents: Double
        public let direction: Direction
    }

    /// Use the frame's song time, not the later display time. The song contour is time-ordered.
    public static func guidance(at time: Double, userHz: Double, notes: [NoteEvent],
                                reference: [PitchContourPoint], tolerance: SkillLevel,
                                matchOctaves: Bool) -> Guidance? {
        guard time.isFinite, userHz.isFinite, userHz > 0,
              let note = notes.first(where: { $0.start_time <= time && time < $0.end_time }) else { return nil }
        let hz = measuredPitch(at: time, note: note, reference: reference)
        guard hz.isFinite, hz > 0 else { return nil }
        let cents = errorCents(userHz: userHz, referenceHz: hz, matchOctaves: matchOctaves)
        guard cents.isFinite else { return nil }
        return Guidance(noteStart: note.start_time, noteName: note.note_name, cents: cents,
                        direction: abs(cents) <= tolerance.rawValue ? .inTune : (cents < 0 ? .higher : .lower))
    }

    private static func errorCents(userHz: Double, referenceHz: Double, matchOctaves: Bool) -> Double {
        let raw = centsDeviation(userHz: userHz, refHz: referenceHz)
        return matchOctaves ? raw.remainder(dividingBy: 1200) : raw
    }

    public static func centsDeviation(userHz: Double, refHz: Double) -> Double {
        guard userHz > 0, refHz > 0 else { return 0.0 }
        return 1200.0 * log2(userHz / refHz)
    }

    private struct Pass {
        let offset: Double
        let overall: Double
        let pitch: Double
        let timing: Double
        let alignedTiming: Double
        let duration: Double
        let averageError: Double
        let notePitch: Double
        let noteResults: [NotePracticeResult]
        let totalFrames: Int
        let totalHits: Int
        let totalAbsoluteCents: Double
    }

    public static func evaluateAttempt(
        userContour: [(time: Double, f0: Double)],
        targetNotes: [NoteEvent],
        tolerance: SkillLevel = .intermediate,
        referenceContour: [PitchContourPoint] = [],
        matchOctaves: Bool = false,
        fixedWindows: Bool = false
    ) -> ScoreResult {
        let orderedNotes = targetNotes.sorted { $0.start_time < $1.start_time }
        guard !orderedNotes.isEmpty else {
            return ScoreResult(overallScore: 0, pitchAccuracy: 0, timingAccuracy: 0,
                               durationAccuracy: 0, averageCentsError: 0,
                               feedback: "No notes in the selected phrase.", noteResults: [], alignmentOffset: 0)
        }

        let cleanContour = userContour.filter { $0.time.isFinite && $0.f0.isFinite && $0.f0 > 0 }.sorted { $0.time < $1.time }
        guard !cleanContour.isEmpty else {
            return ScoreResult(overallScore: 0, pitchAccuracy: 0, timingAccuracy: 0,
                               durationAccuracy: 0, averageCentsError: 0,
                               feedback: "No voiced pitch was captured. Check the selected microphone, wear headphones, then sing the phrase in Match or Sing Along mode.",
                               noteResults: orderedNotes.map {
                                   NotePracticeResult(id: $0.id, noteName: $0.note_name, pitchAccuracy: 0,
                                                      averageSignedCents: 0, coverage: 0, voicedFrameCount: 0)
                               }, alignmentOffset: 0)
        }

        // A small phrase-wide timing search prevents a learner's natural start delay
        // (or audio-device latency) from assigning every sung note to the wrong target.
        // Keeping the range bounded prevents the scorer from hiding genuinely poor timing.
        let reference = referenceContour.filter { point in
            point.c >= 0.6 && point.f0.isFinite && point.f0 > 0 &&
            point.t >= orderedNotes[0].start_time && point.t <= orderedNotes[orderedNotes.count - 1].end_time
        }.sorted { $0.t < $1.t }
        let times = cleanContour.map(\.time)
        let steps = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0 && $0 < 0.5 }.sorted()
        // Voiced samples can be separated by rests. Don't count a long gap as sustained singing.
        let interval = steps.isEmpty ? 0.04 : min(0.06, steps[steps.count / 2])
        // A generated exercise has a known clock. Don't move a late entrance
        // or borrow frames from the rest between two repeated notes.
        let candidates = fixedWindows ? [0.0] : stride(from: -1.00, through: 1.0001, by: 0.02).map { $0 }
        // Only retain the current best pass and its challenger for long selections.
        let passes = candidates.lazy.map {
            scorePass(contour: cleanContour, notes: orderedNotes, tolerance: tolerance.rawValue, offset: $0,
                      reference: reference, matchOctaves: matchOctaves, sampleInterval: interval,
                      fixedWindows: fixedWindows)
        }
        let best = passes.max { lhs, rhs in
            // Pitch sequence is the strongest alignment evidence. Otherwise a
            // small shift can improve onset metrics while moving a voiced frame
            // onto the neighboring note and incorrectly labeling it unheard.
            // Do not improve accuracy by shifting correct frames outside the phrase.
            if lhs.totalHits != rhs.totalHits { return lhs.totalHits < rhs.totalHits }
            if lhs.totalFrames != rhs.totalFrames { return lhs.totalFrames < rhs.totalFrames }
            if abs(lhs.notePitch - rhs.notePitch) >= 0.1 {
                return lhs.notePitch < rhs.notePitch
            }
            if abs(lhs.alignedTiming - rhs.alignedTiming) >= 0.1 { return lhs.alignedTiming < rhs.alignedTiming }
            return abs(lhs.offset) > abs(rhs.offset)
        }!

        let advice = TakeLesson.recommend(notes: orderedNotes, results: best.noteResults,
                                          timing: best.timing, tolerance: tolerance)

        return ScoreResult(
            overallScore: round(best.overall * 10) / 10,
            pitchAccuracy: round(best.pitch * 10) / 10,
            timingAccuracy: round(best.timing * 10) / 10,
            durationAccuracy: round(best.duration * 10) / 10,
            averageCentsError: round(best.averageError * 10) / 10,
            feedback: advice.feedback,
            noteResults: best.noteResults,
            alignmentOffset: best.offset,
            lesson: advice.lesson
        )
    }

    private static func measuredPitch(at time: Double, note: NoteEvent, reference: [PitchContourPoint]) -> Double {
        var low = 0, high = reference.count
        while low < high {
            let mid = (low + high) / 2
            if reference[mid].t < time - 0.025 { low = mid + 1 } else { high = mid }
        }
        var frequency = note.frequency_hz > 0 ? note.frequency_hz : note.target_frequency_hz
        var nearest = 0.025
        for point in reference[low...] {
            if point.t > time + nearest { break }
            guard point.c >= 0.6, point.f0.isFinite, point.f0 > 0 else { continue }
            let gap = abs(point.t - time)
            if point.t >= note.start_time, point.t < note.end_time, gap < nearest {
                frequency = point.f0
                nearest = gap
            }
        }
        return frequency
    }

    private static func scorePass(
        contour: [(time: Double, f0: Double)],
        notes: [NoteEvent],
        tolerance: Double,
        offset: Double,
        reference: [PitchContourPoint],
        matchOctaves: Bool,
        sampleInterval: Double,
        fixedWindows: Bool
    ) -> Pass {
        var totalFrames = 0
        var totalHits = 0
        var totalAbsoluteCents = 0.0
        var coverageTotal = 0.0
        var matchedCoverageTotal = 0.0
        var onsetTotal = 0.0
        var alignedOnsetTotal = 0.0
        var results: [NotePracticeResult] = []
        var framesByNote = Array(repeating: [(time: Double, f0: Double)](), count: notes.count)

        // Assign each captured pitch frame to at most one note. A small boundary
        // grace handles the analysis window and note-segmentation edges without
        // counting the same microphone frame toward two adjacent notes.
        let boundaryGrace = 0.08
        // Both inputs are chronological. For a full song, avoid scanning every
        // note for every frame at each candidate offset. Preserve overlap handling.
        let disjoint = notes.indices.dropFirst().allSatisfy { notes[$0 - 1].end_time <= notes[$0].start_time }
        var cursor = 0
        for frame in contour {
            let referenceTime = frame.time + offset
            if disjoint {
                while cursor < notes.count && notes[cursor].end_time <= referenceTime { cursor += 1 }
                if cursor < notes.count && notes[cursor].start_time <= referenceTime {
                    framesByNote[cursor].append(frame)
                } else if !fixedWindows {
                    let left = cursor > 0 ? referenceTime - notes[cursor - 1].end_time : Double.infinity
                    let right = cursor < notes.count ? notes[cursor].start_time - referenceTime : Double.infinity
                    if min(left, right) <= boundaryGrace {
                        framesByNote[left <= right ? cursor - 1 : cursor].append(frame)
                    }
                }
                continue
            }
            let inside = notes.indices.first { notes[$0].start_time <= referenceTime && referenceTime < notes[$0].end_time }
            if fixedWindows && inside == nil { continue }
            let closest = inside ?? notes.indices.min { lhs, rhs in
                distance(referenceTime, to: notes[lhs]) < distance(referenceTime, to: notes[rhs])
            }
            if let closest, distance(referenceTime, to: notes[closest]) <= boundaryGrace {
                framesByNote[closest].append(frame)
            }
        }

        for (noteIndex, note) in notes.enumerated() {
            let frames = framesByNote[noteIndex]
            var signedTotal = 0.0
            var hits = 0
            var voicedSeconds = 0.0
            var longestMatch = 0.0, run = 0.0
            var below = 0, above = 0
            var previousTime: Double?
            for frame in frames {
                let hz = measuredPitch(at: frame.time + offset, note: note, reference: reference)
                let cents = errorCents(userHz: frame.f0, referenceHz: hz, matchOctaves: matchOctaves)
                let gap = frame.time - (previousTime ?? (frame.time - sampleInterval))
                let seconds = min(sampleInterval, gap)
                voicedSeconds += seconds
                previousTime = frame.time
                signedTotal += cents
                totalAbsoluteCents += abs(cents)
                if abs(cents) <= tolerance {
                    hits += 1
                    // Exclude grace frames outside the target and never bridge a capture gap.
                    let time = frame.time + offset
                    if gap > sampleInterval * 2 || time < note.start_time { run = 0 }
                    if time >= note.start_time && time < note.end_time {
                        run += min(seconds, note.end_time - time)
                        longestMatch = max(longestMatch, run)
                    }
                } else {
                    run = 0
                    if cents < 0 { below += 1 } else { above += 1 }
                }
            }
            let accuracy = frames.isEmpty ? 0 : Double(hits) / Double(frames.count) * 100
            let coverage = min(1, voicedSeconds / max(note.duration, sampleInterval))
            matchedCoverageTotal += accuracy * coverage
            let firstVoiceOffset = frames.first.map { $0.time - note.start_time }
            if let delta = firstVoiceOffset {
                // Alignment identifies the note; only the raw onset earns timing credit.
                alignedOnsetTotal += max(0, 1 - abs(delta + offset) / 0.25) * 100
                onsetTotal += max(0, 1 - max(0, abs(delta) - 0.04) / 0.25) * 100
            }
            let distinctEntry = noteIndex == 0 || note.start_time - notes[noteIndex - 1].end_time >= 0.2
            let rising = noteIndex > 0 && !distinctEntry && notes[noteIndex - 1].midi_note < note.midi_note
            let evidence = !matchOctaves && note.average_confidence >= 0.6 && note.duration >= 0.2
                ? RangeEvidence(midi: note.midi_note, duration: note.duration, rising: rising,
                                longestMatch: longestMatch, below: below, above: above) : nil
            results.append(NotePracticeResult(id: note.id, noteName: note.note_name,
                                              pitchAccuracy: accuracy,
                                              averageSignedCents: frames.isEmpty ? 0 : signedTotal / Double(frames.count),
                                              coverage: coverage * 100, voicedFrameCount: frames.count,
                                              firstVoiceOffset: distinctEntry && frames.count >= 3 ? firstVoiceOffset : nil,
                                              rangeEvidence: evidence))
            totalFrames += frames.count
            totalHits += hits
            coverageTotal += coverage
        }

        let pitch = totalFrames == 0 ? 0 : Double(totalHits) / Double(totalFrames) * 100
        let duration = coverageTotal / Double(notes.count) * 100
        let timing = onsetTotal / Double(notes.count)
        // Pitch accuracy describes only heard frames. Overall credit requires actually
        // singing each target; one accurate note cannot carry a mostly silent take.
        let overall = matchedCoverageTotal / Double(notes.count) * 0.70 + timing * 0.15 + duration * 0.15
        let notePitch = results.reduce(0.0) { $0 + $1.pitchAccuracy } / Double(notes.count)
        return Pass(offset: offset, overall: overall, pitch: pitch, timing: timing, alignedTiming: alignedOnsetTotal, duration: duration,
                    averageError: totalFrames == 0 ? 0 : totalAbsoluteCents / Double(totalFrames), notePitch: notePitch,
                    noteResults: results, totalFrames: totalFrames, totalHits: totalHits,
                    totalAbsoluteCents: totalAbsoluteCents)
    }

    private static func distance(_ time: Double, to note: NoteEvent) -> Double {
        if time < note.start_time { return note.start_time - time }
        if time >= note.end_time { return time - note.end_time }
        return 0
    }
}
