# PitchLab UI audit and redesign

## Original state

- The app used a persistent navigation sidebar and placeholder-heavy pages for a learning path, history, and analytics.
- Several screens showed hard-coded songs, stars, recordings, and scores as if they were real user data.
- Practice centered on a piano-roll view with limited hierarchy and no clear path from import to singing.
- File analysis ran synchronously on the UI task; the live contour used an assumed 20 ms interval.
- The app did not compile because `.toolbarRole(.navigationStack)` is unavailable on macOS.

## Current direction

PitchLab is a focused native practice instrument. A compact segmented workspace switcher lives in the macOS toolbar; the persistent browser-like sidebar is removed. Home gives a single next step, while Practice gives most of the window to the pitch timeline. System controls, semantic colors, keyboard shortcuts, an honest empty state, and restrained cards keep the interface familiar to macOS users.

## Implemented

- Toolbar destinations for Home, Songs, Practice, Progress, and Vocal Profile.
- Import through the toolbar or Command-O, with analysis running off the main thread.
- Song list and Home state based on the actual imported analysis.
- Piano roll with note labels, pitch contours, a time ruler, a keyboard, and click-to-seek.
- Real-time microphone start/stop, captured-frame timestamps, clear-take, and evaluation actions.
- Empty states replace invented song, mastery, session, and analytics values.
- Vocal profile and existing calibration wizard remain available.
- The audio engine keeps the original two-argument pitch callback for existing consumers and adds a timestamped callback for the practice display.

## Known limits

Song library and evaluated takes are session-only; they are not persisted. The current app has no reference audio playback, recording archive, loop editor, or real historical analytics. Live microphone permission and capture were not exercised in this visual review. The scoring implementation still contains heuristic timing/duration terms; its result should be interpreted as a practice estimate.
