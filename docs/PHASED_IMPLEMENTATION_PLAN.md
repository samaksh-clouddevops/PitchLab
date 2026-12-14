# PitchLab Local AI Vocal Technique & Coach: Phased Implementation Plan

## 1. Document Overview & Objective
This document outlines the detailed, phase-by-phase engineering roadmap for integrating **Local AI Vocal Technique Analysis** and **Intelligent Vocal Coaching** into PitchLab.

All processing runs **100% locally and offline** on Apple Silicon (M-series, Apple Neural Engine, Metal, Accelerate framework, and MLX), adhering to the zero-cloud, privacy-first mandate.

---

## 2. High-Level Architecture Overview

```
                                      +------------------------------------+
                                      |   PitchLab Native App (SwiftUI)    |
                                      +------------------------------------+
                                                        |
                            +---------------------------+---------------------------+
                            |                                                       |
                            v                                                       v
            +-------------------------------+                       +-------------------------------+
            |  Real-Time Native DSP Stream  |                       |  Post-Take Diagnostic Engine  |
            | (AVAudioEngine + vDSP SIMD)   |                       |   (Python Backend via IPC)    |
            | - Live Pitch & Cent Deviation |                       | - Jitter, Shimmer, HNR (Praat)|
            | - Real-time Vibrato Tracking  |                       | - Formant & Singer Formant    |
            | - Real-time RMS & Silence Gate|                       | - Register/Phonation Detector |
            +-------------------------------+                       +-------------------------------+
                                                                                    |
                                                                                    v
                                                                    +-------------------------------+
                                                                    |   Local AI Coach Engine       |
                                                                    |     (Apple MLX / Metal)       |
                                                                    | - Quantized Qwen2.5-7B/3B     |
                                                                    | - Structured JSON Diagnostics |
                                                                    | - Tailored Singing Exercises  |
                                                                    +-------------------------------+
```

---

## 3. Phase Breakdown

| Phase | Title | Primary Objective | Key Deliverables & Milestones | Est. Timeline |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 1** | **Acoustic Voice Science DSP Foundation** | Extract physical vocal biomarkers (Jitter, Shimmer, HNR, Formants, Vibrato) | - Integrate `praat-parselmouth` into `.venv`<br>- `analysis-engine/technique/dsp_extractor.py`<br>- Unit tests against synthetic and real vocal takes | Week 1 |
| **Phase 2** | **Vocal Diagnostic Matrix & Rule Engine** | Correlate acoustic anomalies to specific vocal flaws (throat tension, collapsed breath, passaggio breaks) | - `analysis-engine/technique/diagnostic_matrix.py`<br>- Structured Diagnostic JSON Schema<br>- Unit tests verifying standard vocal failure scenarios | Week 2 |
| **Phase 3** | **Local LLM Engine Integration (Apple MLX)** | Embed local LLM for conversational, empathetic coaching and custom exercise generation | - Setup `mlx-lm` in Python runtime<br>- Quantized `Qwen2.5-3B` or `7B` 4-bit packaging<br>- `analysis-engine/coach/llm_coach.py` with strict JSON schema | Week 3 |
| **Phase 4** | **Swift IPC & Data Bridge** | Seamless, asynchronous communication between Swift GUI and the Local AI Coach | - Swift Codable models for Technique & Coaching<br>- Subprocess runner in `PitchLabCore/AudioEngine`<br>- Progress streaming and non-blocking background queue | Week 4 |
| **Phase 5** | **Native UI & Practice Studio Integration** | Beautiful, informative macOS UI with real-time vocal feedback & AI Coach card | - Real-time Vocal Tension & Vibrato Meters<br>- Post-take "AI Coach Critique" overlay<br>- Interactive Exercise Player in Practice Studio | Week 5 |
| **Phase 6** | **Performance Optimization, Evals & Packaging** | Memory management for fanless M5, latency profiling, and standalone app bundling | - Metal memory pooling (< 4.5 GB peak)<br>- Latency benchmark (< 2.5s generation time)<br>- Final Release build in `/Applications/PitchLab.app` | Week 6 |

---

## 4. Detailed Phase Specifications

### Phase 1: Acoustic Voice Science DSP Foundation

#### Objectives
Implement scientific extraction of fundamental acoustic voice parameters that reflect vocal fold health and physical singing mechanics.

#### Tasks & Components
1. **Environment Setup**:
   - Add `praat-parselmouth` and `scipy` signal processing utilities into `PitchLab/.venv`.
