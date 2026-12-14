# PitchLab System Architecture

```
+---------------------------------------------------------------------------------+
|                                Native macOS App                                 |
|                               (SwiftUI + AppKit)                                |
|                                                                                 |
|  +--------------------+   +-----------------------+   +----------------------+  |
|  |  Navigation / Hub  |   | Piano-Roll Canvas     |   | Practice Engine      |  |
|  |  (Library / Stats) |   | (60 FPS Accelerate)   |   | (Scoring & Feedback) |  |
|  +--------------------+   +-----------------------+   +----------------------+  |
+---------------------------------------+-----------------------------------------+
                                        |
                   Native Audio Stream  |  Subprocess JSON IPC
                                        v
+---------------------------------------+-----------------------------------------+
|                  AVAudioEngine & Accelerate vDSP Tracker                        |
|  - Real-time input tap (48kHz native)                                           |
|  - Circular difference buffer & CMNDF in SIMD                                   |
|  - Zero Python GIL overhead in real-time loop (< 2ms callback latency)          |
+---------------------------------------------------------------------------------+
                                        |
                   Asynchronous Calls   |
                                        v
+---------------------------------------------------------------------------------+
|                      Python 3.11 Local Analysis Engine                          |
|  - audio_import (SHA256, format decoders)                                       |
|  - vocal_separation (isolated vocal pass-through / mid-side / demucs)            |
|  - pitch_analysis (vectorized YIN, harmonic verification)                       |
|  - note_segmentation (continuous f0 to note events with microtonal preservation)|
|  - song_segmentation (intro/verse/chorus/phrases)                               |
+---------------------------------------------------------------------------------+
```
