# PitchLab

> Professional, local-first macOS singing trainer combining the precision of Melodyne, the interactive visualization of FL Studio, and the feedback of Yousician.

---

## Architecture Overview

- **Native macOS Frontend (`macos-app`)**: Swift 6, display-paced SwiftUI Canvas visualizer, `AVAudioEngine` for low-latency audio capture, Apple Accelerate framework (vDSP) for real-time DSP.
- **Local Analysis Backend (`analysis-engine`)**: Python 3.11 virtual environment, vectorized YIN f0 estimation, microtonal note segmentation, song chapter breakdown.
- **No Cloud Dependencies**: 100% offline and private. No user audio is ever transmitted over the network.

---

## Quickstart

Use macOS 14 or newer, Swift 6 and a Python 3.11 virtual environment. For development, create `.venv` in the checkout. For an installed app, create the environment in `~/Library/Application Support/PitchLab/.venv` on the destination Mac. Install NumPy and SoundFile there for isolated vocals, matching PyTorch and TorchAudio builds for mixed songs, and praat-parselmouth for the technique coach. Tests also need pytest. See [local model setup](docs/LOCAL_AI_MODELS.md) for the required offline checkpoints.

Run `bash scripts/build.sh` on the Mac to package the app and its Python scripts. The build does not bundle a machine-specific virtual environment or model weights. Completed imports live under `~/Library/Application Support/PitchLab/Songs` and can be reopened from **Songs** without the source file. Existing temporary imports must be imported again.

**If import cannot find Python:** Open **Settings → Analysis engine → Choose Python environment…** and select your project folder containing `.venv` or the environment directory itself. This selection persists even if you move the app to Applications. The app looks for `python3.11`, `python3` or `python` under the environment's `bin` directory. A virtual environment copied from Windows or with broken symlinks will not work. If you don't have a Mac environment, create a new one from the repository root (with Python 3.11 installed):

```bash
python3.11 -m venv .venv
.venv/bin/python3 -m pip install numpy soundfile pytest praat-parselmouth
```

These packages cover isolated vocal imports and tests. For **mixed songs**, also install compatible `torch` and `torchaudio` builds in the same environment and the [local Demucs checkpoint](docs/LOCAL_AI_MODELS.md). Do not select **Isolated vocal** for a full mix.

**History:** **Continue practicing** opens the last song at its selected phrase. **Songs** remembers a separate position for each import. Completed voiced Match and Sing Along takes, including repeats, are scored and saved automatically in `~/Library/Application Support/PitchLab/practice.sqlite3`. **Progress** shows these scores, not raw microphone audio. Listen mode, silence and pausing alone do not create scores. Use **Evaluate Phrase** to save a partial take while paused.

**Practice:** Settings lets you select an input channel, override the profile's pitch tolerance, or accept matching notes in different octaves. Match and Sing Along mute the guide unless you confirm headphones. Pitch follows the recording; timing is graded before alignment. Phrase length is set at import to the shorter of 12 seconds or 75% of calibrated breath duration.

**Practice workspace:** Open **Mixer** for headphones, vocals, backing, metronome and MIDI export. The right panel button (⌥⌘I) hides or restores Lesson, Today, Mastery and Lyrics. Both panel preferences persist. **Focus** (⇧⌘F) gives the roll the full window, entering macOS full screen if necessary. Exit Focus to restore the panels. Playback, speed, phrase navigation and live mic cues remain available in Focus.

Click or drag the vocal waveform to seek. Vertical lines mark phrase starts and the shaded region is the selected range. Dragging holds playback until release; seeking clears the current take. The waveform reads the current local vocal stem in chunks, including for previously imported songs. A silent or unreadable stem shows only the position and range markers. Comparisons and retests disable waveform seeking.

