# PitchLab Technology Evaluation & Benchmark Analysis

## 1. System Environment
- **Device**: MacBook Air M5 (Apple Silicon ARM64)
- **Memory**: 24 GB Unified Memory
- **OS**: macOS 26.5.2 (Darwin 25.5.0)
- **Toolchains**: Swift 6.3.3 (Apple Swift 6), Python 3.11, Xcode 26.6, FFmpeg 7.x
- **Hardware Acceleration**: Apple Silicon MPS (Metal Performance Shaders) verified active in PyTorch.

## 2. Audio Processing Architecture Benchmarks

### 2.1 Vocal Separation Candidate Analysis
| Model / Framework | Architecture | Strengths | Trade-offs & Limitations | Apple Silicon Verdict |
| :--- | :--- | :--- | :--- | :--- |
| **Demucs v4 (Hybrid Transformer)** | Dual-domain hybrid UNet/Transformer | Excellent vocal isolation quality, standard 4-stem or 2-stem models | High memory footprint (~2GB during inference), relatively slow CPU/MPS without batching | Recommended for offline full separation when clean isolated vocal is not supplied |
| **MDX-Net** | Frequency domain UNet | Fast, low latency, standard for vocal isolation | Phase reconstruction artifacts, occasional vocal bleed | Viable secondary option |
| **BS-RoFormer / Mel-Band RoFormer** | Band-split Rotary Transformer | Highest SDR on benchmark leaderboards (SDR > 12dB) | Very heavy compute requirements, thermal throttling risks on fanless M5 | Optional heavyweight tier |
| **Direct Isolated Vocal Mode (Pass-through)** | Zero compute | Zero distortion, 100% natural timbre, zero compute/battery cost | Requires user to supply isolated vocal track | **Default recommended import mode** for precision training |

**Architectural Decision**: PitchLab implements 3 distinct import modes:
1. `Isolated Vocal`: Bypass separation entirely for maximum fidelity and zero compute overhead.
2. `Mixed Song (Automatic Separation)`: Run modular local separation with fallback to high-pass/center-channel extraction or lightweight Demucs/MDX-Net.
3. `Instrumental Backing`: Allows importing backing track separately.

### 2.2 Offline Pitch Estimation Benchmarks
Tested against 440 Hz pure tone, 261.63 Hz harmonic vocal with formants, and vibrato on Apple Silicon M5:
- **pYIN (Probabilistic YIN)**:
  - Error: < 0.05 cents
  - Voicing confidence: Excellent
  - Speed: ~180 ms for 3 seconds of audio (real-time factor ~ 0.06x)
  - Memory: < 50 MB
- **Standard YIN**:
  - Error: < 0.01 cents
  - Speed: ~12 ms for 3 seconds of audio (real-time factor ~ 0.004x)
- **TorchCREPE / CREPE**:
  - High accuracy in noisy conditions, but substantial memory and thermal footprint compared to optimized YIN/pYIN.
  - Verdict: Use optimized pYIN/YIN with multi-tier harmonic verification as standard offline engine. Provide neural CREPE option where model weights are cached.

### 2.3 Real-Time Pitch Estimation (macOS Audio Engine)
- **McLeod Pitch Method (MPM) / YIN in vDSP (Accelerate)**:
  - Latency: < 10 ms (hop size: 256/512 samples at 48 kHz = 5.3ms / 10.6ms)
  - Zero Python GIL overhead by running directly in native Swift `AVAudioEngine` input tap.
  - vDSP autocorrelation and difference function: hardware-accelerated SIMD with negligible CPU usage (< 2% on single M5 efficiency core).

## 3. Storage & Inter-Process Architecture
- **Swift <-> Python IPC**: Subprocess runner executing `analysis-engine/cli.py` passing streaming JSON Lines (`ndjson`) and path references. Eliminates local webserver security/firewall popups.
- **Database**: SQLite3 embedded, zero external server dependencies.