2. **Acoustic Feature Extractor (`analysis-engine/technique/dsp_extractor.py`)**:
   - **Jitter (Frequency Perturbation)**: Local, RAP (Relative Average Perturbation), PPQ5. Measures cycle-to-cycle frequency variations reflecting breath support and muscle tremors.
   - **Shimmer (Amplitude Perturbation)**: Local, APQ3, APQ5, DDA. Measures cycle-to-cycle volume stability.
   - **Harmonics-to-Noise Ratio (HNR)**: Measures periodic harmonic energy vs. aperiodic turbulence (identifies breathiness vs. resonance vs. pressed voice).
   - **Formant Extraction ($F_1$ to $F_4$)**: Burg method tracking vocal tract resonance and vowel openness.
   - **Singer's Formant Power Ratio**: Compares energy in 2.8 kHz – 3.2 kHz relative to 0 – 2 kHz.
   - **Vibrato Analysis**: Calculates modulation frequency (Hz), extent (cents), and regularity.
3. **Automated Verification**:
   - Generate synthetic test signals with controlled jitter (0.2% vs. 3.0%), controlled noise ratios, and vibrato rates (5.5 Hz vs. 8.0 Hz).
   - Verify extractor outputs against known ground-truth parameters.

#### Acceptance Criteria
- DSP extractor processes a 5-second vocal take in < 150 ms.
- Synthetic ground-truth tests pass with < 5% estimation error.

---

### Phase 2: Vocal Diagnostic Matrix & Rule Engine

#### Objectives
Translate raw numerical acoustic biomarkers into concrete singing diagnoses before sending to the LLM.

#### Tasks & Components
1. **Diagnostic Rule Engine (`analysis-engine/technique/diagnostic_matrix.py`)**:
   - Classify phonation mode:
     - `Flow Phonation` (Optimal): Jitter < 0.8%, Shimmer < 3%, HNR > 20 dB.
     - `Pressed Phonation` (Strained): High upper harmonics, Jitter > 1.5%, high tension index.
     - `Breathy Phonation` (Weak closure): HNR < 12 dB, low high-frequency energy.
   - Detect breath support exhaustion:
     - Pitch drifting flat at end of phrase + RMS amplitude decay + rising jitter.
   - Detect passaggio register breaks:
     - Abrupt fundamental frequency discontinuity + sudden drop in spectral centroid.
   - Detect vibrato anomalies:
     - Wobble (< 4.8 Hz) vs. Bleat/Tremolo (> 7.2 Hz) vs. Natural (5.2 – 6.8 Hz).
2. **Standardized JSON Diagnostic Schema**:
   - Defines structured contract between DSP diagnostic rules and the LLM coach.

#### Acceptance Criteria
- Fully deterministic output: Identical audio input produces identical diagnostic JSON.
- Unit tests covering 10 distinct singing failure modes (flat drift, pitch strain, breathiness, octave jump, tremolo).

---

### Phase 3: Local LLM Engine Integration (Apple MLX)

#### Objectives
Deploy a state-of-the-art local instruction-tuned LLM optimized for Apple Silicon Metal GPU to act as the empathetic singing coach.

#### Tasks & Components
1. **Model Selection & Quantization**:
   - Framework: **Apple MLX (`mlx-lm`)** for direct Unified Memory and Metal acceleration.
   - Primary Candidate: `mlx-community/Qwen2.5-7B-Instruct-4bit` (exceptional reasoning and strict JSON schema adherence).
   - Fallback/Lightweight Candidate: `mlx-community/Qwen2.5-3B-Instruct-4bit` or `Llama-3.2-3B-Instruct-4bit` (ultra-fast, < 2.5 GB memory).
2. **Coach Prompt Architecture & System Prompting**:
   - Role: World-class, supportive, scientifically grounded vocal coach.
   - Instructions: Explain *physical sensation* (jaw, soft palate, diaphragm) and prescribe specific vocal exercises (lip trills, siren glides, straw phonation).
   - Strictly enforced JSON output format.
3. **Inference Pipeline (`analysis-engine/coach/llm_coach.py`)**:
   - Takes Phase 2's diagnostic JSON, invokes `mlx-lm.generate`, and outputs validated pedagogical guidance.

#### Acceptance Criteria
- First token generation < 400 ms on Apple Silicon M5.
- Output strictly conforms to JSON schema 100% of the time (validated with Pydantic).
- Model runs completely offline with zero external network requests.