**A–B practice:** Open **A–B** next to the waveform to zoom (up to 16×), pan, or center on the playhead. When paused, turn on **Draw A–B** and drag in either direction across at least 0.1 seconds. Refine either edge in 50 ms steps. Repeat starts enabled. Choose a slower speed and enable **+5% per repeat** to build to normal speed. With tempo available, **Beats** shows the estimated pulse where there's room, and **4-beat count-in** plays before manual starts, not between repeats. Cancel the count-in with the transport button.

After scoring, pause and choose **Loop weakest** or right-click a note for **Loop this note**. A–B scores use only the selected parts of notes, with no phrase-wide time shift. These drills do not save sessions, change mastery or advance key progression. **Clear A–B** returns to the selected phrase. In a saved Performance, **Compare voices** aligns the guide, current recording and previous comparable recording. Waveforms are independently normalized, not loudness comparisons. Colored strips show signed mean pitch error by note; use the roll to see individual deviations.

**Local imports:** Song imports share a single Python worker. Its loaded Demucs model is reused until the checkpoint changes or the process exits. The worker stops after five idle minutes and restarts on the next import if the selected interpreter changes. Older engines without worker support use the one-shot CLI. Tempo and key analysis run alongside stem and pitch processing. No model is downloaded and no audio leaves the Mac.

The worker remembers up to 16 recent analyses. A repeat import with identical file bytes, extension, separation mode, phrase limit and model version can skip decoding and analysis. It still creates an independent library entry with its own audio files. Missing or modified outputs force a fresh analysis. Restart the worker to force a cold import.

**Performance profiles:** Use the gauge in Practice or open Settings. Maximum (default) uses the display schedule, preloads the current phrase and up to two neighbors on each side, and budgets 128 MiB for decoded previews. Balanced requests 60 updates/s, preloads one neighbor on each side and budgets 96 MiB. Battery Saver requests 30 updates/s, loads previews on demand and budgets 16 MiB. None changes the audio clock, pitch tracker, or scoring. **Practice diagnostics** shows recent UI and pitch timing, queue delays and drops, app resident memory, and preview cache statistics locally. See [performance verification](docs/PRACTICE_PERFORMANCE.md).

**Practice caching:** Slowed or long previews use the streaming player. Waveform paths, stem assets and temporary key renders are reused across song switches. Cached renders have a 512 MiB disk budget; active renders remain available while in use. These caches do not contain microphone takes.

**Live pitch:** Stay quiet during the brief room-noise check (0.4 seconds) before playback. Exercises use their silent count-in. PitchLab waits for several consistent pitch readings above the room level, then draws them at their original times. It doesn't distinguish every instrument from a voice. If a line appears while you're silent, try headphones or mute Instrumental and check the selected microphone channel. Microphone timing correction changes your trace, not the reference notes or audio playback.

The microphone tap hands off samples to an eight-slot queue. At 48 kHz, live pitch uses a 2,048-sample window with a 512-sample step (about 10.7 ms between estimates, not total latency). If processing falls behind, the queue rejects new blocks rather than waiting. Analysis restarts its window after the gap; the separate performance recording path still receives the input. Scoring waits for queued estimates before finalizing a take.

**Reading the piano roll:** The purple line is the reference. Your pitch is green within your tolerance, orange up to twice that tolerance, red beyond it, and teal when there is no target. Colors compare individual measurements at their capture times, not the final aligned score. Curves pass through measured points; silence and large jumps break the line. Use the vertical arrows above the keyboard in Practice to zoom, move the range or **Fit melody**. The scale stays fixed when you sing outside it. Other-octave matching widens the initial view but never moves your measured pitch.

**Measuring smoothness on Mac:** In a Release run, add the launch arguments `-PitchLabFrameStats YES` to print update frequency, 95th percentile and worst update interval every 120 roll updates. No audio or song data is logged. Compare the same song and window size in single-phrase Match, whole-song scrolling, saved review and an exercise. Pause to check updates stop. Test 60 Hz and ProMotion if available, including a 30-minute take. SwiftUI selects the actual cadence; these counters measure UI updates, **not** displayed frames. Check actual frame pacing and hitches with Instruments (Animation Hitches and Time Profiler). Remove the arguments for normal use.

