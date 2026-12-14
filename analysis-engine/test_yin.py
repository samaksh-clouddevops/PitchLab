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
    print(f"Custom Vectorized YIN on A4: time={dt*1000:.1f}ms, f0={med:.2f}Hz, error={err:.2f} cents, confidence={np.mean(conf[f0 > 0]):.2f}")

    # Test stepped melody
    audio_mel, sr_mel = sf.read("shared/fixtures/stepped_melody_c_major.wav")
    times_m, f0_m, conf_m = fast_yin(audio_mel, sr_mel)
    voiced_m = f0_m[f0_m > 0]
    print(f"Melody frames detected: {len(voiced_m)} / {len(f0_m)}")

if __name__ == "__main__":
    import numpy as np
    test_fast_yin()
