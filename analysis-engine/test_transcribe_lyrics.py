import tempfile
from pathlib import Path

import numpy as np
import soundfile as sf
from transcribe_lyrics import _align_supplied_lyrics, _leading_vocal_onset, _timed_lines


def test_segment_timestamps_become_lrc_lines():
    lines = _timed_lines([
        {"text": " We meet everyday,", "start": 0.25, "end": 1.1},
        {"text": " we face to face,", "start": 2.0, "end": 2.4},
    ])
    assert lines == ["[00:00.25] We meet everyday,", "[00:02.00] we face to face,"]


def test_long_repeated_translation_hallucination_is_collapsed():
    repeated = "My world, " * 12
    assert _timed_lines([{"text": repeated, "start": 20.0, "end": 32.0}]) == ["[00:20.00] My world,"]
    assert _timed_lines([{"text": repeated + "my", "start": 20.0, "end": 32.0}]) == ["[00:20.00] My world,"]


def test_supplied_lyrics_keep_their_words_and_receive_monotonic_whisper_times():
    lines = _align_supplied_lyrics(
        "Jaane jaana\nSaanu ki hoya\nTeri yaadein",
        [
            {"text": "first phrase words", "start": 1.0, "end": 3.0},
            {"text": "second phrase words", "start": 5.0, "end": 7.0},
            {"text": "third phrase", "start": 9.0, "end": 11.0},
        ],
        12.0,
    )
    assert [line.rsplit("] ", 1)[1] for line in lines] == ["Jaane jaana", "Saanu ki hoya", "Teri yaadein"]
    assert lines[0].startswith("[00:01.")
    assert lines == sorted(lines, key=lambda line: line[:10])


def test_leading_vocal_onset_ignores_leading_silence():
    sample_rate = 16000
    time = np.arange(sample_rate * 2) / sample_rate
    audio = np.where(time >= 0.7, 0.2 * np.sin(2 * np.pi * 220 * time), 0).astype(np.float32)
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "leading-silence.wav"
        sf.write(path, audio, sample_rate)
        onset = _leading_vocal_onset(str(path))
    assert 0.68 <= onset <= 0.72


if __name__ == "__main__":
    test_segment_timestamps_become_lrc_lines()
    test_long_repeated_translation_hallucination_is_collapsed()
    test_supplied_lyrics_keep_their_words_and_receive_monotonic_whisper_times()
    test_leading_vocal_onset_ignores_leading_silence()
    print("Local lyric timestamp formatting test passed!")