### Practice in a different key

1. Between takes, click the musical note beside the song title. Adjust the key in semitones (−4 to +4). **Preview vocal** auditions the selected phrase without changing the score or playhead. A calibrated Vocal Profile can suggest the smallest shift that fits both ends of the recorded range. If none fits, check the low and high notes yourself.
2. Choose a **Goal** and click **Apply key and goal**. For example, start at −3 and set the goal to the original key. Changing key clears the current take, not saved scores. PitchLab remembers both settings per import and re-renders the audio when reopened. **Reset to original** followed by **Apply** bypasses shifting.
3. In Match or Sing Along, sing every note in three consecutive takes with at least 85% pitch accuracy, 85% coverage and 80% timing. Keep the same selection, mode, speed, key and tolerance, with other-octave matching off. The **Comfortable?** prompt offers a single step toward the goal, staying put, or stepping back if within range. No automatic change. The streak is local to the current practice session. Progress retains each take’s key offset and speed.

Key changes require `praat-parselmouth` in the selected local Python environment. PitchLab changes the pitch of a mono vocal guide while aiming to preserve vowel resonances (formants). It shifts the backing separately, keeping its channel count. The original files and microphone are untouched. Real recordings, especially harmonies or imperfectly separated stems, may sound different. Preview before committing. Rendering a whole song can take time.

### Track the notes you can sing consistently

After a complete **Match** or **Sing Along** take, use **How did it feel?** in the feedback area or **Progress → Practice history**. Rate the whole take **Comfortable** or **Not comfortable**, or leave it unrated. You can change or clear the rating later. It never changes the score. Marking a take in your current key streak **Not comfortable** resets that streak.

Open **Progress → Your practiced notes** at the speed and pitch tolerance you want to review. PitchLab checks up to five recent attempts per note across songs and keys. A repeated note counts once per take. Consistency requires at least three takes and an 80% match rate. The comfortable list also requires two matched takes rated comfortable and no recent negative rating for that note. Unrated takes never imply comfort.

Expand **See note-by-note evidence** to check matches, holds and recurring pitch problems. The key picker can suggest an exercise for a note in the current selection. These are practiced notes, not a test of your vocal limits. The report doesn't change your calibrated range or move the key automatically. [How evidence and trends are calculated](docs/LEARNING_MODE_IMPLEMENTATION_PLAN.md#personalized-range-tracking).

### Compare humming, vowels and words

1. Choose a comfortable key and a short selection in **Match** or **Sing Along**. Set up your backing and guide, turn off Repeat phrase and other-octave matching, then choose **Lesson → Hum, vowels & lyrics → Set up comparison**.
2. Use **Start practice** for each prompt. Hum the melody, sing it on “oo”, then “ah”, then the original words, all at 80% speed. Use **Next** between steps, or **Try again** to replace a step before moving on. The fifth prompt uses the same words at 100%. Stop if uncomfortable.
3. The report compares the same clearly heard notes across all five attempts. It shows a note, pitch percentages, an observation and an exercise. PitchLab doesn't recognize phonemes or diagnose anatomy. **End comparison** restores your earlier speed. Leaving Practice ends the sequence; it doesn't resume after relaunch.
4. Find the completed report on the **Full-speed lyrics** take under **Progress → Practice history**. Retries remain in history, but only the take you advanced from is used. Comparison takes don't earn key steps or count toward your practiced range.

### Practice a difficult note and retest the song

