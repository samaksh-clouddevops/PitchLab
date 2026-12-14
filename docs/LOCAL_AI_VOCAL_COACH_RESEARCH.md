# PitchLab Local AI Architecture: Vocal Technique Analysis & Intelligent Coaching

## 1. Executive Summary & Vision

Singing is far more than hitting the right pitch (Hz) at the right timestamp. While pitch accuracy and timing form the foundation, musicality, vocal health, and pedagogical improvement depend on **vocal technique**:
- **Breath Support & Stability**: Steady subglottic pressure without tremor, running out of air, or gasping.
- **Vocal Register Management**: Seamless transition between Chest Voice (modal M1), Head Voice / Falsetto (M2), and Mixed Voice, avoiding involuntary cracks/breaks.
- **Acoustic Resonance & Formant Tuning**: Singer's Formant cluster (2.5 kHz - 3.2 kHz) for vocal projection and "twang" without physical straining.
- **Vocal Health & Phonation Quality**: Identifying strained pressed phonation (excessive laryngeal tension), breathy phonation (incomplete vocal fold adduction), and vocal fry.
- **Stylistic Expression**: Vibrato rate (5.0–7.0 Hz) & extent (30–70 cents), smooth portamento/glissando, and dynamic nuance.

This document presents a comprehensive, actionable research blueprint for implementing a **100% offline, privacy-first Local AI Vocal Intelligence Stack** tailored specifically for **Apple Silicon (M-series, Apple Neural Engine, Accelerate vDSP, and MLX)**.

---

## 2. Core Pillars of Vocal Technique Analysis

```
+----------------------------------------------------------------------------------------------------+
|                                    INPUT AUDIO: USER'S LIVE TAKE                                   |
+----------------------------------------------------------------------------------------------------+
                                                  |
                +---------------------------------+---------------------------------+
                |                                                                   |
                v                                                                   v
+-------------------------------+                                   +-------------------------------+
|    PILLAR 1: DSP ACOUSTIC     |                                   |    PILLAR 2: DEEP LEARNING    |
|       FEATURE EXTRACTION      |                                   |       EMBEDDING & MODELS      |
|  (Accelerate vDSP/Parselmouth)|                                   |   (Core ML / PyTorch MPS)     |
| - Jitter (Local/Rap/Ppq5)     |                                   | - WavLM / HuBERT SSL Encoders |
| - Shimmer (Local/APQ3/APQ5)   |                                   | - Register Classifier (M1/M2) |
| - HNR (Harmonics-to-Noise)    |                                   | - Phonation Mode Detector     |
| - Formant Tracking (F1-F4)    |                                   | - Straining / Tension Scorer  |
| - Vibrato Modulation Spectrum |                                   | - Formant Twang Classifier    |
+-------------------------------+                                   +-------------------------------+
                |                                                                   |
                +---------------------------------+---------------------------------+
                                                  |
                                                  v
+----------------------------------------------------------------------------------------------------+
|                                 PILLAR 3: VOCAL DIAGNOSTIC MATRIX                                  |
|   Rule-Based Expert System + ML Confidence Scores Mapping Acoustic Anomalies to Technique Flaws     |
+----------------------------------------------------------------------------------------------------+
                                                  |
                                                  v
+----------------------------------------------------------------------------------------------------+
|                         PILLAR 4: LOCAL LLM REASONER (Apple MLX / Qwen 2.5)                        |
|   Translates hard metrics into empathetic, actionable vocal coaching feedback & tailored exercises |
+----------------------------------------------------------------------------------------------------+
```

---

## 3. Pillar 1: Digital Signal Processing (DSP) & Acoustic Voice Science

To diagnose *why* a singer is struggling, we extract physiological voice biomarkers using the Praat voice science methodology (wrapped via Python `parselmouth` and native `Accelerate.framework` vDSP):

### 3.1 Jitter (Frequency Perturbation)
- **What it measures**: Cycle-to-cycle variation in the fundamental frequency period ($T_0$).
- **Vocal meaning**:
  - Healthy trained singer: Jitter < 0.8%.
  - High Jitter (> 1.5%): Vocal instability, lack of breath support, or physical fatigue.

### 3.2 Shimmer (Amplitude Perturbation)
- **What it measures**: Cycle-to-cycle variation in amplitude intensity.
- **Vocal meaning**:
  - Healthy singing: Shimmer < 3.0%.
  - High Shimmer (> 5.0%): Inconsistent air flow, vocal fry, or tension in the false vocal folds.

