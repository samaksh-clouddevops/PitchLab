import Foundation

public final class VocalRangeDetector: @unchecked Sendable {
    public private(set) var minDetectedHz: Double = 9999.0
    public private(set) var maxDetectedHz: Double = 0.0
    private var detectedFrequencies: [Double] = []
    
    public init() {}
    
    public func reset() {
        minDetectedHz = 9999.0
        maxDetectedHz = 0.0
        detectedFrequencies.removeAll()
    }
    
    public func feed(f0: Float, confidence: Float) {
        guard f0 >= 60.0 && f0 <= 1100.0 && confidence >= 0.85 else { return }
        let hz = Double(f0)
        detectedFrequencies.append(hz)
        if hz < minDetectedHz { minDetectedHz = hz }
        if hz > maxDetectedHz { maxDetectedHz = hz }
    }
    
    public func buildProfile() -> (VocalRangeProfile, TessituraProfile) {
        let low = minDetectedHz < 9000.0 ? minDetectedHz : 110.0
        let high = maxDetectedHz > 0.0 ? maxDetectedHz : 349.2
        
        let lowestNote = FrequencyNote.from(hz: low)
        let highestNote = FrequencyNote.from(hz: high)
        let semitones = max(1, highestNote.midiNote - lowestNote.midiNote)
        let octaves = Double(semitones) / 12.0
        let classification = VoiceType.classify(lowestHz: low, highestHz: high)
        
        // Tessitura inner 70% sweet spot
        let sorted = detectedFrequencies.sorted()
        let comfLowHz = sorted.isEmpty ? low * 1.15 : sorted[Int(Double(sorted.count) * 0.15)]
        let comfHighHz = sorted.isEmpty ? high * 0.85 : sorted[Int(Double(sorted.count) * 0.85)]
        
        let comfortMin = FrequencyNote.from(hz: comfLowHz)
        let comfortMax = FrequencyNote.from(hz: comfHighHz)
        
        let rangeProfile = VocalRangeProfile(
            lowestNote: lowestNote,
            highestNote: highestNote,
            totalSemitones: semitones,
            octaves: round(octaves * 100) / 100,
            voiceClassification: classification
        )
        
        let tessituraProfile = TessituraProfile(
            comfortMin: comfortMin,
            comfortMax: comfortMax,
            primoPassaggio: nil,
            secondoPassaggio: nil
        )
        
        return (rangeProfile, tessituraProfile)
    }
}
