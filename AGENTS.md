# PitchLab Engineering Instructions & Persistent Architecture Guidelines

## Architecture & Technology Stack
- **macOS Native Frontend**: Swift 6, SwiftUI, AppKit integration, AVAudioEngine for real-time low-latency I/O (48kHz/native, circular buffers), Accelerate framework (vDSP) for real-time DSP, SwiftUI Canvas/Metal rendering at 60 FPS.
- **Analysis Engine**: Python 3.11 isolated venv (`PitchLab/.venv`). Modular DSP & ML pipeline. Offline pitch estimation using robust hybrid DSP (optimised pYIN/YIN + harmonic verification, with optional neural CREPE/TorchCREPE when available).
- **Inter-Process Communication (IPC)**: Swift subprocess spawning the Python worker (`analysis-engine/cli.py`) communicating via structured JSON Lines (stdin/stdout) and binary float buffers for maximum efficiency and rock-solid reliability without unnecessary HTTP/network overhead.
- **Persistent Storage**: SQLite3 (embedded in Swift/Python), storing song metadata, stem references, continuous pitch contours, note events, phrase boundaries, session metrics, and user practice recordings. macOS Application Support directory: `~/Library/Application Support/PitchLab/`.

## Key Design Principles
1. **Local-First & Offline**: Never send audio, recordings or metadata to external servers. No cloud dependencies or paid APIs.
2. **Deterministic & Scientifically Validated**: Pitch error measured strictly in cents: `1200 * log2(user_f0 / ref_f0)`. Tolerance tiers: Beginner (50c), Intermediate (30c), Advanced (15c).
3. **Continuous Pitch Preservation**: Never reduce singing solely to quantized MIDI blocks. Maintain both continuous f0 contours and estimated note segments.
4. **Thermal & Battery Optimization**: M-series Apple Silicon fanless considerations. Use Accelerate vDSP for SIMD operations, vectorized NumPy, avoid hot polling loops.
5. **No Placeholders or Fake Data**: Never use mock or simulated pitch values in working features. Tests must be executed against synthetic fixtures or real verified audio.

## File Hierarchy
- `PitchLab/macos-app/`: Xcode / Swift Package project containing App, AudioEngine, PitchTracker, PianoRoll, PracticeEngine, Storage.
- `PitchLab/analysis-engine/`: Python package (`audio_import`, `vocal_separation`, `pitch_analysis`, `note_segmentation`, `song_segmentation`, `cli.py`).
- `PitchLab/shared/schemas/`: JSON schemas for IPC and storage interchange.
- `PitchLab/shared/fixtures/`: Synthetic ground-truth WAV files (sine sweeps, vibrato, steady tones) with known frequency annotations.
- `PitchLab/docs/`: Technology evaluations, architecture, PRD, test reports, and benchmarks.
- `PitchLab/scripts/`: Build, test, and benchmark automation scripts.
