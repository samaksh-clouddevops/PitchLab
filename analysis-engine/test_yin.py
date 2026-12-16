import time
import numpy as np
import pytest
import soundfile as sf
from pitch_analysis.yin import fast_yin, hz_to_midi, cents_deviation

def test_fast_yin():
    audio, sr = sf.read("shared/fixtures/sine_a4_440.wav")
    t0 = time.time()
    times, f0, conf = fast_yin(audio, sr)
    assert times[0] == pytest.approx(2048 / (2 * sr))
    dt = time.time() - t0
    
    voiced = f0[f0 > 0]
    med = np.median(voiced) if len(voiced) > 0 else 0
    err = cents_deviation(med, 440.0)
    assert len(voiced) > 0.99 * len(f0)
    assert abs(err) < 1
    print(f"Custom Vectorized YIN on A4: time={dt*1000:.1f}ms, f0={med:.2f}Hz, error={err:.2f} cents, confidence={np.mean(conf[f0 > 0]):.2f}")

    # Test stepped melody
    audio_mel, sr_mel = sf.read("shared/fixtures/stepped_melody_c_major.wav")
    times_m, f0_m, conf_m = fast_yin(audio_mel, sr_mel)
    voiced_m = f0_m[f0_m > 0]
    print(f"Melody frames detected: {len(voiced_m)} / {len(f0_m)}")

@pytest.mark.parametrize("sr", [44100, 48000])
@pytest.mark.parametrize("hz", [82.41, 196.0, 392.0])
def test_weak_fundamental_and_real_octave_change(sr, hz):
    phase = 2 * np.pi * hz * np.arange(sr // 2) / sr
    # The lower note has a strong second harmonic. Then the singer actually jumps up.
    lower = 0.09 * np.sin(phase) + 0.5 * np.sin(2 * phase) + 0.05 * np.sin(3 * phase)
    upper = 0.5 * np.sin(2 * phase) + 0.15 * np.sin(4 * phase)
    audio = np.concatenate((lower, upper))
    audio += np.random.default_rng(73).normal(0, 0.003, len(audio))
    times, f0, confidence = fast_yin(audio, sr, hop_length=round(sr * 0.01))
    for mask, expected in [(times < 0.46, hz), (times > 0.54, 2 * hz)]:
        assert np.all(confidence[mask] >= 0.9)
        error = np.abs(1200 * np.log2(f0[mask] / expected))
        assert np.percentile(error, 95) < 3


@pytest.mark.parametrize("hz", [65.5, 82.41, 110.0, 196.0, 440.0])
@pytest.mark.parametrize("sr", [44100, 48000])
def test_low_and_high_harmonic_tones(sr, hz):
    angle = 2 * np.pi * hz * np.arange(sr // 3) / sr
    audio = (0.35 * np.sin(angle) + 0.4 * np.sin(2 * angle)).astype(np.float32)
    _, f0, confidence = fast_yin(audio, sr)
    assert np.all(f0 > 0)
    assert np.max(np.abs(1200 * np.log2(f0 / hz))) < 1
    assert np.min(confidence) > 0.98


@pytest.mark.parametrize("sr", [16000, 44100, 48000, 96000])
def test_batched_frames_match_individual_windows(sr):
    n, hop = max(2048, round(sr * 0.04)), sr // 100
    t = np.arange(n + 38 * hop) / sr
    phase = 2 * np.pi * (130 * t + 50 * t**2)
    audio = 0.09 * np.sin(phase) + 0.5 * np.sin(2 * phase)
    audio[:n + 3 * hop] = 0
    audio[27 * hop:] = np.random.default_rng(12).normal(0, 0.1, len(audio) - 27 * hop)
    times, pitches, confidence = fast_yin(audio, sr, n, hop)
    np.testing.assert_allclose(times, (np.arange(39) * hop + n / 2) / sr)
    assert not pitches[:4].any() and not pitches[-5:].any()
    assert np.all(pitches[10:22] > 0)
    for i in range(len(times)):
        _, hz, score = fast_yin(audio[i * hop:i * hop + n], sr, n, hop)
        assert (pitches[i], confidence[i]) == (hz[0], score[0])


if __name__ == "__main__":
    import numpy as np
    test_fast_yin()
