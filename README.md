# PitchLab

> Professional, local-first macOS singing trainer combining the precision of Melodyne, the interactive visualization of FL Studio, and the feedback of Yousician.

---

## Architecture Overview
- **Native macOS Frontend (`macos-app`)**: Swift 6, SwiftUI Canvas 60 FPS visualizer, `AVAudioEngine` for low-latency audio capture, Apple Accelerate framework (vDSP) for real-time DSP.
- **Local Analysis Backend (`analysis-engine`)**: Python 3.11 virtual environment, vectorized YIN f0 estimation, microtonal note segmentation, song chapter breakdown.
- **No Cloud Dependencies**: 100% offline and private. No user audio is ever transmitted over the network.

---

## Quickstart

### 1. Build and Test Swift Native Engine
```bash
cd PitchLab/macos-app
swift test
swift run PitchLabCli
```

### 2. Run Python Analysis Engine
```bash
cd PitchLab
source .venv/bin/activate
python analysis-engine/cli.py --audio shared/fixtures/stepped_melody_c_major.wav --outdir /tmp/pitchlab_test_out --mode isolated_vocal
```

### 3. Run Full Verification Suite
```bash
./PitchLab/scripts/test.sh
```

---

## Documentation
- [Persistent Agent Guidelines](file:///Users/samaksh/Documents/GTAVI/PitchLab/AGENTS.md)
- [PRD](file:///Users/samaksh/Documents/GTAVI/PitchLab/docs/PRD.md)
- [Technology Evaluation](file:///Users/samaksh/Documents/GTAVI/PitchLab/docs/TECHNOLOGY_EVALUATION.md)
- [System Architecture](file:///Users/samaksh/Documents/GTAVI/PitchLab/docs/ARCHITECTURE.md)
- [Test Report & Benchmarks](file:///Users/samaksh/Documents/GTAVI/PitchLab/docs/TEST_REPORT.md)