---

### Phase 4: Swift IPC & Data Bridge

#### Objectives
Connect the native macOS Swift frontend to the Python diagnostic and MLX LLM engine via low-latency local inter-process communication.

#### Tasks & Components
1. **Swift Codable Models (`PitchLabCore/Models/TechniqueModels.swift`)**:
   - `VocalTechniqueReport`, `AcousticBiomarkers`, `VocalExercise`, `CoachCritique`.
2. **Asynchronous Subprocess Service (`PitchLabCore/Storage/CoachService.swift`)**:
   - Non-blocking execution using Swift concurrency (`async/await`, `Task`).
   - JSON-lines streaming over standard pipes (`stdin`/`stdout`).
   - Cancellation support if user restarts or navigates away.

#### Acceptance Criteria
- Zero GUI thread freezing during analysis or LLM inference.
- Reliable subprocess lifecycle management (no zombie Python processes).

---

### Phase 5: Native UI & Practice Studio Integration

#### Objectives
Present vocal technique insights and AI coaching within a clean, professional, non-intimidating macOS interface.

#### Tasks & Components
1. **Real-Time Technique HUD**:
   - Live **Vocal Strain Indicator** (Green = Free, Amber = Approaching Strain, Red = Pressed).
   - Live **Vibrato Quality Dial** (Rate in Hz, Depth in Cents).
2. **Post-Take "AI Vocal Coach" Drawer / Card**:
   - "Why did this happen?" expandable explanation.
   - Anatomical guidance (e.g., *"Lower your larynx like a quiet yawn"*).
3. **Interactive Vocal Exercise Launcher**:
   - Clickable exercise cards: "Start 2-Minute Lip Trill Warmup".
   - Plays guide tone/arpeggio and monitors the user's corrective practice attempt.

#### Acceptance Criteria
- 60 FPS smooth rendering on Apple Silicon Retina displays.
- Dark mode native aesthetics matching Logic Pro and Melodyne standards.

---

### Phase 6: Performance Optimization, Thermal Tuning & Packaging

#### Objectives
Ensure the entire pipeline runs sustainably on a fanless MacBook Air M5 without thermal throttling or excessive battery drain.

#### Tasks & Components
1. **Memory & Thermal Profiling**:
   - Cap MLX memory cache to 4.5 GB of Unified Memory.
   - Evict model weights from active memory during idle periods (configurable standby timeout).
2. **End-to-End Latency Optimization**:
   - End-to-end time from stopping a 15-second practice take to viewing full AI feedback: < 2.5 seconds.
3. **Application Packaging**:
   - Package all dependencies, MLX models, and release binaries into `/Applications/PitchLab.app`.
   - Update `scripts/build.sh` and `scripts/test.sh`.

#### Acceptance Criteria
- Sustained practice session (15+ minutes) causes zero thermal throttling on MacBook Air M5.
- Automated tests pass across all components.

---

## 5. Development Checklist & Status

- [ ] **Phase 1: Acoustic Voice Science DSP Foundation**
  - [ ] Add `praat-parselmouth` to `PitchLab/.venv`
  - [ ] Implement `dsp_extractor.py` (Jitter, Shimmer, HNR, Formants, Vibrato)
  - [ ] Create synthetic test fixtures & test suite
- [ ] **Phase 2: Vocal Diagnostic Matrix & Rule Engine**
  - [ ] Implement `diagnostic_matrix.py` mapping acoustics to flaws
  - [ ] Validate 10 singing error patterns
- [ ] **Phase 3: Local LLM Engine Integration (Apple MLX)**
  - [ ] Integrate `mlx-lm` for Apple Silicon Metal inference
  - [ ] Quantize and configure `Qwen2.5-3B/7B` model
  - [ ] Build strict JSON prompt engineering pipeline
- [ ] **Phase 4: Swift IPC & Data Bridge**
  - [ ] Create Swift Codable models (`TechniqueModels.swift`)
  - [ ] Build background async Subprocess service
- [ ] **Phase 5: Native UI & Practice Studio Integration**
  - [ ] Build Technique HUD and Vocal Strain Meter
  - [ ] Build AI Vocal Coach Card & Exercise Launcher
- [ ] **Phase 6: Performance Optimization, Thermal Tuning & Packaging**
  - [ ] Profile memory and thermal impact on M5
  - [ ] Update `/Applications/PitchLab.app` build scripts
