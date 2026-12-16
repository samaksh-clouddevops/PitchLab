import json
from pathlib import Path
import subprocess
import sys

import numpy as np
import parselmouth as pm
from parselmouth.praat import call
import pytest
import soundfile as sf

from practice_key import render, shift_voice


SR = 24000


def vowel(f0, resonances):
    # Periodic impulse train through three damped resonators of known frequency.
    harmonics = np.arange(f0, SR // 2, f0)
    z = np.exp(-2j * np.pi * harmonics / SR)
    spectrum = np.zeros(SR // 2 + 1, dtype=complex)
    spectrum[harmonics] = 1
    for freq, bandwidth in zip(resonances, [80, 110, 150]):
        pole = np.exp(np.pi * (-bandwidth + 2j * freq) / SR)
        spectrum[harmonics] /= (1 - pole * z) * (1 - pole.conjugate() * z)
    audio = np.fft.irfft(spectrum)
    return audio / np.max(np.abs(audio)) * 0.5


def formants(samples):
    # Match the three resonators in the fixture, avoiding a spurious fourth pole.
    track = pm.Sound(samples, SR).to_formant_burg(max_number_of_formants=3, maximum_formant=3500)
    return np.array([call(track, "Get mean", i, 0.2, 0.8, "Hertz") for i in (1, 2, 3)])


@pytest.mark.parametrize("steps", [-4, -3, -2, -1, 1, 2, 3, 4])
@pytest.mark.parametrize("f0,resonances", [(120, (600, 1200, 2500)), (180, (720, 1800, 2880))])
def test_vocal_pitch_and_formants(steps, f0, resonances):
    x = vowel(f0, resonances)
    ratio = 2 ** (steps / 12)
    y = shift_voice(x, SR, ratio)
    assert len(y) == len(x)
    measured = pm.Sound(y, SR).to_pitch(pitch_floor=60, pitch_ceiling=900).selected_array["frequency"]
    assert abs(1200 * np.log2(np.median(measured) / (f0 * ratio))) < 5
    before, after = formants(x), formants(y)
    drift = np.abs(after / before - 1)
    np.testing.assert_allclose(before, resonances, rtol=0.06)
    assert np.all(drift < 0.05), (steps, before, after, drift)


@pytest.mark.parametrize("steps", [-4, -3, -2, -1, 1, 2, 3, 4])
def test_stereo_timing_preview_and_bypass(tmp_path, steps):
    vocal, music = tmp_path / "original.wav", tmp_path / "music.wav"
    samples = np.pad(vowel(120, (600, 1200, 2500)), (SR // 4, 1537))
    sf.write(vocal, samples, SR)
    t = np.arange(SR) / SR
    tones = np.sin(2 * np.pi * t[:, None] * [330, 550]) * 0.25
    sf.write(music, np.pad(tones, ((SR // 4, 1537), (0, 0))), SR)
    original = [p.read_bytes() for p in (vocal, music)]
    folder = tmp_path / "new"
    assert render(vocal, music, folder, 0) == (vocal, music)
    assert not folder.exists()
    voice, backing = render(vocal, music, folder, steps)
    assert sf.info(voice).frames == sf.info(backing).frames == len(samples)
    data, rate = sf.read(backing)
    assert rate == SR and data.shape == (len(samples), 2)
    for channel, hz in zip(data.T, (330, 550)):
        peak = np.argmax(np.abs(np.fft.rfft(channel[SR // 2:SR], n=SR * 4))) / 4
        assert abs(peak - hz * 2 ** (steps / 12)) < 1
    for signal in (sf.read(voice)[0], data[:, 0]):
        assert abs(np.argmax(np.abs(signal) > 0.08) / SR - 0.25) < 0.04
    preview, _ = render(vocal, None, tmp_path / "preview", steps, (0.5, 1))
    assert sf.info(preview).frames == SR // 2
    assert [p.read_bytes() for p in (vocal, music)] == original


def test_no_unshifted_fallback_or_overwrites(tmp_path):
    vocal = tmp_path / "silence.wav"
    sf.write(vocal, np.zeros(SR), SR)
    with pytest.raises(ValueError, match="voiced pitch"):
        render(vocal, None, tmp_path / "out", 2)
    with pytest.raises(FileExistsError):
        render(vocal, None, tmp_path, 1)
    with pytest.raises(ValueError, match="four semitones"):
        render(vocal, None, tmp_path / "outside", 5)


@pytest.mark.parametrize("sample_rate,steps", [(44100, -3), (48000, 2)])
def test_worker_isolated_stereo_vocal(tmp_path, sample_rate, steps):
    # Same arguments and filenames as PracticeKeyRender, with no backing requested.
    path, out = tmp_path / "stereo voice.wav", tmp_path / "new key"
    t = np.arange(sample_rate + 321) / sample_rate
    x = 0.4 * np.sin(2 * np.pi * 220 * t)
    sf.write(path, np.column_stack((x, x * 0.5)), sample_rate, subtype="FLOAT")
    process = subprocess.run([sys.executable, str(Path(__file__).with_name("practice_key.py")),
                              "--vocal", str(path), "--folder", str(out), "--steps", str(steps)],
                             capture_output=True, text=True, check=True, timeout=30)
    assert json.loads(process.stdout) == {"status": "success"}
    y, rate = sf.read(out / "voice.wav")
    assert rate == sample_rate and y.shape == x.shape
    assert not (out / "backing.wav").exists()
    measured = pm.Sound(y, rate).to_pitch().selected_array["frequency"]
    assert abs(1200 * np.log2(np.median(measured) / 220) - 100 * steps) < 5