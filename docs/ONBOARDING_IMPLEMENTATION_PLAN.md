# PitchLab Vocal Onboarding & Calibration: Implementation Architecture & Plan

## 1. Executive Summary & Objective
This document outlines the detailed technical design, component hierarchy, data contracts, and implementation plan for building the **User Vocal Onboarding & Calibration Wizard** in PitchLab.

The wizard provides an engaging, gamified, and scientifically grounded onboarding experience that measures a user's:
1. **Acoustic Environment & Hardware Baseline** (ambient noise floor, mic sensitivity).
2. **Physical Pitch Range & Voice Classification** (lowest pitch, highest pitch, total span in semitones, voice category).
3. **Comfortable Tessitura & Passaggio** (sweet spot zone, register transition breakpoints).
4. **Aerodynamic Breath Stamina & Efficiency** (Maximum Phonation Time MPT, S/Z ratio).
5. **Pitch Matching & Intonation Baseline** (average cents deviation, onset lock time).

The **User Vocal Profile** is persisted locally. It informs optional practice-key suggestions and phrase pacing. PitchLab never changes the singer’s key automatically.

---

## 2. System Architecture & Component Diagram

```
+----------------------------------------------------------------------------------------------------+
|                                    NATIVE MACOS APP (SWIFTUI)                                      |
+----------------------------------------------------------------------------------------------------+
  │
  ├──► OnboardingWizardCoordinator
  │      ├── Step 1: AcousticCalibratorView (Room Noise Floor, RMS Gate)
  │      ├── Step 2: RangeDiscoveryView (Siren Pitch Tracker, Lowest/Highest f0)
  │      ├── Step 3: TessituraPassaggioView (5-Tone Scale, Sweet Spot Mapping)
  │      ├── Step 4: BreathAerodynamicsView (Live MPT Timer, S/Z Ratio Recorder)
  │      └── Step 5: IntonationMatchingView (Reference Tone Playback & Cents Scoring)
  │
  ├──► LocalUserProfileStore
  │      ├── Local SQLite3 / Encrypted JSON Storage (`~/Library/Application Support/PitchLab/`)
  │      └── Exposes Observable Profile to the rest of the application
  │
  └──► App Integration Hooks
         ├── PianoRollView ──► Vertical auto-zoom pinned to `[profile.minMidi - 2, profile.maxMidi + 2]`
         ├── SongImport / Player ──► Auto-transposition suggestion based on `profile.tessitura`
         └── PracticeEngine ──► Max phrase duration clamped to `profile.mptSeconds * 0.75`
```

---

## 3. Detailed Data Models & Schema (`UserProfile.swift`)

```swift
import Foundation

public struct FrequencyNote: Codable, Sendable {
    public let hz: Double
    public let midiNote: Int
    public let noteName: String
}

public struct VocalRangeProfile: Codable, Sendable {
    public let lowestNote: FrequencyNote
    public let highestNote: FrequencyNote
    public let totalSemitones: Int
    public let octaves: Double
    public let voiceClassification: VoiceType
}

public enum VoiceType: String, Codable, Sendable, CaseIterable {
    case bass = "Bass"
    case baritone = "Baritone"
    case tenor = "Tenor"
    case contralto = "Contralto"
    case mezzoSoprano = "Mezzo-Soprano"
    case soprano = "Soprano"
    case unknown = "Custom"
}

public struct TessituraProfile: Codable, Sendable {
    public let comfortMin: FrequencyNote
    public let comfortMax: FrequencyNote
    public let primoPassaggio: FrequencyNote?
    public let secondoPassaggio: FrequencyNote?
}

public struct BreathAerodynamicsProfile: Codable, Sendable {
    public let mptSeconds: Double        // Maximum Phonation Time on /a/
    public let sSeconds: Double          // Sustained unvoiced /s/
    public let zSeconds: Double          // Sustained voiced /z/
    public let szRatio: Double           // s / z ratio (Normal: 0.95 - 1.15)
    public let breathStaminaTier: String // "Beginner" (<12s), "Intermediate" (12-22s), "Advanced" (>22s)
}

public struct PitchPrecisionProfile: Codable, Sendable {
    public let medianCentsError: Double
    public let onsetLockTimeMs: Double
    public let initialSkillTier: SkillLevel // Beginner (50c), Intermediate (30c), Advanced (15c)
}

public struct HardwareCalibrationProfile: Codable, Sendable {
    public let ambientNoiseFloorDbfs: Double
    public let calibratedNoiseGateRms: Float
    public let inputLatencyMs: Double
}

public struct UserVocalProfile: Codable, Identifiable, Sendable {
    public var id: String { userId }
    public let userId: String
    public let createdAt: Date
    public let isCalibrated: Bool
    public var range: VocalRangeProfile
    public var tessitura: TessituraProfile
    public var breath: BreathAerodynamicsProfile
    public var pitchPrecision: PitchPrecisionProfile
    public var hardware: HardwareCalibrationProfile
}
```

