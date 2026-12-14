# PitchLab User Vocal Onboarding & Calibration Specification

## 1. Executive Summary & Objective
Before a user sings any imported song, PitchLab must know their **physiological baseline**. Singing songs outside one's comfortable range or with inadequate breath pacing leads to frustration, vocal fatigue, and inaccurate evaluations.

The **Vocal Onboarding & Calibration Wizard** establishes:
1. **Physical Vocal Range** (Lowest reproducible note to Highest note).
2. **Comfortable Tessitura & Voice Classification** (Bass, Baritone, Tenor, Contralto, Mezzo-Soprano, Soprano).
3. **Aerodynamic & Breath Stamina** (Maximum Phonation Time and S/Z Ratio).
4. **Vocal Stability & Pitch Matching Baseline** (Pitch agility and cent deviation on standard intervals).
5. **Auditory Latency & Hardware Calibration** (Microphone sensitivity, ambient noise floor, input latency).

This profile configures PitchLab's song transposition engine, automatically setting songs into the user's optimal key.

---

## 2. Exhaustive Data Collection Taxonomy

```
+----------------------------------------------------------------------------------------------------+
|                                    USER VOCAL PROFILE DATA SCHEMA                                  |
+----------------------------------------------------------------------------------------------------+
  │
  ├── 1. HARDWARE & ACOUSTIC ENVIRONMENT CALIBRATION
  │    • Ambient Noise Floor (RMS / dBFS)
  │    • Optimal Microphone Input Gain
  │    • Round-Trip Audio Latency Offset (ms)
  │
  ├── 2. PITCH RANGE & TESSITURA
  │    • Lowest Phonation Pitch ($F_{0,min}$ in Hz and MIDI, e.g. E2 = 82.4 Hz)
  │    • Highest Chest/Modal Pitch ($F_{0,chest\_max}$ in Hz and MIDI, e.g. G4 = 392.0 Hz)
  │    • Highest Head/Falsetto Pitch ($F_{0,head\_max}$ in Hz and MIDI, e.g. C5 = 523.2 Hz)
  │    • Absolute Vocal Span (Semitones, e.g. 28 semitones = 2.3 octaves)
  │    • Comfortable Tessitura Range (Sweet spot where vocal effort is lowest)
  │    • Primary Passaggio / Primo Passaggio (Break point 1, transition from chest to mix)
  │    • Secondary Passaggio / Secondo Passaggio (Break point 2, transition from mix to head)
  │    • Voice Category (Bass / Baritone / Tenor / Contralto / Mezzo-Soprano / Soprano)
  │
  ├── 3. BREATHING & GLOTTAL AERODYNAMICS
  │    • Maximum Phonation Time (MPT) on /a/ (seconds sustained at comfortable loudness)
  │    • Maximum Phonation Time on /i/ (seconds sustained)
  │    • Sustained Unvoiced /s/ Duration (seconds)
  │    • Sustained Voiced /z/ Duration (seconds)
  │    • S/Z Ratio ($T_s / T_z$ - screens glottal closure efficiency vs. respiratory capacity)
  │    • Lung Volume / Breath Capacity Tier (Beginner: <12s, Intermediate: 15-22s, Advanced: >25s)
  │
  ├── 4. PITCH MATCHING & INTONATION PRECISION
  │    • Pitch Matching Deviation (Mean cents error on single tones, e.g. $\pm 12$ cents)
  │    • Octave Jump Accuracy (Tendency to under-shoot or over-shoot large intervals)
  │    • Intonation Stability Index (Cent drift over a 4-second steady sustained tone)
  │
  └── 5. LEARNING & PEDAGOGICAL PREFERENCES
       • Preferred Musical Genres (Pop, Classical, Jazz, Rock, Folk, Ghazal, Indian Classical)
       • Experience Level (Absolute Beginner, Shower Singer, Choral/Hobbyist, Semi-Pro, Pro)
       • Daily Practice Goal (5, 10, 15, or 30 minutes)
```

---

## 3. Step-by-Step Interactive Onboarding Flow

The onboarding wizard runs through 5 interactive stages:

### Step 1: Acoustic Check & Mic Sensitivity (15 seconds)
- **Action**: User stays silent for 3 seconds while PitchLab samples room acoustics.
- **Data Captured**: Noise floor threshold (RMS cutoff).
- **Feedback**: "Microphone calibrated! Low background noise detected."

