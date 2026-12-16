# Local AI audio models

PitchLab keeps audio inference on this Mac. The app does not upload a song to run either model.

## Hybrid Demucs

- Model: `torchaudio.pipelines.HDEMUCS_HIGH_MUSDB_PLUS` (four sources: vocals, drums, bass, and other).
- Use: vocal and accompaniment separation before pitch analysis.
- Storage: `~/Library/Application Support/PitchLab/Models/torch/hub/torchaudio/models/hdemucs_high_trained.pt`.
- Install the official TorchAudio checkpoint at that path before importing a mixed song. Imports never download weights. If the source is already vocal-only, choose **Isolated vocal** in the import dialog to skip Demucs. Audio is processed in overlapping chunks on Apple MPS when available, or CPU otherwise.
- The app uses the separated vocal stem for analysis and Match playback. `center_cancel` remains an explicit diagnostic option, not the normal app path.

## Whisper large-v3

- Model: local multilingual OpenAI Whisper `large-v3` checkpoint.
- Use: offline lyrics recognition and word alignment when a lyric source has no timestamps or no lyrics are found.
- Storage: place the checkpoint at `~/.cache/whisper/large-v3.pt` before transcription. Missing weights are reported without attempting to download them.
- Recognition runs on Apple MPS when available. Whisper's alignment matrix is transferred to CPU as float32 because its built-in float64 DTW operation is unsupported on MPS.
- The app groups word timestamps into short LRC lines. Transcription can mishear sung words; the resulting timed text remains editable in Words & Notes.

Install the Python dependency into the project's environment with:

```sh
.venv/bin/pip install -r analysis-engine/requirements-local-ai.txt
```

The original mix, separated stems, and transcribed text remain on disk locally. The lyrics panel accepts local LRC or text files, manual editing, and offline transcription. It does not send titles or artists to lyrics search services.