---

## 4. Phase-Wise Implementation Roadmap

| Phase | Milestone | Objective | Key Deliverables |
| :--- | :--- | :--- | :--- |
| **Phase 1** | **Core Models & Persistence** | Define complete profile schema and embedded local storage | - `PitchLabCore/Models/UserProfile.swift`<br>- `PitchLabCore/Storage/UserProfileStore.swift`<br>- Unit tests for serialization and default profiles |
| **Phase 2** | **DSP Real-Time Detectors** | Create interactive analyzers for range sirens, MPT timers, and S/Z calculations | - `PitchLabCore/AudioEngine/VocalRangeDetector.swift`<br>- `PitchLabCore/AudioEngine/BreathStaminaTracker.swift`<br>- Benchmarks against Accelerate vDSP input stream |
| **Phase 3** | **Interactive 5-Step SwiftUI Wizard** | Build full visual onboarding modal with animations and feedback | - `AcousticCalibratorView.swift`<br>- `RangeDiscoveryView.swift`<br>- `BreathAerodynamicsView.swift`<br>- `IntonationMatchingView.swift`<br>- `OnboardingSummaryCardView.swift` |
| **Phase 4** | **Dynamic Application Adaptation** | Link profile to song player, piano-roll visualizer, and practice engine | - Auto-zoom in `PianoRollView.swift`<br>- Auto-transposition logic in `PracticeStudioView`<br>- Phrase length warning when phrase > user MPT |
| **Phase 5** | **Profile Management & Recalibration** | Allow re-running calibration anytime and view progress over time | - "Recalibrate Voice" button in Settings & Profile sidebar<br>- Historical progress chart (e.g., MPT increasing from 12s to 18s) |
| **Phase 6** | **Testing, Verification & Packaging** | Full end-to-end testing, error handling (e.g. mic disconnect), release build | - Automated test cases in `scripts/test.sh`<br>- Build and replace `/Applications/PitchLab.app` |

---

## 5. Step-by-Step Interactive Workflow Specifications

### Step 1: Acoustic Check & Room Noise Floor (10 seconds)
- **UI Element**: Circular pulsing microphone visualizer with countdown ring.
- **Audio Logic**:
  - `AudioEngineManager` taps input buffer for 3.0 seconds with user in silence.
  - Computes peak and mean RMS energy.
  - Sets `calibratedNoiseGateRms = max(0.005, mean_rms * 1.75)`.
- **Validation**: If ambient noise > -30 dBFS (e.g. loud cafe), shows warning: *"High background noise detected. For best accuracy, use headphones or move to a quieter space."*

### Step 2: Pitch Range Siren (30 seconds)
- **UI Element**: Vertical pitch gauge with animated bubble following live fundamental frequency $F_0$.
- **Action**:
  - Part A: "Hum downward like a sliding siren to your lowest comfortable note."
  - Part B: "Slide upward on an 'Ah' to your highest comfortable note."
- **Audio Logic**:
  - Tracks continuous $F_0$ with confidence $> 0.85$.
  - Requires sustaining at the lowest and highest frequencies for at least 300 ms to reject transient noise or octave jumps.
  - Determines voice category using standard musical boundaries:
    - **Bass**: E2 – E4 ($82 - 330\text{ Hz}$)
    - **Baritone**: A2 – F4 ($110 - 349\text{ Hz}$)
    - **Tenor**: C3 – A4 ($130 - 440\text{ Hz}$)
    - **Contralto**: F3 – D5 ($174 - 587\text{ Hz}$)
    - **Mezzo-Soprano**: A3 – F5 ($220 - 698\text{ Hz}$)
    - **Soprano**: C4 – A5 ($261 - 880\text{ Hz}$)