1. Finish a selection in **Match** or **Sing Along**, with Repeat phrase and other-octave matching off. Under **Lesson**, choose **Practice Note … · 3 reps** after a note-specific lesson or a clear final comparison. Stay in the same key and speed. The target must be at least 200 ms long, confidence ≥0.6 and within the tracker’s 65–1050 Hz range. If a take felt uncomfortable, rest and try a more comfortable key instead.
2. **Hear exercise** plays locally generated tones, not a vocal model. **Practice exercise** gives two visual beats, then listens without playing the tones. Follow the bars and the prompt. The app measures pitch and timing, not your choice of vowel or word. **Stop** discards an unfinished repetition. **Retry last** replaces the previous one.
3. Each note needs at least three voiced frames and 60% coverage for the repetition to count. The goal on every note is ≥85% of voiced frames in tune at your selected tolerance and ≥80% coverage. Entrance drills also target ±90 ms. The exercise uses a 120 BPM pattern at 80% (96 BPM), progressing to 90% and 100% for speed exercises. These are coaching goals, not a requirement to keep singing until you pass.
4. After three counted repetitions, choose **Return to song & retest → Retest phrase**. Sing the same selection from the start. Compare the same note occurrence in **Lesson** or **Progress → Practice history**. Low coverage hides the pitch difference. A single change is not proof that the exercise caused it. A comparison retest repeats its full-speed lyrics step; **End comparison** still restores the prior speed.

Drill traces stay in memory. Only the completed song retest saves the before/after note results and repetition summaries. Closing early, canceling the retest or leaving Practice discards pending exercise progress. Drills don't create song takes, range evidence or key streaks.

### Follow a daily plan

1. Open a song and choose **Practice → Today**. Use **Set up single-phrase practice** if prompted. This turns off Repeat and switches Listen to Match without starting the microphone. Sing Along also works. Turn off other-octave matching in Settings.
2. Today chooses a due review or a new phrase in the current key. Warm up at an easy pitch; **Hear** previews a note only if there's enough comfortable singing history. Choose **Sing phrase** to select the suggested phrase and speed and start a take. Allow up to 15 minutes including breaks; this is a guide, not a timer.
3. After each full take, rest and rate how it felt. If a comfortable take fell short, you may get an optional three-repetition drill. Choose **Return to song & retest** after the drill and then **Retest phrase**. The song take counts, not the drill repetitions.
4. Aim for two comfortable takes at the planned speed with at least 85% pitch accuracy, 80% coverage and every note heard. Today stops prompting after two successes or four attempts. If anything feels uncomfortable, stop. A **Not comfortable** rating pauses the plan for that song and key today. You can always leave without rating a take.

