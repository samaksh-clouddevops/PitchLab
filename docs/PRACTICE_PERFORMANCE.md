# Practice performance verification

## Automated checks

From `macos-app` on macOS 14 or newer, use a Swift 6 toolchain. Run `swift test` and `swift build -c release`. Run `swift test -c release --filter PracticePerformanceTests.longSession` three times after the build. Keep the median elapsed time alongside the machine model, power mode, OS and Swift version.

The benchmark builds a continuous reference and replays 30 minutes of synthetic 440 Hz vibrato (±35 cents, 5 Hz) at 512-frame hops on a 48 kHz clock. It measures layout construction, trace appends, timing samples and viewport lookups, **not** audio I/O, YIN processing or drawing. It checks that rolling display storage stays bounded and retains the last measurement. There is no wall-clock pass threshold across machines.

`GuidedLoopTests` covers clipping, reverse selection, gaps, tempo, speed and fixed-window scoring. `PitchInputQueueTests` forces overflow and checks recovery and counters. `PracticePerformanceTests` also checks eviction on budget changes and expiry of old timing samples.

## Native playback checks

Use a local song with known tempo, pauses and notes crossing phrase boundaries. Use headphones for microphone checks. Do not upload the audio or logs.

1. In Listen, zoom 1× → 16×. Pan left and right to both song edges. Center, drag to seek, then enable Draw A–B and drag backwards across a phrase boundary. Confirm the selection follows the pointer and 50 ms edits never invert the range. At 1× a dense beat grid should disappear, not alias into solid fill.
2. Enable the count-in at 80% speed. For a detected 120 BPM pulse, expect four clicks spaced 625 ms apart. Cancel during the second beat and check that no later clicks, playback or capture continue. Restart and verify the first note follows the count-in. No tempo means no beat grid or count-in.
3. Loop in Match with speed steps enabled. Verify 80 → 85 → 90 → 95 → 100%, no change mid-pass, no next-phrase audio past B, no count-in on automatic repeats, and no frames carried across passes. Pause to loop a weak note from feedback. Check that a silent loop and manual evaluation both leave history, key progress and mastery unchanged. Clear A–B, finish a complete phrase and verify it saves normally.
4. Switch key, song and practice modes. Check the selected notes and audio still match. A controlled comparison or retest should not allow drawing a loop. In Performance review, compare two compatible saved takes and one with a different key. Verify the unmatched take is excluded. Seek from all displayed waveforms. Confirm gray indicates no pitch, not perfect pitch.

## Live diagnostics and endurance

Enable Practice diagnostics from the gauge. Readouts refresh once a second while visible. The 95th percentile (p95) is the interval at or below which 95% of the latest 240 measurements fall. The roll measures UI update times, not GPU presentation. Queue wait measures time from copying a microphone block until the worker starts analysis. Drops count rejected pitch blocks in that capture. Pitch age runs from a voiced analysis window's center to main-thread delivery, including confirmation by the voice gate. It is not speaker-to-mic latency. RSS is app resident memory, excluding the Python subprocess; preview usage is cache cost including minimum per-entry charges, not total memory.

Repeat the same 30-minute practice session in Maximum, Balanced and Battery Saver with the same window, device and song. Sample UI p95/max, queue p95, drops, pitch p95, RSS and cache usage after warm-up and every five minutes. Include pause/resume, rapid phrase changes, a full-song pass, Focus Mode and switching profiles mid-song. Check that the preview budget shrinks immediately, drops remain zero under normal load, and the rolling trace and cache plateau. Investigate increases rather than assuming a fixed FPS or latency guarantee. Verify actual frame pacing with Instruments Animation Hitches, memory with Allocations and CPU with Time Profiler. Repeat on 60 Hz and high-refresh displays when available.