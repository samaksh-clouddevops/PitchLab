import Foundation

enum RollBand: Int, CaseIterable, Sendable {
    case neutral, inTune, near, off
}

extension ArraySlice where Element == RollVertex {
    /// Limit the tangent to both adjacent slopes. A sign change is a measured
    /// extremum; a gap or jump must not influence either neighboring curve.
    func slope(at index: Int) -> Double {
        guard index > startIndex, index + 1 < endIndex,
              self[index].joins, self[index + 1].joins else { return 0 }
        let a = self[index - 1], b = self[index], c = self[index + 1]
        let left = (b.midi - a.midi) / (b.time - a.time)
        let right = (c.midi - b.midi) / (c.time - b.time)
        guard left.sign == right.sign else { return 0 }
        return abs(left) < abs(right) ? left : right
    }
}

/// Display data only. The original Hz and timestamps remain in the take, never in this buffer.
public struct PianoRollTrace: Sendable {
    private(set) var points = [RollVertex]()
    private var interrupted = false

    public init() {}

    /// Review is prepared once, using the saved take's tolerance, not today's settings.
    public init(recorded: [PitchContourPoint], layout: PianoRollLayout,
                reference: [PitchContourPoint], level: SkillLevel) {
        points.reserveCapacity(recorded.count)
        for point in recorded {
            guard point.c >= 0.65, point.t.isFinite else { interrupted = true; continue }
            let cue = layout.activeNote(at: point.t).flatMap {
                PitchScorer.guidance(at: point.t, userHz: point.f0, notes: [$0], reference: reference,
                                     tolerance: level, matchOctaves: false)
            }
            append(time: point.t, hz: point.f0, cue: cue, level: level)
        }
    }

    public mutating func append(time: Double, hz: Double, cue: PitchScorer.Guidance?,
                                level: SkillLevel, rolling: Bool = false) {
        guard time.isFinite, let midi = RollVertex.midi(hz), time > (points.last?.time ?? -.infinity) else {
            interrupted = true
            return
        }
        let join = !interrupted && (points.last.map { time - $0.time <= 0.06 && abs(midi - $0.midi) <= 1.5 } ?? false)
        let band: RollBand
        if let cents = cue?.cents, cents.isFinite {
            let error = abs(cents)
            band = error <= level.rawValue ? .inTune : (error <= 2 * level.rawValue ? .near : .off)
        } else {
            band = .neutral
        }
        points.append(RollVertex(time: time, midi: midi, joins: join, band: band))
        interrupted = false
        // Trim only the display copy, in batches. A rolling practice viewport spans 12 seconds.
        if rolling, let first = points.first, time - first.time > 16 {
            points.removeFirst(points.firstIndexAtOrAfter { $0.time >= time - 13 })
        }
    }

    func current(at time: Double) -> RollVertex? {
        guard !interrupted, let point = points.last, abs(time - point.time) <= 0.12 else { return nil }
        return point
    }
}