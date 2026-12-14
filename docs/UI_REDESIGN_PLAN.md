# UI redesign plan

## Completed

- Audited the existing SwiftUI screens and removed fabricated library, history, mastery, and analytics content.
- Established the focused practice direction and shared semantic colors, type styles, and spacing values.
- Replaced the persistent side menu with a native toolbar workspace switcher.
- Added a truthful Home, Songs, Progress, and Vocal Profile state, retaining the calibration flow.
- Reworked the practice timeline and added real import, microphone, clear-take, seek, and evaluation actions.
- Moved song analysis off the main UI task and added capture-time timestamps while preserving the existing audio callback API.
- Built and passed the four existing DSP/scoring tests; reviewed the native window and analyzed the requested Downloads FLAC.

## Follow-up

- Persist imported songs and evaluated practice takes.
- Add reference audio playback and phrase selection/looping after those controls are wired to the audio timeline.
- Add honest historical progress charts when stored session data exists.
- Review dark appearance, accessibility/VoiceOver, alternate window sizes, and sustained long-contour rendering.
- Refine pitch outlier/octave handling based on listening review and verified annotated audio.
