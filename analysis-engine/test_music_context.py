import os
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

from pitch_analysis.music_context import estimate_music_context, estimate_beat_offset, _downsample, _tempo


def test_bounded_tempo_matches_full_correlation_without_changing_onsets():
    flux = np.random.default_rng(27).uniform(0, 0.1, 1200)
    flux[4::23] += 1
    centered = flux - flux.mean()
    full = np.correlate(centered, centered, mode='full')[len(flux)-1:]
    lag = 15 + np.argmax(full[15:51])
    original = flux.copy()
    assert _tempo(flux, 0.02) == round(3000 / lag, 1)
    np.testing.assert_array_equal(flux, original)


def test_decimation_rejects_aliases_without_moving_the_signal():
    sr = 44100
    t = np.arange(sr) / sr
    voice = np.sin(2 * np.pi * 440 * t)
    signal, rate = _downsample(voice + np.sin(2 * np.pi * 10000 * t), sr)
    assert rate == 11025
    assert np.max(np.abs(signal[20:-20] - voice[::4][20:-20])) < 0.005


def test_jahaan_acoustic_context_when_download_is_available():
    audio_path = Path(os.environ.get("PITCHLAB_TEST_AUDIO", "~/Downloads/Jahaan (Acoustic).flac")).expanduser()
    if not audio_path.is_file():
        pytest.skip("Set PITCHLAB_TEST_AUDIO or put Jahaan (Acoustic).flac in Downloads for the song integration check")
    audio, sample_rate = sf.read(audio_path)
    if audio.ndim > 1:
        audio = np.mean(audio, axis=1)
    context = estimate_music_context(audio, sample_rate)
    assert context["estimated_key"] == "E major"
    assert any(69 <= context[name] <= 85 for name in ("estimated_bpm", "alternate_bpm"))


def test_music_context_returns_known_key_and_tempo_for_tone_clicks():
    sr = 11025
    duration = 16
    time = np.arange(sr * duration) / sr
    signal = sum(0.25 * np.sin(2 * np.pi * hz * time) for hz in (261.63, 329.63, 392.0))
    for beat in np.arange(0.1, duration, 60 / 120):
        start = int(beat * sr)
        signal[start:min(start + 220, len(signal))] += np.linspace(0.7, 0, min(220, len(signal) - start))
    context = estimate_music_context(signal.astype(np.float32), sr)
    assert context["estimated_key"] in {"C major", "A minor"}
    assert any(110 <= context[name] <= 130 for name in ("estimated_bpm", "alternate_bpm"))
    phase = context["beat_offset_seconds"]
    assert min(abs(phase - 0.1), abs(phase - 0.6)) < 0.03
    assert abs(estimate_beat_offset(signal.astype(np.float32), sr, 120) - 0.1) < 0.03
