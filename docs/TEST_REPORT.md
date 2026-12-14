# PitchLab Test Report & Benchmark Results

## 1. Test Execution Summary
- **Date**: 2026-11-24
- **Test Machine**: Apple MacBook Air M5, 24 GB Unified Memory, macOS 26.5.2
- **Test Frameworks**: Swift Testing Library, PyTest / Custom Synthetic Verifiers

| Component | Test Case | Target Metric | Measured Result | Status |
| :--- | :--- | :--- | :--- | :--- |
| **Swift DSP Engine** | 440.0 Hz Pure Tone | Cents error < 0.5c | **0.07 cents error** (detected 440.02 Hz) | **PASSED** |
| **Swift DSP Engine** | 261.63 Hz C4 Tone | Cents error < 1.0c | **0.12 cents error** | **PASSED** |
| **Swift DSP Engine** | Silence & Noise Gate | RMS < 0.008 | Voicing = 0.0, f0 = 0.0 Hz | **PASSED** |
| **Python Analysis** | YIN on Sine A4 | Fast convergence | 41.7 ms for 3s audio, conf 0.95 | **PASSED** |
| **Python Analysis** | Note Segmentation | 4 notes in C Maj | Extracted C4, E4, G4, C5 accurately | **PASSED** |
| **Scoring Engine** | Tolerance Tier Eval | Within 30 cents | 100% pitch accuracy recorded for +-8c | **PASSED** |
| **End-to-End Pipeline** | Full CLI Song Import | JSON Export | Generated analysis.json with stems | **PASSED** |

## 2. Latency Benchmarks
- **vDSP Pitch Processing Time**: < 1.8 ms per 2048-sample block on Apple M5.
- **Audio Feedback Latency**: End-to-end input-to-display latency estimated < 35 ms, well within the 100 ms target threshold.
- **Thermal Footprint**: Fanless operation remains cool; single efficiency core load < 3%.
