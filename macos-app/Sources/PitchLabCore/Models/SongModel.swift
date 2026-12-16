import Foundation

public struct PitchContourPoint: Codable, Sendable {
    public let t: Double
    public let f0: Double
    public let c: Double
    
    public init(t: Double, f0: Double, c: Double) {
        self.t = t
        self.f0 = f0
        self.c = c
    }
}

public struct NoteEvent: Codable, Identifiable, Sendable {
    public var id: String { "\(start_time)_\(midi_note)" }
    public let start_time: Double
    public let end_time: Double
    public let duration: Double
    public let midi_note: Int
    public let fractional_midi: Double
    public let note_name: String
    public let frequency_hz: Double
    public let target_frequency_hz: Double
    public let pitch_deviation_cents: Double
    public let average_confidence: Double
    public let average_rms: Double?
    
    public init(
        start_time: Double,
        end_time: Double,
        duration: Double,
        midi_note: Int,
        fractional_midi: Double,
        note_name: String,
        frequency_hz: Double,
        target_frequency_hz: Double,
        pitch_deviation_cents: Double,
        average_confidence: Double,
        average_rms: Double? = nil
    ) {
        self.start_time = start_time
        self.end_time = end_time
        self.duration = duration
        self.midi_note = midi_note
        self.fractional_midi = fractional_midi
        self.note_name = note_name
        self.frequency_hz = frequency_hz
        self.target_frequency_hz = target_frequency_hz
        self.pitch_deviation_cents = pitch_deviation_cents
        self.average_confidence = average_confidence
        self.average_rms = average_rms
    }
}

public struct PracticePhrase: Codable, Identifiable, Sendable {
    public let id: String
    public let section: String
    public let start_time: Double
    public let end_time: Double
    public let duration: Double
    public let note_count: Int
    public let notes: [NoteEvent]
}

public struct VocalTechniqueMarker: Codable, Identifiable, Sendable {
    public var id: String { "\(kind)-\(start_time)" }
    public let start_time: Double
    public let end_time: Double
    public let kind: String
    public let label: String
    public let detail: String
}

public struct VocalRange: Codable, Sendable {
    public let min_hz: Double
    public let max_hz: Double
}

public struct SongAnalysis: Codable, Sendable {
    public let status: String
    public let separation_mode: String?
    public let file_hash: String
    public let audio_path: String
    public let original_mix_path: String?
    public let vocal_stem: String
    public let instrumental_stem: String
    public let duration: Double
    public let sample_rate: Int
    public let estimated_key: String?
    public let estimated_bpm: Double?
    public let alternate_bpm: Double?
    public let beat_offset_seconds: Double?
    public let vocal_range: VocalRange
    public let note_count: Int
    public let phrase_count: Int
    public let notes: [NoteEvent]
    public let phrases: [PracticePhrase]
    public let pitch_contour: [PitchContourPoint]
    public let technique_markers: [VocalTechniqueMarker]?
}
