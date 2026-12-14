# PitchLab Product Requirements Document (PRD)

## 1. Product Summary
PitchLab is a professional, local-first macOS application designed for singers of all skill levels to master vocal pitch, timing, and phrasing through precision audio analysis, interactive piano-roll feedback, and structured gamified learning.

## 2. Core User Personas
- **Aspiring Vocalist**: Needs immediate, non-judgmental, visual feedback on pitch accuracy and guidance on hitting difficult intervals.
- **Experienced Singer / Vocal Coach**: Requires detailed continuous pitch contour inspection (microtonal vibrato, portamento, slides) and song chapter breakdown without equal-temperament quantization artifacts.

## 3. Key Feature Specifications
1. **Audio Import & Ingestion**:
   - Supports MP3, WAV, FLAC, M4A, AAC, AIFF with duplicate detection via SHA-256 hash.
   - Three separation modes: Isolated Vocal (zero distortion, recommended), Center Extraction, and Full Model Separation.
2. **Audio Analysis Engine**:
   - Continuous f0 contour extraction with confidence filtering and silence detection.
   - Note segmentation preserving microtonal deviations and duration metrics.
   - Song structure segmentation (Intro, Verse, Chorus, Outro, Phrases).
3. **Interactive Piano-Roll Visualizer**:
   - Time vs. Pitch (MIDI semitones and continuous curve).
   - Reference vocal contour (purple) vs. Live user pitch (emerald green).
   - Melodyne-style note blocks with customizable zoom and playhead cursor.
4. **Real-time Practice & Scoring**:
   - Low-latency native input capture via `AVAudioEngine` and Apple Accelerate vDSP.
   - Pitch accuracy scoring measured strictly in cents (`1200 * log2(f_user / f_ref)`).
   - Configurable skill tiers: Beginner (50c), Intermediate (30c), Advanced (15c).
