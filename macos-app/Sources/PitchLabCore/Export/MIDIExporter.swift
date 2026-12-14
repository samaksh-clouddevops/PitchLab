import Foundation

public enum MIDIExporter {
    private struct Event {
        let tick: Int
        let priority: Int
        let bytes: [UInt8]
    }

    public static func makeMIDI(notes: [NoteEvent], tempoBPM: Double, key: String?, title: String) -> Data {
        let bpm = tempoBPM.isFinite && tempoBPM > 0 ? tempoBPM : 120
        let microseconds = UInt32(min(0xFFFFFF, max(1, Int(60_000_000 / bpm))))
        let tempo = [UInt8((microseconds >> 16) & 255), UInt8((microseconds >> 8) & 255), UInt8(microseconds & 255)]
        var events = [Event(tick: 0, priority: -3, bytes: [0xFF, 0x03] + variableLength(title.utf8.count) + Array(title.utf8))]
        events.append(Event(tick: 0, priority: -2, bytes: [0xFF, 0x51, 0x03] + tempo))
        if let (sf, mode) = keySignature(key) {
            events.append(Event(tick: 0, priority: -1, bytes: [0xFF, 0x59, 0x02, UInt8(bitPattern: sf), mode]))
        }

        // Relative gate preserves quiet notes within a song while removing
        // low-energy pitch detections (typically accompaniment/reverb tails).
        let energies = notes.compactMap(\.average_rms).filter { $0.isFinite && $0 >= 0 }.sorted()
        let medianEnergy: Double? = energies.isEmpty ? nil : energies[energies.count / 2]
        let energyFloor = medianEnergy.map { $0 * 0.60 }
        for note in notes where (0...127).contains(note.midi_note)
            && note.start_time.isFinite && note.end_time.isFinite && note.end_time > note.start_time
            && (note.average_rms == nil || energyFloor == nil || note.average_rms! >= energyFloor!) {
            let start = max(0, Int((note.start_time * bpm / 60 * 480).rounded()))
            let end = max(start + 1, Int((note.end_time * bpm / 60 * 480).rounded()))
            events.append(Event(tick: start, priority: 1, bytes: [0x90, UInt8(note.midi_note), 88]))
            events.append(Event(tick: end, priority: 0, bytes: [0x80, UInt8(note.midi_note), 0]))
        }
        events.sort { $0.tick == $1.tick ? $0.priority < $1.priority : $0.tick < $1.tick }

        var track = Data()
        var previousTick = 0
        for event in events {
            track.append(contentsOf: variableLength(event.tick - previousTick))
            track.append(contentsOf: event.bytes)
            previousTick = event.tick
        }
        track.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])

        var data = Data("MThd".utf8)
        data.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0]) // format 0, one track, 480 PPQ
        data.append(Data("MTrk".utf8))
        appendUInt32(UInt32(track.count), to: &data)
        data.append(track)
        return data
    }

    private static func variableLength(_ value: Int) -> [UInt8] {
        var value = max(0, value)
        var bytes = [UInt8(value & 0x7F)]
        value >>= 7
        while value > 0 {
            bytes.insert(UInt8(value & 0x7F) | 0x80, at: 0)
            value >>= 7
        }
        return bytes
    }

    private static func keySignature(_ key: String?) -> (Int8, UInt8)? {
        guard let key else { return nil }
        let parts = key.split(separator: " ")
        guard parts.count == 2 else { return nil }
        let roots = ["C": 0, "G": 1, "D": 2, "A": 3, "E": 4, "B": 5, "F♯": 6, "C♯": 7,
                     "F": -1, "B♭": -2, "E♭": -3, "A♭": -4, "D♭": -5, "G♭": -6, "C♭": -7]
        guard let sf = roots[String(parts[0])] else { return nil }
        return (Int8(sf), parts[1] == "minor" ? 1 : 0)
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(contentsOf: [UInt8((value >> 24) & 255), UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255)])
    }
}