Today rebuilds from the recording's latest 200 local history entries, including matching performances outside the tab. It uses earlier calendar days to pick the target and today's results for progress. New phrases start at 80%. Reviews are due after one, three or seven days depending on recent results. The plan can suggest a single speed step up or down but never shifts your key. See the [scheduling rules](docs/LEARNING_MODE_IMPLEMENTATION_PLAN.md#daily-practice).

### Track song mastery

Open **Practice → Mastery** in Match or Sing Along with other-octave matching off. Progress is separate for each song, key, speed, mode and tolerance. The percentage is the share of individual phrases mastered, not a prediction of your full-song score.

1. Select a numbered segment or table row, **Practice weakest phrase**, or review the least recently practiced mastered phrase. This sets up the selection with Repeat off. Press **Play** when ready. Use **How did it feel?** after singing or rate the saved take in Progress.
2. Aim for at least 85% pitch, 80% timing and 85% coverage with every note heard. The last two passes in a row earn **Consistent**. Three in a row, at least two rated comfortable, earn **Mastered**. A check mark means that metric met its goal three times. A down arrow means the last three takes averaged at least 10 percentage points below the preceding three.
3. Connect adjacent phrases, then choose **Full song** to sing from the first phrase to the end of the last. Each transition and full run needs two consecutive comfortable passes. Group scores never substitute for individual phrase scores. With only one or two phrases, there is no separate transition step.
4. **Set up full song without guide** mutes the guide by turning off headphone permission. Keep vocals off for two successful comfortable full runs. A guide used even briefly counts as guided. Older takes without guide information cannot earn guide-off credit. The app tracks the playback setting, not whether a backing stem contains residual vocals.

Stop if uncomfortable. Missing reliable targets prevent a full readiness assessment. See [mastery rules and Mac checks](docs/LEARNING_MODE_IMPLEMENTATION_PLAN.md#song-mastery).

### Record and review a full performance

Open **Practice → Performance…** between takes. Ordinary practice saves scores, not microphone audio. **Record full song** explicitly records one uninterrupted take at 100% speed in the current key. Use headphones; the guide vocal is off by default. You can hide the pitch roll independently. An isolated vocal has no backing, so turning off the guide means singing unaccompanied. **Stop and discard** cancels without saving.

Completed takes with clear pitch on a target note save a mono WAV and pitch trace under `~/Library/Application Support/PitchLab/Recordings/`, with the score in `practice.sqlite3`. The capture buffer is limited to 96 MiB (about 17 minutes at 48 kHz). The score uses exact pitches at your selected tolerance and calibrated microphone timing, without shifting the performance to improve the score. Performance is separate from Match and Sing Along mastery.

In **Review**, toggle your voice, reference and backing separately. Seek on the roll, jump just before a flagged note, or choose **Practice phrase** to return to Match without starting the microphone. Phrase comparisons use average in-tune coverage (pitch accuracy × coverage per note). The previous comparable take must use the same import, targets, key, tolerance and guide setting. Switch back to the recorded key to replay a shifted take. **All takes → Delete…** removes that take's audio, trace and score permanently.

### Listen for expression

Choose **Practice → Performance… → Review → Expression** for a saved take. **Hear** starts just before the selected moment using your current track switches. Toggle **My voice** and **Reference vocal** to listen to each in turn. **Practice phrase** returns to Match. These observations don't affect your score or mastery.

- **Dynamics:** Compare the change in volume from the first to last part of each phrase, the contrast between quieter and louder passages, and the timing of strong accents. These are relative dB measurements, not absolute loudness. Keep mic distance steady; automatic gain, backing bleed and vocal separation can affect them.
- **Pitch and vibrato:** Look for a change in pitch center over a hold relative to the singer, or a jump that initially went too far or fell short before settling. On clear repeating oscillations, compare rate, depth, approximate onset and variation in cycle length. Straight tone is a valid choice.
- **Phrasing:** Listen back to gaps in detected pitch. Consonants or tracking dropouts can cause them too. Suggested breathing opportunities are rests in the melody, not an assessment of breath support.

PitchLab uses the saved recording and current-key vocal stem locally, without starting the microphone. Short or unclear passages may not have enough evidence for all measurements.

### Technique Studio

In a saved performance's **Review → Expression**, choose **Technique Studio…** next to a phrase. This pauses review playback. The studio uses that phrase's pitches in the recorded key, filtered to your calibrated comfort range when available. If you haven't calibrated, choose only pitches that feel easy. Stop if uncomfortable.

- **Steady vowel:** Hold one note for three seconds. Compare the early and late pitch centers. Natural vibrato is optional; its rate and depth only appear when clear.
- **Build and fade:** Keep the pitch steady while getting a little louder, then softer. Compare the two signed dB changes. Keep the microphone still; automatic gain can distort this comparison.
- **Interval landing:** For jumps of at least two semitones, check how far above (+) or below (−) the second pitch you started.
- **Connected notes:** Link adjacent pitches on one vowel. Gaps in detected pitch can also be tracking dropouts.

**Hear demo** plays synthesized tones without using the microphone. **Practice · Mic on** starts a two-beat visual count-in, then listens without accompaniment. The pitch roll shows your trace and **Level** shows voiced volume relative to the loudest window so far. Rest between repetitions; **Retry last** replaces the last result.

Compare your first and third repetitions. **Save set** stores measurements only in local SQLite, separate from song scores and recordings. The next matching drill shows the last repetition of the previous saved set. **Practice phrase** returns to Match without starting the microphone. To compare actual performances, record another full take with the same settings. Studio does not record audio or give mastery credit.

### Vocal Coach and song retests

Open **Progress → Vocal Coach** for a rolling comparison of the last seven local calendar days (including today) with the seven before them. Pitch, timing and voiced coverage use the last eligible take per day and give each matching target equal weight. The coach checks up to 500 saved takes. It excludes loops, guided comparisons, incomplete takes, octave matching, mixed speeds and missing settings. Personal bests are within this history window; consistency is the spread of the last two to five daily finishes on the same target.

**Your practice plan** prioritizes exercises that recur on different days and across different songs. **Prepare** opens the saved phrase in Lesson at the suggested speed without starting playback or the mic. Check the key, tolerance and headphone settings. Speed increases require two comfortable days at goal. A discomfort report today pauses recommendations. Rest whenever you need to.

For an **after-practice comparison**, open the latest matching full performance, choose **Expression → Technique Studio**, and save a complete set. Record another full performance using the same import, key, guide and pitch tolerance. Open **Expression** on the new take. You'll see the practiced notes' in-tune coverage alongside drift, entry error, connected-note gaps or phrase volume contrast when measurable. Gains and losses show what changed, not what caused it. A Match phrase alone is not a full performance retest.

The Studio section in Progress compares three-repetition medians from the latest matching sets within 200 saved sets. New sets store target information and, when eligible, the source performance ID with the measurements. Older sets remain readable in Studio but can't be linked retrospectively. No new audio is saved by the coach.

### Recurring difficulties in Lesson

PitchLab checks the latest 200 saved records for this recording. It compares the same note occurrence, selection, key, speed, mode and tolerance. Ordinary takes and completed guided comparisons have separate histories. A difficulty must occur in a majority of the last three to five comparable assessments, including at least one of the latest two. Retests don't count as new assessments, and repeating the final comparison step doesn't create another group.

Choose **Sing phrase** for a fresh take. If the same note and goal still need work, Lesson can offer a different drill alongside **Use last lesson**. It looks at up to five matched retests: improving means at least 10 percentage points more in tune, 15 points more coverage for a hold, or 50 ms less entry error for timing. To change the suggestion based on retests, a drill needs at least two improvements, a majority of its retests improved, and more improvements than any other qualifying drill. Marking a take uncomfortable removes it from consideration.

**Mac verification:** From `macos-app`, run `swift build` and `swift test`. Try a shifted song and a late phrase with a repeated pitch. Verify selected output, microphone channel and delay, listen-only preview, silent practice, cancellation during count-in and capture, missed notes, retry, and same-phrase restart. Check that the review survives a relaunch and that comparison and key progress remain separate.

**Live feedback:** In Match, a reading inside your tolerance shows **In tune** immediately. **Sing higher** or **Sing lower** requires a consistent direction for 100 ms, so brief vibrato doesn't keep flipping the instruction. The pitch trace and scoring use the measured pitches, not the stabilized cue. Sing Along does not show directional hints.

**Microphone timing:** Start at 0 ms. If the trace consistently lags the sound, open **Settings → Microphone timing** and increase **Device delay** in 5 ms steps. Decrease it if the trace is early. Use a known timing reference, not one late entrance or your best score. This is manual compensation (−300 to +300 ms), not automatic latency measurement. The value is saved for the microphone and playback device pair. Start a fresh take to compare. **Reset to 0 ms** clears the correction for that pair.

The correction shifts the captured trace, guidance and scoring together, without moving playback or changing past scores. A positive correction leaves the mic open for the delay plus 100 ms at the end of the phrase so delayed samples can arrive before scoring or repeating.

**Updated song analysis:** New imports check for octave errors caused by a strong second harmonic. Sustained vibrato can appear as one note while the pitch curve still shows the singer's movement. Gaps longer than half a second start a new phrase. If a passage exceeds the practice limit, PitchLab favors shorter pauses and balanced phrase lengths over cutting at the last possible note.

Opening a saved song uses its original analysis and phrase numbers. To apply the new analysis to an older song, import the source again. This creates a separate **Songs** entry with its own practice position. Previous scores are not recalculated, and phrase numbers may differ between imports.

### Learn a song one phrase at a time

1. **Listen** to a single phrase. Follow the highlighted note and hum the melody before adding words. Use the arrows beside the phrase picker to step through the song.
2. **Match** at 80% speed. “Sing higher” means your voice is below the recorded pitch; “Sing lower” means it is above. The cents value is the size of the difference. These cues compare the current moment; the final score can account for a consistent early or late start.
3. **Repeat phrase** keeps the last result visible during the next pass. Pause and click a numbered note to hear the original vocal with a short lead-in, even if the guide is muted. This does not record or change your score. Seeking starts a fresh take; pausing and resuming preserves it.
4. **Sing Along** without live corrections. Try the lyrics at normal speed, then combine two or four phrases. For vocal-only imports there is no backing track; use headphones and enable Vocals if you want to hear the guide.

**Reading scores:** Pitch is the percentage of heard frames in tune. Coverage measures how much of each note was heard. Overall gives 70% weight to in-tune coverage per note, 15% to timing and 15% to coverage. Singing only one of four notes perfectly can give 100% pitch but just 25% overall. Previously saved scores are not recalculated.

**Practice → Lesson:** Open **Pitch & timing** for the entire selection. Each row gives the detected note center (Hz), original song start/end, gap, entry from the selection start and hold length. At 80%, a one-second hold lasts 1.25 seconds; pitch stays the same. Use the curve and vocal preview for slides and vibrato. These are estimates from a performance, not sheet music or syllable boundaries.

**Last take:** After Match or Sing Along, the lesson gives one priority, exercise and retry goal. Expand the skill in **Progress** to revisit it. The timing cue compares the first assigned voiced sample to the reference start before phrase alignment, in song time. It only singles out the first note or an entry after a gap of at least 200 ms. Microphone delay, missed tracking and consonants can affect this measurement. Try a hum, vowel and word separately; these comparisons do not diagnose register, mouth opening or vowel placement. The optional local AI lesson is about the recording only.

**Song difficulty** estimates melodic demands at original speed, not personal suitability or scoring tolerance. At least four notes with confidence ≥0.6 are required. Each factor earns 0, 1 or 2 points: span (12/19 semitones), largest jump (5/10 semitones), fastest four-note run (3/5 notes per second) and longest hold (3/6 seconds). Jumps and runs reset after gaps over 0.5 seconds. Totals of 0–1, 2–4 and 5–8 mean Beginner, Intermediate and Advanced. These thresholds are practice heuristics, not validated grades.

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
python scripts/generate_fixtures.py
python analysis-engine/cli.py --audio shared/fixtures/stepped_melody_c_major.wav --outdir /tmp/pitchlab_test_out --mode isolated_vocal
```

### 3. Verify on macOS

From the repository root, run `bash scripts/test.sh`, then `bash scripts/build.sh`. Open `dist/PitchLab.app` and check the paths that require macOS audio hardware:

1. Import `shared/fixtures/stepped_melody_c_major.wav` with **Isolated vocal** selected. Quit, reopen the app, and play the saved entry from **Songs**.
2. With the local Demucs checkpoint installed, import a mixed song twice within five minutes. Compare cold/warm import times and check Activity Monitor for one reused worker that exits after five idle minutes. In **Listen → Mixer**, switch between vocals only, backing only, and both tracks. Both switches on should play the original mix without doubling the volume or restarting the phrase.
   - At minimum window size and in Focus, drag across phrase boundaries while paused and playing. Verify the highlighted range, audio and roll agree on release, including after a key change. Toggle the inspector and confirm exiting Focus restores panel choices and the previous window mode.
   - Compare two **different** mixed songs for model reuse; repeat an identical import separately for analysis reuse. Check that each library entry plays independently. Switch songs and keys, audition adjacent notes rapidly at 1× and a slower speed, and switch output devices. Check for stale previews and confirm the practice playhead never moves during an audition.
3. In **Match**, check that the guide stays muted until headphones are confirmed. Select the microphone channel in Settings and sing a phrase to check live pitch and scoring.
   - With Instruments, check that YIN runs on `PitchLab.livePitch`, not the microphone tap. Test 44.1 and 48 kHz devices while importing another song. Measure microphone-to-display delay with a known tone; check repeat boundaries, final notes, rapid stop/restart, exercise completion and recorded WAV alignment with zero and positive timing correction.
4. On a multi-phrase song, jump between phrases 1, 2 and a later phrase during playback. Check the first note and subsequent changes against the playhead at 100% and 65%, including a backward jump and repeat. Check that the next phrase doesn't leak past the end. Sing two repeats, then quit and relaunch. Verify that **Progress** lists both takes once, and **Continue practicing** restores the last selected phrase.
5. In **Match**, use headphones and stay quiet through the noise check and a whole pass. Verify no trace or saved score. Repeat with the backing muted. Then sing quietly, jump an octave and stop. Check the scale stays fixed, the line breaks at the jump, the live dot and guidance disappear on silence, and the first sung note hasn't shifted later. Zoom, resize, change key, and select another phrase; check the keyboard, targets and playhead still align.
6. Pause a repeat and click two different note results in quick succession. Check the second preview replaces the first, the playhead stays put and the preview stops before resuming microphone capture. Verify **Try again** starts at the selected phrase, not the preview position.
7. Compare a saved song with a fresh import of the same recording. Check low and high voices, a real octave leap, sustained vibrato and closely spaced notes. Listen across phrase boundaries to check the cuts against audible pauses. In **Match**, disable octave matching and compare the live pitch with the guide using headphones.
8. Verify a correction survives relaunch, changes with the selected device pair and resets independently. Test a known input at normal and 80% speed: +100 ms should shift the trace earlier by 100 and 80 ms of song time respectively. Check the last note on repeat. Seek or pause just after the audio ends and verify no old completion restarts playback or saves an extra take.
9. In Lesson, select two or four phrases and compare note numbers, gaps and previews against the piano roll at 100% and 80%. Check that the song difficulty stays fixed. Sing one late entrance and one flat note on separate takes; confirm the exercises differ. Reopen Progress after relaunch and verify the lessons and older scores are readable without Ollama.
10. With other-octave matching off, sing a fresh target accurately in three complete takes. Rate two comfortable and verify the note appears in Progress. Mark the third not comfortable: the note should leave the comfortable list without changing the score. Relaunch, clear the rating and check the list again. Verify that starting midway, evaluating early, or changing speed during a take doesn't add range evidence. Repeat a short hold twice; check the exercise in Progress and the key picker for that selection.

---

### Optional real-vocal comparison test (macOS)

Supply five locally owned, independently pitch-checked mono 48 kHz WAVs in `macos-app/.build/comparison-fixtures/` (ignored by Git; keep originals elsewhere). Trim to the voiced interval. Record `1.wav` through `3.wav` as a steady hum, “oo” and “ah” at A3 (220 Hz), each 1.25 s. For `4.wav` and `5.wav`, deliberately sing a word such as “me” a semitone lower (G♯3, about 207.65 Hz) for 1.25 s and 1.00 s respectively. Use only comfortable pitches. From `macos-app`, run `swift test --filter RecordedComparisonTests`. The test skips when the folder is absent, fails on incomplete fixtures and expects a pitch difference at the words step. It checks tracking and comparison, not the physical cause of a pitch change.

## Documentation

- [Persistent Agent Guidelines](AGENTS.md)
- [PRD](docs/PRD.md)
- [Technology Evaluation](docs/TECHNOLOGY_EVALUATION.md)
- [System Architecture](docs/ARCHITECTURE.md)
- [Test Report & Benchmarks](docs/TEST_REPORT.md)
