import Foundation

public struct Formants: Codable, Sendable {
    public let f1: Double
    public let f2: Double
    public let f3: Double
    public let f4: Double
}

public struct AcousticBiomarkers: Codable, Sendable {
    public let duration: Double
    public let voiced_ratio: Double
    public let mean_f0: Double
    public let median_f0: Double
    public let jitter_local_percent: Double
    public let shimmer_local_percent: Double
    public let hnr_db: Double
    public let vibrato_rate_hz: Double
    public let vibrato_extent_cents: Double
    public let formants: Formants
}

public struct VocalFlaw: Codable, Identifiable, Sendable {
    public var id: String { code }
    public let code: String
    public let severity: String
    public let observation: String
    public let physical_cause: String
    public let recommendation: String
}

public struct VocalDiagnostics: Codable, Sendable {
    public let technique_score: Int
    public let phonation_mode: String
    public let phonation_description: String
    public let breath_support: String
    public let vibrato_status: String
    public let flaw_count: Int
    public let flaws: [VocalFlaw]
    public let summary: String
}

public struct PrescribedExercise: Codable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let category: String
    public let duration_minutes: Int
    public let instructions: String
    public let target_benefit: String
}

public struct CoachingReport: Codable, Sendable {
    public let status: String
    public let headline: String
    public let coach_message: String
    public let technique_score: Int
    public let pitch_accuracy_percent: Double
    public let avg_cents_error: Double
    public let phonation_mode: String
    public let breath_support: String
    public let key_diagnoses: [String]
    public let prescribed_exercises: [PrescribedExercise]
}

public struct CompleteVocalTakeReport: Codable, Sendable {
    public let audio_path: String
    public let biomarkers: AcousticBiomarkers
    public let diagnostics: VocalDiagnostics
    public let coaching: CoachingReport
}
