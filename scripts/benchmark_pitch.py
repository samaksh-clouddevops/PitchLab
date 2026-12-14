import time
import numpy as np
import librosa
import soundfile as sf

def test_pitch_algorithms():
    audio, sr = sf.read("shared/fixtures/sine_a4_440.wav")
    
    # 1. librosa.pyin
    t0 = time.time()
    f0_pyin, voiced_flag, voiced_probs = librosa.pyin(
        audio,
        fmin=librosa.note_to_hz('C2'),
        fmax=librosa.note_to_hz('C7'),
        sr=sr,
        frame_length=2048,
        hop_length=512
    )
    t_pyin = time.time() - t0
    valid_f0 = f0_pyin[~np.isnan(f0_pyin)]
    median_f0 = np.median(valid_f0) if len(valid_f0) > 0 else 0
    cents_err = 1200 * np.log2(median_f0 / 440.0) if median_f0 > 0 else 999
    
    print(f"pYIN: time={t_pyin*1000:.1f}ms, detected median={median_f0:.2f}Hz, error={cents_err:.2f} cents")

    # 2. Yin (fast)
    t0 = time.time()
    f0_yin = librosa.yin(
        audio,
        fmin=librosa.note_to_hz('C2'),
        fmax=librosa.note_to_hz('C7'),
        sr=sr,
        frame_length=2048,
        hop_length=512
    )
    t_yin = time.time() - t0
    valid_yin = f0_yin[~np.isnan(f0_yin)]
    median_yin = np.median(valid_yin) if len(valid_yin) > 0 else 0
    cents_err_yin = 1200 * np.log2(median_yin / 440.0) if median_yin > 0 else 999
    print(f"YIN: time={t_yin*1000:.1f}ms, detected median={median_yin:.2f}Hz, error={cents_err_yin:.2f} cents")

    # 3. Harmonic vocal test
    audio_harm, _ = sf.read("shared/fixtures/vocal_c4_261.wav")
    f0_harm = librosa.yin(
        audio_harm,
        fmin=librosa.note_to_hz('C2'),
        fmax=librosa.note_to_hz('C7'),
        sr=sr,
        frame_length=2048,
        hop_length=512
    )
    valid_harm = f0_harm[~np.isnan(f0_harm)]
    med_harm = np.median(valid_harm) if len(valid_harm) > 0 else 0
    cents_harm = 1200 * np.log2(med_harm / 261.63) if med_harm > 0 else 999
    print(f"YIN on Harmonic C4: detected median={med_harm:.2f}Hz (expected 261.63Hz), error={cents_harm:.2f} cents")

if __name__ == "__main__":
    test_pitch_algorithms()
