import Foundation

public struct FrequencyNote: Codable, Sendable {
    public let hz: Double
    public let midiNote: Int
    public let noteName: String
    
    public init(hz: Double, midiNote: Int, noteName: String) {
        self.hz = hz
        self.midiNote = midiNote
        self.noteName = noteName
    }
    
    public static func from(hz: Double) -> FrequencyNote {
        guard hz > 0 else {
            return FrequencyNote(hz: 0, midiNote: 0, noteName: "Rest")
        }
        let midi = 69.0 + 12.0 * log2(hz / 440.0)
        let roundedMidi = Int(round(midi))
        let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let name = noteNames[max(0, roundedMidi) % 12]
        let octave = (roundedMidi / 12) - 1
        return FrequencyNote(hz: round(hz * 10) / 10, midiNote: roundedMidi, noteName: "\(name)\(octave)")
    }
}

public enum VoiceType: String, Codable, Sendable, CaseIterable {
    case bass = "Bass"
    case baritone = "Baritone"
    case tenor = "Tenor"
    case contralto = "Contralto"
    case mezzoSoprano = "Mezzo-Soprano"
    case soprano = "Soprano"
    case custom = "Custom"
    
    public static func classify(lowestHz: Double, highestHz: Double) -> VoiceType {
        let lowestMidi = 69.0 + 12.0 * log2(max(20.0, lowestHz) / 440.0)
        let highestMidi = 69.0 + 12.0 * log2(max(20.0, highestHz) / 440.0)
        
        // Bass: E2 (~40) to E4 (~64)
        if lowestMidi <= 43 && highestMidi <= 65 { return .bass }
        // Baritone: A2 (~45) to F4 (~65)
        if lowestMidi <= 47 && highestMidi <= 69 { return .baritone }
        // Tenor: C3 (~48) to A4 (~69)
        if lowestMidi <= 52 && highestMidi <= 73 { return .tenor }
        // Contralto: F3 (~53) to D5 (~74)
        if lowestMidi <= 55 && highestMidi <= 76 { return .contralto }
        // Mezzo-Soprano: A3 (~57) to F5 (~77)
        if lowestMidi <= 60 && highestMidi <= 80 { return .mezzoSoprano }
        // Soprano: C4 (~60) to C6 (~84)
        if lowestMidi >= 58 { return .soprano }
        
        return .baritone // default median classification
    }
}

public struct VocalRangeProfile: Codable, Sendable {
    public let lowestNote: FrequencyNote
    public let highestNote: FrequencyNote
    public let totalSemitones: Int
    public let octaves: Double
    public let voiceClassification: VoiceType
    
    public init(lowestNote: FrequencyNote, highestNote: FrequencyNote, totalSemitones: Int, octaves: Double, voiceClassification: VoiceType) {
        self.lowestNote = lowestNote
        self.highestNote = highestNote
        self.totalSemitones = totalSemitones
        self.octaves = octaves
        self.voiceClassification = voiceClassification
    }
}

public struct TessituraProfile: Codable, Sendable {
    public let comfortMin: FrequencyNote
    public let comfortMax: FrequencyNote
    public let primoPassaggio: FrequencyNote?
    public let secondoPassaggio: FrequencyNote?
    
    public init(comfortMin: FrequencyNote, comfortMax: FrequencyNote, primoPassaggio: FrequencyNote? = nil, secondoPassaggio: FrequencyNote? = nil) {
        self.comfortMin = comfortMin
        self.comfortMax = comfortMax
        self.primoPassaggio = primoPassaggio
        self.secondoPassaggio = secondoPassaggio
    }
}

public struct BreathAerodynamicsProfile: Codable, Sendable {
    public let mptSeconds: Double
    public let sSeconds: Double
    public let zSeconds: Double
    public let szRatio: Double
    public let breathStaminaTier: String
    
    public init(mptSeconds: Double, sSeconds: Double, zSeconds: Double, szRatio: Double, breathStaminaTier: String) {
        self.mptSeconds = mptSeconds
        self.sSeconds = sSeconds
        self.zSeconds = zSeconds
        self.szRatio = szRatio
        self.breathStaminaTier = breathStaminaTier
    }
}

public struct PitchPrecisionProfile: Codable, Sendable {
    public let medianCentsError: Double
    public let initialSkillTier: String
    
    public init(medianCentsError: Double, initialSkillTier: String) {
        self.medianCentsError = medianCentsError
        self.initialSkillTier = initialSkillTier
    }
}

public struct HardwareCalibrationProfile: Codable, Sendable {
    public let ambientNoiseFloorDbfs: Double
    public let calibratedNoiseGateRms: Float
    
    public init(ambientNoiseFloorDbfs: Double, calibratedNoiseGateRms: Float) {
        self.ambientNoiseFloorDbfs = ambientNoiseFloorDbfs
        self.calibratedNoiseGateRms = calibratedNoiseGateRms
    }
}

public struct UserVocalProfile: Codable, Identifiable, Sendable {
    public var id: String { userId }
    public let userId: String
    public let createdAt: Date
    public var isCalibrated: Bool
    public var range: VocalRangeProfile
    public var tessitura: TessituraProfile
    public var breath: BreathAerodynamicsProfile
    public var pitchPrecision: PitchPrecisionProfile
    public var hardware: HardwareCalibrationProfile
    
    public static func defaultProfile() -> UserVocalProfile {
        let low = FrequencyNote(hz: 110.0, midiNote: 45, noteName: "A2")
        let high = FrequencyNote(hz: 349.2, midiNote: 65, noteName: "F4")
        let comfLow = FrequencyNote(hz: 130.8, midiNote: 48, noteName: "C3")
        let comfHigh = FrequencyNote(hz: 293.7, midiNote: 62, noteName: "D4")
        
        return UserVocalProfile(
            userId: "local_user_default",
            createdAt: Date(),
            isCalibrated: false,
            range: VocalRangeProfile(
                lowestNote: low,
                highestNote: high,
                totalSemitones: 20,
                octaves: 1.67,
                voiceClassification: .baritone
            ),
            tessitura: TessituraProfile(
                comfortMin: comfLow,
                comfortMax: comfHigh,
                primoPassaggio: FrequencyNote(hz: 277.2, midiNote: 61, noteName: "C#4"),
                secondoPassaggio: nil
            ),
            breath: BreathAerodynamicsProfile(
                mptSeconds: 18.0,
                sSeconds: 20.0,
                zSeconds: 19.0,
                szRatio: 1.05,
                breathStaminaTier: "Intermediate"
            ),
            pitchPrecision: PitchPrecisionProfile(
                medianCentsError: 15.0,
                initialSkillTier: "Intermediate"
            ),
            hardware: HardwareCalibrationProfile(
                ambientNoiseFloorDbfs: -52.0,
                calibratedNoiseGateRms: 0.008
            )
        )
    }
}