### Step 3: Tessitura & Passaggio Mapping (20 seconds)
- **UI Element**: 5-note melodic prompt in user's detected mid-range.
- **Audio Logic**:
  - User sings the 5 tones smoothly.
  - Detects the "Passaggio" breakpoint where spectral harmonicity drops or frequency jitter elevates slightly during register shifts.
  - Sets `comfortMin` and `comfortMax` as the range's inner 70th percentile.

### Step 4: Maximum Phonation Time (MPT) & S/Z Ratio (45 seconds)
- **UI Element**: Big circular breath timer (seconds elapsed counter with live breath wave).
- **Action**:
  - **Task A (MPT on /a/)**: "Take a deep breath and hold 'Ahhh' at conversational volume for as long as you can."
    - Timer runs while RMS > noise gate and $F_0$ voiced. Stops automatically on silence.
    - Classifies stamina:
      - `< 12.0s`: Developing breath support (Beginner)
      - `12.0s – 22.0s`: Balanced support (Intermediate)
      - `> 22.0s`: Excellent athletic support (Advanced)
  - **Task B (S/Z Ratio)**:
    - Hold sustained unvoiced /s/ (pure lung airflow).
    - Hold sustained voiced /z/ (airflow + vocal fold vibration).
    - Computes `szRatio = s_time / z_time`.
    - If `szRatio > 1.35`: Flags mild glottal leakage / breathy phonation tendency.

### Step 5: Intonation Precision Test (20 seconds)
- **UI Element**: Piano note audition button and circular target bullseye.
- **Action**: Plays 3 reference notes (e.g. C4, E4, G4). User sings back each tone.
- **Audio Logic**:
  - Measures average cents deviation: $\Delta\text{cents} = 1200 \times \log_2(f_{\text{user}} / f_{\text{ref}})$.
  - Sets initial `SkillLevel`:
    - $\Delta\text{cents} \le 18\text{c}$: Advanced (15c scoring tolerance)
    - $\Delta\text{cents} \le 35\text{c}$: Intermediate (30c scoring tolerance)
    - $\Delta\text{cents} > 35\text{c}$: Beginner (50c scoring tolerance)

### Step 6: Calibration Summary & Profile Generation
- Presents a visually engaging "Vocal Identity Card":
  - **Voice Type**: e.g., *"Lyrical Baritone"*
  - **Vocal Span**: e.g., *"2.2 Octaves (A2 – F4)"*
  - **Breath Stamina**: e.g., *"19.4 seconds (Intermediate)"*
  - **S/Z Efficiency**: e.g., *"1.04 (Healthy Glottal Seal)"*
  - **Pitch Accuracy**: e.g., *"±11.2 cents (Intermediate Tier)"*
- Saves profile to disk and unlocks custom song practice.

---

## 6. Dynamic Application Adaptations

Once the user profile is active, PitchLab automatically configures itself:

1. **Piano-Roll Vertical Range Auto-Zoom**:
   - `PianoRollView` queries `UserProfileStore.shared.currentProfile`.
   - Instead of default C3–E5, the visible pitch axis sets:
     `minMidi = profile.range.lowestNote.midiNote - 2`
     `maxMidi = profile.range.highestNote.midiNote + 2`
2. **Intelligent Key Transposition**:
   - Compare both ends of `SongAnalysis.vocal_range` with the singer’s calibrated comfortable range (`profile.tessitura`). If no single shift fits both ends, explain the trade-off instead of promising a comfortable fit.
   - Offer a starting key, not a required setting. For example, if the low notes still fit:
     > *"This song peaks at A4. Try four semitones lower to bring the peak to F4."*
   - Follow [guided key progression](LEARNING_MODE_IMPLEMENTATION_PLAN.md#guided-key-progression) for singer-controlled steps and vocal formant preservation.
3. **Breath Pacing in Phrase Segmentation**:
   - Any phrase with `duration > profile.breath.mptSeconds * 0.70` is highlighted with a gentle breath reminder icon (`lungs.fill`), cautioning the singer to pace their subglottic air pressure.

---

## 7. Verification & Testing Strategy
- **Synthetic Unit Tests**: Mock audio buffers simulating 15s sustained tones, frequency sweeps (80 Hz to 900 Hz), and silent rooms to verify mathematical accuracy of detectors without manual singing.
- **Persistence Tests**: Ensure profile survives app relaunch, file corruption handling, and schema migrations.
- **UI Smoke Tests**: Verify modal transition across all 5 steps without memory leaks or audio engine stutter.
