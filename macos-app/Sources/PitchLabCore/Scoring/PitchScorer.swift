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
}

public struct NotePracticeResult: Codable, Identifiable, Sendable {
    public let id: String
    public let noteName: String
    public let pitchAccuracy: Double
    public let averageSignedCents: Double
    public let coverage: Double
    public let voicedFrameCount: Int
}

public enum SkillLevel: Double {
    case beginner = 50.0
    case intermediate = 30.0
    case advanced = 15.0
}

public struct PitchScorer: Sendable {
    public static func centsDeviation(userHz: Double, refHz: Double) -> Double {
        guard userHz > 0, refHz > 0 else { return 0.0 }
        return 1200.0 * log2(userHz / refHz)
    }

    private struct Pass {
        let offset: Double
        let overall: Double
        let pitch: Double
        let timing: Double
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
        tolerance: SkillLevel = .intermediate
    ) -> ScoreResult {
        let orderedNotes = targetNotes.sorted { $0.start_time < $1.start_time }
        guard !orderedNotes.isEmpty else {
            return ScoreResult(overallScore: 100, pitchAccuracy: 100, timingAccuracy: 100,
                               durationAccuracy: 100, averageCentsError: 0,
                               feedback: "No notes in the selected phrase.", noteResults: [], alignmentOffset: 0)
        }

        let cleanContour = userContour.filter { $0.time.isFinite && $0.f0.isFinite && $0.f0 > 0 }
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
        let candidates = stride(from: -1.00, through: 1.0001, by: 0.02).map { $0 }
        let passes = candidates.map {
            scorePass(contour: cleanContour, notes: orderedNotes, tolerance: tolerance.rawValue, offset: $0)
        }
        let best = passes.max { lhs, rhs in
            // Pitch sequence is the strongest alignment evidence. Otherwise a
            // small shift can improve onset metrics while moving a voiced frame
            // onto the neighboring note and incorrectly labeling it unheard.
            if abs(lhs.notePitch - rhs.notePitch) >= 0.1 {
                return lhs.notePitch < rhs.notePitch
            }
            if abs(lhs.pitch - rhs.pitch) >= 0.1 {
                return lhs.pitch < rhs.pitch
            }
            if abs(lhs.overall - rhs.overall) >= 0.1 {
                return lhs.overall < rhs.overall
            }
            return abs(lhs.offset) > abs(rhs.offset)
        }!

        let feedback: String
        if best.totalFrames < max(3, orderedNotes.count) || best.duration < 20 {
            feedback = "Only part of the phrase was heard. Use Match or Sing Along, keep the microphone selected, and sing through the full phrase with headphones."
        } else if let weakest = best.noteResults.filter({ $0.voicedFrameCount > 0 }).min(by: { $0.pitchAccuracy < $1.pitchAccuracy }), weakest.pitchAccuracy < 100 {
            let direction = weakest.averageSignedCents > 0 ? "sharp" : "flat"
            feedback = "Work on \(weakest.noteName): it was about \(Int(abs(weakest.averageSignedCents).rounded()))¢ \(direction)."
        } else if best.duration < 60 {
            feedback = "Your pitch matched when heard. Hold the notes longer and sing through the whole phrase."
        } else if abs(best.offset) >= 0.12 {
            feedback = "Good pitch match. Your phrase began about \(String(format: "%.1f", abs(best.offset))) s \(best.offset < 0 ? "after" : "before") the guide."
        } else {
            feedback = "Good match. Your voiced notes stayed within the selected pitch tolerance."
        }

        return ScoreResult(
            overallScore: round(best.overall * 10) / 10,
            pitchAccuracy: round(best.pitch * 10) / 10,
            timingAccuracy: round(best.timing * 10) / 10,
            durationAccuracy: round(best.duration * 10) / 10,
            averageCentsError: round(best.averageError * 10) / 10,
            feedback: feedback,
            noteResults: best.noteResults,
            alignmentOffset: best.offset
        )
    }

    private static func scorePass(
        contour: [(time: Double, f0: Double)],
        notes: [NoteEvent],
        tolerance: Double,
        offset: Double
    ) -> Pass {
        let times = contour.map(\.time).sorted()
        let frameSteps = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0 && $0 < 0.5 }.sorted()
        let sampleInterval = frameSteps.isEmpty ? 0.04 : frameSteps[frameSteps.count / 2]
        var totalFrames = 0
        var totalHits = 0
        var totalAbsoluteCents = 0.0
        var coverageTotal = 0.0
        var onsetTotal = 0.0
        var notesWithOnsets = 0
        var results: [NotePracticeResult] = []
        var framesByNote = Array(repeating: [(time: Double, f0: Double)](), count: notes.count)

        // Assign each captured pitch frame to at most one note. A small boundary
        // grace handles the analysis window and note-segmentation edges without
        // counting the same microphone frame toward two adjacent notes.
        let boundaryGrace = 0.08
        for frame in contour {
            let referenceTime = frame.time + offset
            let closest = notes.indices.min { lhs, rhs in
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
            for frame in frames {
                let cents = centsDeviation(userHz: frame.f0, refHz: note.target_frequency_hz)
                signedTotal += cents
                totalAbsoluteCents += abs(cents)
                if abs(cents) <= tolerance { hits += 1 }
            }
            let accuracy = frames.isEmpty ? 0 : Double(hits) / Double(frames.count) * 100
            let coverage = min(1, Double(frames.count) * sampleInterval / max(note.duration, sampleInterval))
            if let first = frames.map({ min(note.end_time, max(note.start_time, $0.time + offset)) }).min() {
                // A 250 ms onset window gives actionable timing feedback without
                // treating the pitch detector's brief startup lag as a missed note.
                onsetTotal += max(0, 1 - abs(first - note.start_time) / 0.25) * 100
                notesWithOnsets += 1
            }
            results.append(NotePracticeResult(id: note.id, noteName: note.note_name,
                                              pitchAccuracy: accuracy,
                                              averageSignedCents: frames.isEmpty ? 0 : signedTotal / Double(frames.count),
                                              coverage: coverage * 100, voicedFrameCount: frames.count))
            totalFrames += frames.count
            totalHits += hits
            coverageTotal += coverage
        }

        let pitch = totalFrames == 0 ? 0 : Double(totalHits) / Double(totalFrames) * 100
        let duration = coverageTotal / Double(notes.count) * 100
        let timing = notesWithOnsets == 0 ? 0 : onsetTotal / Double(notes.count)
        let overall = pitch * 0.70 + timing * 0.15 + duration * 0.15
        let notePitch = results.reduce(0.0) { $0 + $1.pitchAccuracy } / Double(notes.count)
        return Pass(offset: offset, overall: overall, pitch: pitch, timing: timing, duration: duration,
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