### 3.3 Harmonics-to-Noise Ratio (HNR)
- **What it measures**: Ratio of periodic energy to aperiodic noise in the vocal spectrum (dB).
- **Vocal meaning**:
  - Full resonant chest/mixed voice: HNR > 20 dB.
  - Breathy / Falsetto / Incomplete Closure: HNR < 12 dB (air escaping through glottal gap).
  - Strained / Pressed voice: High high-frequency noise, low low-frequency ratio.

### 3.4 Formants ($F_1, F_2, F_3, F_4$) & The "Singer's Formant"
- **$F_1$ (Vowel height / Jaw opening)**: High $F_1$ indicates open jaw.
- **$F_2$ (Vowel frontness / Tongue position)**: Front vowels (/i/, /e/) vs. Back vowels (/u/, /o/).
- **Singer's Formant (2.8 kHz - 3.2 kHz)**: Lowering the larynx creates acoustic impedance matching in the epilaryngeal tube, boosting volume by up to 20 dB without vocal cord effort. A local model can measure energy in the 2.8–3.2 kHz band relative to fundamental energy.

### 3.5 Vibrato Quality Index
- **Rate**: Measured via peak detection in the modulation spectrum of the pitch track (Ideal: 5.2 – 6.8 Hz). Below 4.5 Hz is a "wobble" (slack support); above 7.5 Hz is a "bleat / tremolo" (laryngeal tension).
- **Extent**: Modulation depth in cents (Ideal: $\pm 30$ to $\pm 60$ cents).

---

## 4. Pillar 2: Machine Learning Models for Technique Classification

Rather than relying purely on hand-crafted DSP thresholds, we train/fine-tune small, fast models optimized for Core ML and Apple Silicon:

### 4.1 Vocal Register Classifier (Chest vs. Head vs. Mixed Voice)
- **Architecture**: Lightweight Convolutional Network (MobileNetV4 or SqueezeNet) or a 2-layer MLP on top of Mel-spectrograms + MFCCs + $F_0$.
- **Task**: Predict frame-by-frame register:
  - `M1 (Chest / Modal)`
  - `M2 (Head / Falsetto)`
  - `Mixed Voice (Passaggio zone)`
- **Vocal Coach Utility**: Detects unexpected register breaks (e.g., student cracked into falsetto on a high note instead of blending into mix).

### 4.2 Phonation Type Detector
Classifies voice into 4 clinically and pedagogically established phonation modes:
1. **Flow Phonation (Ideal)**: Maximum acoustic output with minimum vocal strain; complete yet gentle vocal fold closure.
2. **Pressed Phonation (Strained)**: Over-adduction of vocal cords, excessive medial compression. The model flags this as danger for vocal strain.
3. **Breathy Phonation**: Incomplete closure, excessive air escape. Flagged as weak breath management.
4. **Resonant / Twang**: Narrowed epilaryngeal tube, bright upper harmonics.

### 4.3 Self-Supervised Audio Representations (WavLM / HuBERT Core ML)
- For deep nuance, use a quantized lightweight student model (e.g., `WavLM-Base` quantized via Core ML / Apple Neural Engine).
- Extracts rich acoustic embeddings that correlate directly with singer skill level, timbre warmth, and emotional expression.

---

## 5. Pillar 3: Pedagogical Diagnostic Matrix

The application maps quantitative symptoms to actionable singing diagnoses:

| Symptom / Measured Anomaly | Underlying Technique Flaw | Concrete Pedagogical Recommendation |
| :--- | :--- | :--- |
| **Pitch flat on sustained notes + HNR drops + RMS decays** | Collapsing breath support at the end of the phrase | *"Engage your abdominal intercostal support. Maintain forward breath pressure until the end of the note."* |
| **Pitch sharp on ascending intervals + Jitter > 2.0% + Formant shift upward** | Laryngeal elevation / throat straining (pulling chest voice too high) | *"Your larynx is rising as you sing higher. Try the 'silent yawn' technique or practice with a gentle 'Mum-mum-mum' to keep the larynx neutral."* |
| **Sudden drop in high-frequency spectral energy + register flip** | Involuntary register break (Passaggio crack) | *"You flipped abruptly from chest to falsetto at E4. Practice siren glides on 'Wee' to smooth the passaggio."* |
| **Vibrato rate > 7.5 Hz (Tremolo)** | Excessive jaw or tongue root tension | *"Your vibrato is tremolo-like. Relax your jaw and neck muscles; let the vibrato oscillate naturally from breath support."* |
| **Jitter > 2.5% + Shimmer > 6% + Pressed Phonation** | Glottal squeezing / hyperfunctional singing | *"Caution: Excessive vocal fold compression detected. Stop pushing air forcefully; sing with a gentle sigh to prevent vocal fatigue."* |

