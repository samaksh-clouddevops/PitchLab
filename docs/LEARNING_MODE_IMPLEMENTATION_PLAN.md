# Guided Learning Workflow

## Phases

1. **Listen and navigate** — import a track, view detected practice phrases, play or pause the selected phrase, seek through the full song, choose a phrase, repeat it, and slow playback with pitch-preserving time stretching.
2. **Match and sing along** — Match plays the analyzed vocal guide; Sing Along plays a local PCM copy of the full mix. Microphone pitch capture is aligned to the player timeline and the selected phrase. Headphones are recommended to limit reference audio bleed into the microphone.
3. **Review and improve** — score voiced frames against each target note using cents deviation and the selected tolerance. Show per-note pitch/coverage feedback, let the singer clear and retry a take, and save evaluated sessions in local SQLite for the Progress view.
4. **Guided key progression** — choose a starting key and move toward a goal one semitone at a time.

## Guided key progression

- [x] **Starting key.** Preview and adjust by ±1 semitone within ±4. Show the recording and practice ranges. Suggest only a shift that fits the calibrated comfortable range, never based on scoring difficulty.
- [x] **Singer-controlled progression.** Require three comparable takes (see README for thresholds). Ask about comfort before suggesting a step such as −3 → −2 → −1 → 0. Never advance automatically.
- [x] **Offline rendering.** Praat pitch-tier manipulation and overlap-add for the mono voice; a streaming phase vocoder for the backing. Never play the original mix over a shifted reference. Reset bypasses the renderer. `test_practice_key.py` checks two synthetic vowels across all eight shifts at native speed: pitch error <5 cents, relative drift of measured F1–F3 <5%, sample count unchanged. This is not a guarantee for real singing.
- [x] **Practice in sync.** Shift previews, notes, continuous pitch, live guidance and scoring from the original analysis. Persist the current and goal offsets per import and save the take context alongside each score.
- [ ] **Mac release checks.** Listen to isolated singing and separated songs at ±1 and ±4 at 100%, 80% and 65%. Compare vowels, consonants, vibrato, backing attacks and stereo image. Measure pitch and formants after speed processing. Toggle each track and both together; check repeat boundaries, microphone timing and MIDI export. Decline a step, accept a later one, reopen the song, verify history, then reset to the unmodified mix. Test a missing renderer dependency and confirm no mismatched audio and targets.

## Personalized range tracking

