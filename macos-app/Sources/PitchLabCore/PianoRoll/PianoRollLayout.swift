import Foundation

/// Immutable song-space geometry. Resizing and scrolling only change the projection to pixels.
public final class PianoRollLayout: Sendable {
    struct Marker: Sendable {
        let start, end: Double
        let midi: Int
    }

    let notes: [NoteEvent]
    let bounds: ClosedRange<Int>
    let markers: [Marker]
    let reference: [RollVertex]
    private let latestEnd: [Double]

    public init(notes: [NoteEvent], pitchContour: [PitchContourPoint] = [],
                techniqueMarkers: [VocalTechniqueMarker] = [], matchOctaves: Bool = false,
                selection: ClosedRange<Double>? = nil) {
        let ordered = notes.sorted { $0.start_time < $1.start_time }
        self.notes = ordered
        // Prefix maximum also finds a long note beginning before the visible window.
        var end = -Double.infinity
        latestEnd = ordered.map { end = max(end, $0.end_time); return end }
        let pitches = ordered.map(\.midi_note).filter { (0...127).contains($0) }
        if let low = pitches.min(), let high = pitches.max() {
            let margin = matchOctaves ? 15 : 5
            let width = min(127, max(18, high - low + 2 * margin))
            let lower = min(127 - width, max(0, (low + high - width) / 2))
            bounds = lower...(lower + width)
        } else {
            bounds = 36...84
        }
        markers = techniqueMarkers.compactMap { marker in
            guard marker.kind == "vibrato" else { return nil }
            if let selection, marker.end_time < selection.lowerBound || marker.start_time > selection.upperBound { return nil }
            let center = (marker.start_time + marker.end_time) / 2
            let note = ordered.first { $0.start_time < marker.end_time && $0.end_time > marker.start_time }
                ?? ordered.min { abs(($0.start_time + $0.end_time) / 2 - center) < abs(($1.start_time + $1.end_time) / 2 - center) }
            return note.map { Marker(start: marker.start_time, end: marker.end_time, midi: $0.midi_note) }
        }.sorted { $0.start < $1.start }

        let first = selection.map { range in pitchContour.firstIndexAtOrAfter { $0.t >= range.lowerBound - 0.05 } } ?? 0
        var vertices = [RollVertex]()
        var previous: Double?
        for point in pitchContour[first...] {
            if let selection, point.t > selection.upperBound + 0.05 { break }
            guard point.c >= 0.3, let midi = RollVertex.midi(point.f0) else { previous = nil; continue }
            let join = previous.map { point.t > $0 && point.t - $0 <= 0.05 } ?? false
            vertices.append(RollVertex(time: point.t, midi: midi, joins: join))
            previous = point.t
        }
        reference = vertices
    }

    func visibleNotes(_ window: ClosedRange<Double>) -> some Collection<NoteEvent> {
        let first = latestEnd.firstIndexAtOrAfter { $0 >= window.lowerBound }
        let end = notes.firstIndexAtOrAfter { $0.start_time > window.upperBound }
        // A sustained note can enclose shorter notes that have already ended.
        return notes[min(first, end)..<end].lazy.filter { $0.end_time >= window.lowerBound }
    }

    func activeNote(at time: Double) -> NoteEvent? {
        visibleNotes(time...time).first { time < $0.end_time }
    }

    func displayRange(extraRows: Int, shift: Int) -> ClosedRange<Int> {
        let width = min(127, max(8, bounds.upperBound - bounds.lowerBound + 2 * extraRows))
        let center = (bounds.lowerBound + bounds.upperBound) / 2 + shift
        let lower = min(127 - width, max(0, center - width / 2))
        return lower...(lower + width)
    }
}

extension Array {
    /// Binary search a false prefix followed by a true suffix. Returns endIndex if none match.
    func firstIndexAtOrAfter(_ matches: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if matches(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

struct RollVertex: Sendable {
    let time, midi: Double
    let joins: Bool
    var band: RollBand = .neutral

    static func midi(_ hz: Double) -> Double? {
        guard hz.isFinite, hz > 0 else { return nil }
        let value = 69 + 12 * log2(hz / 440)
        return value.isFinite ? value : nil
    }
}

extension Array where Element == RollVertex {
    func visible(_ window: ClosedRange<Double>) -> ArraySlice<Element> {
        // Keep one neighbor on either side so the path clips cleanly at the viewport edges.
        let first = firstIndexAtOrAfter { $0.time >= window.lowerBound }
        let end = firstIndexAtOrAfter { $0.time > window.upperBound }
        return self[Swift.max(0, first - 1)..<Swift.min(count, end + 1)]
    }
}