### Step 2: Pitch Range Discovery (Siren Glide) (45 seconds)
- **Action 1 (Lowest Note)**: User hums or sings downward like a descending siren until their lowest comfortable note.
- **Action 2 (Highest Note)**: User slides upward on an "Oo" or "Ah" to their highest note.
- **Data Captured**:
  - `min_f0`, `max_f0`
  - Automated classification:
    - *Bass*: E2 – E4 (82 – 330 Hz)
    - *Baritone*: A2 – F4 (110 – 349 Hz)
    - *Tenor*: C3 – A4 (130 – 440 Hz)
    - *Contralto*: F3 – D5 (174 – 587 Hz)
    - *Mezzo-Soprano*: A3 – F5 (220 – 698 Hz)
    - *Soprano*: C4 – A5 (261 – 880 Hz)

### Step 3: Tessitura & Passaggio Mapping (30 seconds)
- **Action**: User sings a 5-note ascending and descending scale in their mid-range.
- **Data Captured**:
  - The acoustic frequency where spectral energy drops and vocal cord contact decreases (passaggio location).
  - Tessitura "Sweet Spot" bounding box.

### Step 4: Maximum Phonation Time & Breath Test (45 seconds)
- **Action 1 (MPT on /a/)**: User takes a deep breath and holds a steady "Ah" at conversational volume for as long as possible. A dynamic progress timer shows seconds elapsed.
- **Action 2 (S/Z Ratio)**:
  - Hold a gentle "Sssss" on one breath (breath capacity).
  - Hold a gentle "Zzzzz" on one breath (vocal cord efficiency).
- **Data Captured**:
  - `mpt_seconds` (e.g. 19.4s)
  - `s_duration` (e.g. 21.0s), `z_duration` (e.g. 20.2s)
  - `sz_ratio = 21.0 / 20.2 = 1.04` (Ideal healthy ratio: 0.95 to 1.15).

### Step 5: Intonation & Pitch Agility Check (30 seconds)
- **Action**: PitchLab plays 3 reference piano notes (Root, Major 3rd, Perfect 5th). User matches each note.
- **Data Captured**: Cent deviation, onset lock time, and initial Skill Tier (Beginner, Intermediate, Advanced).

---

## 4. How the User Profile Reconfigures PitchLab

Once collected, this data dynamically customizes the entire application:

1. **Automatic Song Transposition**:
   - When a song is imported, PitchLab compares the song's vocal melody range against the user's `tessitura`. If the song's chorus sits above the user's comfortable register, PitchLab automatically suggests: *"Transposing this song down 3 semitones matches your comfortable Baritone tessitura."*
2. **Dynamic Piano-Roll Bounds**:
   - The interactive Piano-Roll vertically auto-zooms to the user's specific vocal range instead of showing a generic 88-key piano keyboard.
3. **Adaptive Phrase Chunking**:
   - Song phrases longer than the user's measured Maximum Phonation Time (MPT) are segmented into smaller sub-phrases so the user never runs out of breath during practice.
4. **Custom Exercise Prescriptions**:
   - If the user's S/Z ratio is elevated (>1.3), the AI Coach prescribes glottal closure warmups. If MPT is low (<12s), the system prioritizes diaphragmatic breath stamina exercises.

---

## 5. Storage Schema (Local SQLite / Swift Codable)

```json
{
  "user_id": "local_user_default",
  "created_at": "2026-11-24T18:15:00Z",
  "voice_classification": "Baritone",
  "experience_level": "Intermediate",
  "vocal_range": {
    "lowest_note": "A2",
    "lowest_f0_hz": 110.0,
    "highest_note": "F4",
    "highest_f0_hz": 349.2,
    "total_semitones": 20,
    "octaves": 1.67
  },
  "tessitura": {
    "comfort_min_note": "C3",
    "comfort_min_hz": 130.8,
    "comfort_max_note": "D4",
    "comfort_max_hz": 293.7,
    "passaggio_hz": 277.2,
    "passaggio_note": "C#4"
  },
  "breath_aerodynamics": {
    "mpt_seconds": 19.8,
    "s_seconds": 21.2,
    "z_seconds": 20.1,
    "sz_ratio": 1.05,
    "breath_stamina_tier": "Intermediate"
  },
  "pitch_precision": {
    "median_cents_error": 11.4,
    "onset_lock_time_ms": 280,
    "initial_skill_tier": "Intermediate"
  },
  "hardware_calibration": {
    "noise_floor_dbfs": -54.2,
    "input_latency_ms": 18.5
  }
}
```
