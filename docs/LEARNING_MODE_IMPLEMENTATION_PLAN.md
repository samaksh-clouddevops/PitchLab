# Guided Learning Workflow

## Phases

1. **Listen and navigate** — import a track, view detected practice phrases, play or pause the selected phrase, seek through the full song, choose a phrase, repeat it, and slow playback with pitch-preserving time stretching.
2. **Match and sing along** — Match plays the analyzed vocal guide; Sing Along plays a local PCM copy of the full mix. Microphone pitch capture is aligned to the player timeline and the selected phrase. Headphones are recommended to limit reference audio bleed into the microphone.
3. **Review and improve** — score voiced frames against each target note using cents deviation and the selected tolerance. Show per-note pitch/coverage feedback, let the singer clear and retry a take, and save evaluated sessions in local SQLite for the Progress view.

## Validation (2026-11-24)

- Swift core suite: 6 tests passed, including A4/C4 pitch detection, silence gating, cents-based scoring, note-level feedback, and SQLite persistence across store instances.
- Python analysis suite: 4 tests passed on the repository's synthetic ground-truth fixtures. Fixed `test_yin.py` to import NumPy when pytest imports the test module.
- Real-song integration: analyzed `Jahaan (Acoustic).flac` from Downloads in center-cancel mode. Result: 214.452 seconds, 259 detected notes, 63 pause-delimited practice phrases. Original mix was decoded locally to a 44.1 kHz PCM 24-bit WAV for AVFoundation playback.
- Installed and launched `/Applications/PitchLab.app` version 1.2.0 (build 4). Manually imported the real song, confirmed phrase selection and playback timeline advancement, selected Sing Along, and confirmed microphone tracking and live attempt capture start. The recorded room/microphone frames were not evaluated or retained as a singing score.

## Current limits

- Phrase boundaries are based on pauses between detected notes; labels intentionally say “Phrase N” because this pass does not identify verse/chorus/lyrics.
- Playback is verified through the app state and advancing timeline. Listening quality depends on the local audio output device and stem-separation quality.
- Live capture startup was verified on-device. A deliberate sung take and its pedagogical score still need a singer-performed session for meaningful end-to-end quality validation.

## Musical context, lyric sheet, and MIDI (2026-11-24)

- The import pipeline now estimates a musical key and tempo locally. The Downloads track estimates E major and 152 BPM, with 76 BPM shown as the half-time alternative; rhythm analysis can be ambiguous between half-time and double-time.
- Practice now has a right-side Words & Notes sheet with note names, note times, durations, seeking, active-note highlighting, and a lyric area. Plain text lines are spread through the selected phrase; timestamped LRC lines follow their song timestamps. Lyrics can be pasted or imported from `.lrc`, and a web search opens to look up a source.
- Lyrics providers require licensed access to display full catalog lyrics in-app. This build does not scrape or reproduce online lyrics; users can import lyrics they have permission to use. A licensed synced-lyrics provider can be integrated later with developer credentials and display rights.
- Export Vocal Melody saves a standard MIDI file with note-on/off events, tempo, and key signature metadata from the full analyzed vocal contour.
- Added Python tests for the real Downloads track's key/tempo estimates and synthetic tone/click audio, plus a Swift MIDI structure test.

## Pitch alignment correction (2026-11-24)

- Offline pitch frames are timestamped at the center of their analysis window, so contour and note events no longer lead the sound by half a frame.
- Live pitch capture is mapped from the input buffer's host timestamp onto AVPlayer's media clock rather than stamped from the display-rate playhead. The live tracker also uses the active input device's sample rate.
- Re-ran the full Python analysis on `Jahaan (Acoustic).flac` and the Swift/Python suites. Installed the correction in app version 1.3.2 (build 7).
