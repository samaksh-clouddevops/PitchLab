from typing import Dict, Any, Optional
import numpy as np
import parselmouth
from parselmouth.praat import call

def extract_vocal_biomarkers(
    audio_path: str,
    pitch_floor: float = 70.0,
    pitch_ceiling: float = 1000.0
) -> Dict[str, Any]:
    """
    Extracts clinical and pedagogical acoustic voice biomarkers using Praat/Parselmouth:
    - Fundamental Frequency statistics (Mean, Median, Std, Range)
    - Jitter (local, rap, ppq5): Cycle-to-cycle frequency variation (breath support/tremor)
    - Shimmer (local, apq3, apq5): Cycle-to-cycle amplitude variation (cord closure consistency)
    - Harmonics-to-Noise Ratio (HNR): Breathiness vs. resonance vs. pressed phonation
    - Formant frequencies (F1, F2, F3, F4) & Formant Dispersion
    - Singer's Formant Power Ratio (2.8-3.2 kHz vs 0-2 kHz)
    - Vibrato Rate (Hz) and Extent (cents)
    """
    sound = parselmouth.Sound(audio_path)
    total_duration = sound.get_total_duration()
    
    if total_duration < 0.1:
        return {"error": "Audio file too short for acoustic analysis."}

    # 1. Pitch Extraction
    pitch = sound.to_pitch(time_step=0.01, pitch_floor=pitch_floor, pitch_ceiling=pitch_ceiling)
    f0_values = pitch.selected_array['frequency']
    voiced_f0 = f0_values[f0_values > 0]
    
    if len(voiced_f0) == 0:
        return {
            "duration": round(total_duration, 3),
            "voiced_ratio": 0.0,
            "mean_f0": 0.0,
            "jitter_local_percent": 0.0,
            "shimmer_local_percent": 0.0,
            "hnr_db": 0.0,
            "vibrato_rate_hz": 0.0,
            "vibrato_extent_cents": 0.0,
            "singers_formant_ratio_db": 0.0,
            "formants": {"f1": 0.0, "f2": 0.0, "f3": 0.0, "f4": 0.0}
        }

    mean_f0 = float(np.mean(voiced_f0))
    median_f0 = float(np.median(voiced_f0))
    std_f0 = float(np.std(voiced_f0))
    min_f0 = float(np.min(voiced_f0))
    max_f0 = float(np.max(voiced_f0))
    voiced_ratio = float(len(voiced_f0) / len(f0_values))

    # 2. Point Process for Perturbation (Jitter & Shimmer)
    point_process = call(sound, "To PointProcess (periodic, cc)", pitch_floor, pitch_ceiling)
    
    try:
        jitter_local = float(call(point_process, "Get jitter (local)", 0, 0, 0.0001, 0.02, 1.3)) * 100.0
        jitter_rap = float(call(point_process, "Get jitter (rap)", 0, 0, 0.0001, 0.02, 1.3)) * 100.0
        jitter_ppq5 = float(call(point_process, "Get jitter (ppq5)", 0, 0, 0.0001, 0.02, 1.3)) * 100.0
    except Exception:
        jitter_local, jitter_rap, jitter_ppq5 = 0.0, 0.0, 0.0

    try:
        shimmer_local = float(call([sound, point_process], "Get shimmer (local)", 0, 0, 0.0001, 0.02, 1.3, 1.6)) * 100.0
        shimmer_apq3 = float(call([sound, point_process], "Get shimmer (apq3)", 0, 0, 0.0001, 0.02, 1.3, 1.6)) * 100.0
        shimmer_apq5 = float(call([sound, point_process], "Get shimmer (apq5)", 0, 0, 0.0001, 0.02, 1.3, 1.6)) * 100.0
    except Exception:
        shimmer_local, shimmer_apq3, shimmer_apq5 = 0.0, 0.0, 0.0

    # 3. Harmonics-to-Noise Ratio (HNR)
    try:
        harmonicity = call(sound, "To Harmonicity (cc)", 0.01, pitch_floor, 0.1, 1.0)
        hnr_db = float(call(harmonicity, "Get mean", 0, 0))
    except Exception:
        hnr_db = 0.0

    # 4. Formant Analysis (F1 - F4) via Burg Method
    try:
        formant = sound.to_formant_burg(time_step=0.01, max_number_of_formants=5, maximum_formant=5500.0)
        f1 = float(call(formant, "Get mean", 1, 0, 0, "Hertz"))
        f2 = float(call(formant, "Get mean", 2, 0, 0, "Hertz"))
        f3 = float(call(formant, "Get mean", 3, 0, 0, "Hertz"))
        f4 = float(call(formant, "Get mean", 4, 0, 0, "Hertz"))
    except Exception:
        f1, f2, f3, f4 = 0.0, 0.0, 0.0, 0.0

    # 5. Singer's Formant Power Ratio (2.8 - 3.2 kHz vs. 0.0 - 2.0 kHz)
    try:
        spectrum = sound.to_spectrum()
        band_singers = float(call(spectrum, "Get band energy", 2800.0, 3200.0))
        band_low = float(call(spectrum, "Get band energy", 0.0, 2000.0))
        if band_low > 0 and band_singers > 0:
            singers_ratio_db = 10.0 * np.log10(band_singers / band_low)
        else:
            singers_ratio_db = -99.0
    except Exception:
        singers_ratio_db = -99.0

    # 6. Vibrato Analysis (Rate & Extent via modulation spectrum)
    vibrato_rate = 0.0
    vibrato_extent_cents = 0.0
    if len(voiced_f0) > 40: # At least 0.4s of continuous voicing
        f0_detrended = voiced_f0 - np.convolve(voiced_f0, np.ones(15)/15, mode='same')
        dt = 0.01 # 10ms sampling
        fft_vals = np.abs(np.fft.rfft(f0_detrended))
        freqs = np.fft.rfftfreq(len(f0_detrended), d=dt)
        
        # Vibrato search band: 4.0 Hz to 8.5 Hz
        vib_band = (freqs >= 4.0) & (freqs <= 8.5)
        if np.any(vib_band):
            band_fft = fft_vals[vib_band]
            band_freqs = freqs[vib_band]
            peak_idx = np.argmax(band_fft)
            
            # If peak is significant relative to background
            if band_fft[peak_idx] > 1.8 * np.mean(fft_vals):
                vibrato_rate = float(band_freqs[peak_idx])
                # Calculate extent in cents
                cents_series = 1200.0 * np.log2(voiced_f0 / median_f0)
                vibrato_extent_cents = float((np.percentile(cents_series, 95) - np.percentile(cents_series, 5)) / 2.0)

    return {
        "duration": round(total_duration, 3),
        "voiced_ratio": round(voiced_ratio, 3),
        "mean_f0": round(mean_f0, 2),
        "median_f0": round(median_f0, 2),
        "std_f0": round(std_f0, 2),
        "min_f0": round(min_f0, 2),
        "max_f0": round(max_f0, 2),
        "jitter_local_percent": round(jitter_local, 3),
        "jitter_rap_percent": round(jitter_rap, 3),
        "jitter_ppq5_percent": round(jitter_ppq5, 3),
        "shimmer_local_percent": round(shimmer_local, 3),
        "shimmer_apq3_percent": round(shimmer_apq3, 3),
        "shimmer_apq5_percent": round(shimmer_apq5, 3),
        "hnr_db": round(hnr_db, 2),
        "formants": {
            "f1": round(f1, 1),
            "f2": round(f2, 1),
            "f3": round(f3, 1),
            "f4": round(f4, 1)
        },
        "singers_formant_ratio_db": round(singers_ratio_db, 2),
        "vibrato_rate_hz": round(vibrato_rate, 2),
        "vibrato_extent_cents": round(vibrato_extent_cents, 1)
    }