---

## 6. Pillar 4: Local LLM AI Vocal Coach (Apple MLX / Llama.cpp)

### 6.1 The Role of the Local LLM
While DSP and classifiers provide cold, hard numbers (`Jitter: 2.1%`, `Deviation: -34 cents`, `Register: Pressed M1`), a human student cannot interpret raw acoustics. 

The Local LLM acts as the **Empathetic Pedagogical Interpreter**:
1. Ingests structured JSON diagnostics from the audio pipeline.
2. Formulates conversational, encouraging, and highly specific guidance.
3. Generates targeted vocal exercises (scale patterns, vowel modifications, tongue/jaw release exercises).

### 6.2 Target Models for Apple Silicon M5 (24GB Unified Memory)
- **Recommended Model**: **`Qwen2.5-7B-Instruct-4bit`** or **`Llama-3.2-3B-Instruct`** running via **Apple MLX (`mlx-lm`)** or **`llama.cpp`** on Metal.
- **Inference Speed**: ~60–80 tokens/sec on M5 with 4-bit quantization, consuming < 4.5 GB of unified memory.
- **Zero Cloud / 100% Offline**: No subscription costs, zero latency spikes, total audio and critique privacy.

### 6.3 Structured Schema Example (LLM Input & Output)

#### Analysis Input to Local LLM:
```json
{
  "song_title": "Someone Like You",
  "target_phrase": "Never mind, I'll find someone like you",
  "pitch_accuracy_percent": 81.2,
  "median_deviation_cents": -24.5,
  "vocal_register": "pressed_chest",
  "jitter_percent": 2.3,
  "shimmer_percent": 5.4,
  "hnr_db": 14.1,
  "vibrato_rate_hz": 4.1,
  "struggle_notes": [
    {
      "note": "A4",
      "issue": "flat by 38 cents, high laryngeal tension, pressed phonation"
    }
  ]
}
```

#### Local LLM Structured Coaching Output:
```json
{
  "summary": "Great emotional commitment! You're hitting the lower phrases well, but reaching for the high A4 in 'someone' caused throat tension, pulling the note 38 cents flat.",
  "root_cause": "Pushing chest voice past your natural passaggio instead of modifying vowel shape and thinning vocal fold mass.",
  "technique_critique": {
    "breath_support": "Airflow became restricted on the climb to A4.",
    "vocal_register": "Over-compressed chest voice; needs lighter mix.",
    "resonance": "Pharynx is constricted; sound is trapped in the back of the throat."
  },
  "prescribed_exercises": [
    {
      "name": "Lip Trill Arpeggios",
      "purpose": "Balances subglottic pressure without laryngeal tension.",
      "pattern": "1-3-5-8-5-3-1 on /brrr/ up to A4"
    },
    {
      "name": "Vowel Narrowing ('Gug-gug-gug')",
      "purpose": "Keeps vocal folds thin and cords engaged without throat constriction.",
      "pattern": "5-tone scale centering on the target note"
    }
  ]
}
```

---

## 7. Implementation Roadmap & Tools

### Phase A: Voice Science DSP Extraction Module (`parselmouth` + `vDSP`)
- Integrate `praat-parselmouth` in the Python backend to extract Jitter, Shimmer, HNR, and Formant frequencies from practice takes.
- Implement real-time vibrato rate/depth estimation in Swift `RealtimePitchTracker`.

### Phase B: Vocal Register & Phonation Classifier (Core ML)
- Train a lightweight multi-task model on open vocal datasets (OpenCpop, VocalSet, M4Singer).
- Convert model to Core ML `.mlpackage` for zero-latency execution on the Apple Neural Engine.

### Phase C: Local LLM Engine Integration (`mlx-lm`)
- Bundle a quantized 4-bit instruction-tuned model (`Qwen2.5-3B` or `Qwen2.5-7B`) via MLX.
- Build a Python subprocess service in `analysis-engine/coach.py` that formats acoustic metrics and returns structured JSON coaching reports.

### Phase D: Native macOS UI Dashboard Integration
- Add "Technique Analysis" tab in PitchLab's Practice Studio:
  - **Vocal Strain Meter** (Green = Free & Resonant, Red = Pressed/Strained).
  - **Vocal Register Indicator** (Chest / Mix / Head).
  - **Vibrato Health Dial** (Hz and Cents).
  - **AI Coach Card**: Displays personalized diagnosis and targeted exercise buttons.