- [x] **Comparable targets.** Review the latest 200 saved takes independently of history pagination. Group by sounding MIDI note after transposition, across songs and keys, using the selected speed and tolerance. Exclude incomplete selections, mixed speeds, other-octave matching, legacy results without evidence, and targets under 200 ms or below 0.6 reference confidence.
- [x] **Match and hold.** Measure against the recorded pitch curve where available. Each eligible occurrence needs at least three voiced frames, 85% in tune and 85% voiced coverage. For a target lasting at least 600 ms, also require a continuous in-tune run covering 60% of the target in song time. A note counts once per take and all eligible repeats must match.
- [x] **Consistency versus comfort.** Use the latest five eligible takes per pitch. Require at least three takes and 80% matches for consistency. Also require two matched takes rated comfortable and no negative rating in that window for the comfortable list. Ratings apply to the whole take, not individual notes. A negative rating on a take in the active key streak clears the streak. Clearing a rating doesn't restore a streak.
- [x] **Trends and exercises.** Show improvement only when a currently consistent, comfortable target had at most two matches and at least two ratings in the preceding five takes. Repeated problems (twice in at least three takes) can prompt a focused exercise. The key picker filters exercises to targets in the current selection. The report describes practiced targets, not a continuous vocal range, a physiological diagnosis or progress across distinct days.
- [ ] **Mac release checks.** Follow the [practice and history checks](../README.md#3-verify-on-macos) with a singer. Check interrupted holds and ascending intervals at two speeds, and verify that changing the key groups evidence by the shifted pitch without changing calibration.

## Guided hum, vowel and lyric comparison

- [x] **Controlled steps.** Compare hum, “oo”, “ah” and lyrics at 80%, then lyrics at full speed. Each step needs a complete selection, the same song, phrases, key, mode, tolerance and ordered target IDs. Other-octave matching and repeat are off. A singer can retry or explicitly advance; no automatic progression.
- [x] **Shared notes.** Match by occurrence, not pitch name. Require eligible reference notes (at least 200 ms, confidence ≥0.6), at least three voiced frames and ≥60% coverage at every step. A partial or disjoint take can't advance. Save the step with each score and the comparison on the final take. Keep these controlled tasks out of range and key progression.
- [x] **Coaching heuristics.** Compare the weaker vowel with humming, lyrics with the weakest of the three controls, and full-speed words with slower words. Look for ≥80% in tune dropping to ≤65% with a gap of ≥20 percentage points. Prefer a clear pitch contrast; otherwise check distinct word entrances (within 90 ms at slow speed but ≥160 ms off at full speed), then consistently weak slow attempts. Report unclear evidence instead of guessing. One take per prompt cannot identify anatomy, phonemes, register or causation.
- [ ] **Mac release checks.** Run the [local recording regression](../README.md#optional-real-vocal-comparison-test-macos). In Lesson, retry a step, evaluate early, change selection, leave during playback preparation and mark a take uncomfortable. Check speed restoration, report history after relaunch, and that key and range progress remain independent. Repeat with the singer following all prompts in one comfortable key.

## Interactive corrective exercises

- [x] **Hear and practice.** Use the measured pitch of a reliable Lesson target or final comparison occurrence in the selected key. Play locally synthesized tones and show the same timed bars on the piano roll. Capture the singer separately, including microphone timing correction and live cues.
- [x] **Three repetitions.** Adapt the prompt, interval, hold, entry or tempo to the exercise. Use fixed time windows without alignment or octave folding. Show pitch and coverage feedback, allow retry, and keep drill attempts out of song progress.
- [x] **Song retest.** Compare the same note occurrence after a complete take with matching song, selection, speed, key, mode, tolerance and comparison group. Save repetition summaries with that retest. Withhold pitch differences when either take lacks enough voice.
- [ ] **Mac release checks.** Run the [exercise checks](../README.md#practice-a-difficult-note-and-retest-the-song) on native audio devices with a singer. Confirm that preview cannot be scored, no capture persists after dismissal and a retest restores the expected song position and timing.

## Repeated difficulties and adaptive exercises

- [x] **Evidence by occurrence.** Look through up to 200 recent saved rows for the recording, matching the song ID, phrase selection, ordered note IDs, practice key, rate, mode and tolerance. Exclude incomplete, other-octave, uncomfortable and known automatic-loop takes. Keep the newest valid final report per comparison group; do not count retests as new assessments.
- [x] **Recurring priority.** Look separately at up to five comparison reports and five ordinary lessons. Require a majority of at least three assessments, including a hit in the last two. Count unclear reports and successful takes in the denominator. A fresh controlled result takes priority; a normal take must agree on occurrence and goal.
- [x] **Retest evidence.** Save the actual exercise kind and baseline session ID with new retests. Use at most five independent, matched pairs per note and goal. Prefer a drill with at least two improvements, a strict majority of its pairs improved, and the most improvements without a tie. Never infer the drill from a later lesson. This is an association, not evidence of causation.
- [ ] **Mac release checks.** Reopen a song, verify the Lesson card before and after a fresh take, try both the suggested drill and the original prompt, and confirm changing the key, speed or a comfort rating refreshes the evidence. Check the saved exercise in Progress.

## Daily practice

- [x] **One phrase per song and setup.** Build Today from up to 200 recent local rows for the recording. Use earlier local calendar days for scheduling and today's matching full performances for progress. Prefer the most overdue review, then an unpracticed reliable phrase. Use the same key, mode, tolerance and note occurrences; exclude loops, comparisons, multi-phrase and octave-matched takes. A complete ordinary song retest is a performance, not a drill repetition.
- [x] **Review spacing and speed.** Start new phrases at 80%. Two comfortable takes at the last speed with ≥85% pitch, ≥80% coverage and at least three voiced frames on every note earn a three-day interval. Two consecutive successful practice days earn seven days. Otherwise review after one day. Suggest one speed higher after success, or one lower for a last take under 65% pitch or 60% coverage. Never change the key automatically.
- [x] **Comfort and feedback.** Preview a reliable phrase note only with confirmed range evidence at the planned rate. Offer a three-repetition drill based on a comfortable, below-goal take, then use the regular song retest. Stop suggesting more takes after two successes, four attempts or reported discomfort. No simulated attempts, timer-based credit or extra progress database.
- [ ] **Mac release checks.** Try Practice → Today in Listen, Match and Sing Along. Verify setup doesn't start capture, a warm-up preview isn't scored, and a late phrase starts at the right note and speed. Pause mid-phrase, resume, rate comfort, run a drill and retest, then reopen the song. Verify local midnight refresh, key changes and the rest message after a negative rating.

## Song mastery

- [x] **Evidence.** Stream the recording's saved SQLite history newest first, keeping up to six summaries per selection. Match the library ID, key, speed, mode, tolerance, ordered phrase IDs and exact note occurrences. Exclude partial selections, marked loops, octave matching, comparisons and mixed speeds. Require a reliable note per phrase and at least three voiced frames per note to pass.
- [x] **Dashboard.** Show recent pitch, timing and coverage independently, and flag a decrease of at least 10 percentage points between consecutive three-take windows. Count a phrase only after three consecutive passes (≥85% pitch, ≥80% timing, ≥85% coverage, no negative comfort rating, at least two positive). Prefer the weakest practiced phrase, then an untried phrase. Offer the oldest mastered phrase for review. A latest uncomfortable take for any matching selection pauses suggestions.
- [x] **Readiness.** For songs with more than two phrases, cover each transition with two consecutive comfortable passes in the same connected two-to-four-phrase selection, separate from the whole song. Require two comfortable full passes to suggest muting the vocal guide. Only two recent comfortable full passes with explicitly recorded guide-off playback demonstrate independence at that setup. Neither an unknown guide setting nor a final mute proves it was off throughout.
- [ ] **Mac release checks.** Run `swift build` and `swift test` in `macos-app`. On a song longer than four phrases, test the timeline, a late pair, and Full song from a late phrase. Verify setup doesn't start capture, the roll follows playback, and a mid-song seek doesn't earn credit. Try pause/resume, turning on the guide briefly, then two entirely muted full runs. Confirm Progress and Mastery survive reopening, a changed rating updates readiness, and switching key/speed shows separate evidence. Check the Today → drill → retest workflow with the selected microphone and headphones.

## Full-song performance

- [x] **Explicit recording.** Only Performance requests PCM storage. Capture one uninterrupted 1× pass in the current key and selected input channel. Trim to the shared playback clock, apply the device delay to both audio and pitch, and score fixed note windows. Keep ordinary practice unrecorded.
- [x] **Local review.** Use one composition for the recorded voice, reference vocal and backing. Save the score separately from the WAV and contour. Compare only like-for-like performances and link flagged notes to the corresponding phrase occurrence. Support confirmed deletion, even when a recording is unavailable for playback.
- [ ] **Mac release checks.** In `macos-app`, run `swift build` and `swift test`. Check denied mic permission, stopping during startup, silence, input/output disconnect and ordinary practice leave no new recording. With headphones, try a known onset near each end with positive and negative device delay. Verify all three switches, pitch overlay, seeking, the final note, hidden cues, an isolated vocal and a transposed take. Reopen after relaunch, compare two takes, try a different guide setting, return to a repeated note's phrase, then delete one take and confirm only its files and score disappear.

## Expression review

- [x] **Local, on demand.** Analyze the selected take's calibrated trace and WAV against the current-key vocal stem. Measure relative levels over matched voiced 50 ms bins (minimum 12), in dB: 90th–10th percentile contrast and median change from the first to final third. Mark local emphasis above twice the median power using a three-bin median. No additional recordings or grade changes.
- [x] **Pitch and phrasing.** Compare early/late pitch centers on continuous holds. Check recovered jumps of at least two semitones against the recorded reference, not a quantized melody. Estimate vibrato after linear detrending: at least three cycles, 4–8.5 Hz, 12–100 cents half-depth and ≤20% period variation. Onset is approximate. Distinguish internal pitch gaps of at least 200 ms from possible rests of at least 400 ms between target notes. These are conservative heuristics, not diagnoses.
- [ ] **Mac checks.** Run `swift build` and `swift test` in `macos-app`, including AVFoundation WAV power checks. Compare a held note and a gradual fade at two microphone gains. Try 44.1/48 kHz stem and mic combinations, a transposed song and a pre-existing take. Switch tabs or close during analysis, open a different take, and verify Hear, track switches and Practice phrase target the right occurrence. Ensure review never starts the microphone or changes a score.

## Technique Studio

- [x] Offer phrase-specific drills from Expression. Prioritize matching drift direction, internal pitch gap, recovered interval error or volume suggestion on the current and previous comparable performance. Don't infer recurrence from a repeated note name. Respect calibrated comfortable pitches and keep both notes of a pair in range.
- [x] Use the exercise player's calibrated timing, two visual beats and fixed windows. Require 60% coverage of each note. Measure the first 160 ms of the second pitch, gaps of 120 ms or more, and held-note pitch movement without bridging dropouts. For swells, compare median tracker-window power in three fixed half-second regions. Missing evidence is not zero. Display optional vibrato separately from pitch accuracy.
- [x] Save three completed repetitions only on request. Compare the same import, phrase, source note occurrences, frequencies, key, drill and tolerance. Keep summary measurements in `technique_sets`, outside the song-score history. No audio or raw traces are saved by these drills.
- [ ] **Mac checks:** Run `swift build` and `swift test` in `macos-app`. Verify the tracker power test and normal Lesson exercises. Try a shifted performance and a repeated interval, then a second comparable take. Check review pauses, the demo stays mic-free, input denial and Stop don't count, and closing during count-in or listening stops input. Try two mic gains and 44.1/48 kHz. Save, reopen, retry, and return to the selected Match phrase. Confirm no new WAV or song score.

## Vocal Coach and long-term progress

- [x] Match daily finishes by import, file hash, ordered note IDs, phrase IDs, mode, speed, key, tolerance and explicit guide setting. Compare the last seven calendar days to the preceding seven, weighting targets equally. Limit records to the most recent 500 sessions and show up to five targets with at least two days of evidence.
- [x] Prioritize the latest single-phrase setup per import in the last 28 days. A repeated exercise must occur on the latest and another of the last three practice days. Count different file hashes, not reimports. Prepare up to three distinct songs. Raise speed only after two consecutive comfortable daily finishes with ≥85% pitch, ≥80% timing and coverage, every note heard and no outstanding note focus. Respect discomfort reports.
- [x] Keep Studio medians separate. Link newly saved sets to the latest comparable performance. On the next matching recording, compare the original target notes (≥60% coverage each in both takes), not the synthetic exercise timeline. Use drift relative to the guide, the first 120 ms of a jump, gaps ≥120 ms across a connected pair, or contrast on shared voiced 50 ms bins. Show no technique change when evidence is missing. Do not infer causality.
- [ ] **Mac checks:** Build and run `swift test` in `macos-app`. From Progress, prepare a shifted phrase and check key, mode, speed, headphone gate and idle microphone. Repeat with a changed key or tolerance. Save a Studio set on the latest full take, record a guide-mismatched take and then a matched one. Check Expression replay, comparison and return to Match. Confirm an older take can't attach a new retest. Reopen Progress, check prior sets and verify no extra song scores or audio.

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
