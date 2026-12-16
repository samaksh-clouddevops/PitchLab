import numpy as np

def hz_to_midi(hz: float) -> float:
    """Convert frequency in Hz to fractional MIDI pitch number."""
    if hz <= 0:
        return 0.0
    return 69.0 + 12.0 * np.log2(hz / 440.0)

def midi_to_hz(midi: float) -> float:
    """Convert MIDI pitch number to frequency in Hz."""
    return 440.0 * (2.0 ** ((midi - 69.0) / 12.0))

def midi_to_note_name(midi: float) -> str:
    """Convert MIDI number to musical note name (e.g., 60 -> C4, 69 -> A4)."""
    if midi <= 0:
        return "Rest"
    note_names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    rounded = int(round(midi))
    name = note_names[rounded % 12]
    octave = (rounded // 12) - 1
    return f"{name}{octave}"

def cents_deviation(freq: float, target_freq: float) -> float:
    """Calculate pitch error in cents between two frequencies."""
    if freq <= 0 or target_freq <= 0:
        return 0.0
    return 1200.0 * np.log2(freq / target_freq)

def fast_yin(
    audio: np.ndarray,
    sr: int,
    frame_length: int = 2048,
    hop_length: int = 441, # ~10ms at 44.1kHz
    fmin: float = 65.41,   # C2
    fmax: float = 1046.50, # C6
    trough_threshold: float = 0.15
):
    """
    Highly optimized vectorized YIN pitch estimation algorithm in pure NumPy.
    Returns:
        times: array of frame timestamps in seconds
        f0: estimated fundamental frequency in Hz (0.0 for unvoiced/silence)
        confidence: pitch confidence [0.0, 1.0]
    """
    min_period = max(1, int(sr / fmax))
    max_period = min(frame_length // 2, int(np.ceil(sr / fmin)))
    if max_period <= min_period:
        raise ValueError("Analysis window too short for this sample rate and pitch range")
    tau = np.arange(max_period + 2)  # include both interpolation neighbors
    n_frames = (len(audio) - frame_length) // hop_length + 1
    
    if n_frames <= 0:
        return np.array([]), np.array([]), np.array([])
        
    # Each estimate summarizes a full frame, so timestamp the frame center;
    # labeling it with the left edge makes the melody appear early by half a window.
    times = np.arange(n_frames) * (hop_length / sr) + (frame_length / (2 * sr))
    f0 = np.zeros(n_frames, dtype=np.float32)
    confidence = np.zeros(n_frames, dtype=np.float32)

    for i in range(n_frames):
        start = i * hop_length
        frame = np.asarray(audio[start : start + frame_length], dtype=np.float64)
        
        # Energy check for silence
        rms = np.sqrt(np.mean(frame ** 2))
        if rms < 0.005:
            continue
            
        # Step 1: Difference function d_t(tau)
        # Using correlation via FFT for high efficiency
        n = frame_length
        f_fft = np.fft.rfft(frame, 2 * n)
        power_spec = f_fft * np.conj(f_fft)
        acf = np.fft.irfft(power_spec)[:len(tau)]
        # Match the autocorrelation's overlap: [0,n-tau) and [tau,n).
        energy = np.concatenate(([0.0], np.cumsum(frame * frame)))
        d = np.maximum(0, energy[n - tau] + (energy[n] - energy[tau]) - 2 * acf)
        d[0] = 0
        cumulative = np.cumsum(d)
        cmndf = np.divide(d * tau, cumulative, out=np.ones_like(d), where=cumulative > 0)

        candidates = cmndf[min_period:max_period + 1]
        below = np.flatnonzero(candidates < trough_threshold)
        if len(below):
            best_tau = min_period + int(below[0])
            while best_tau < max_period and cmndf[best_tau + 1] < cmndf[best_tau]:
                best_tau += 1

            # A dominant second harmonic can make half a cycle look periodic.
            # Check near twice the lag, but require both an absolute and relative
            # improvement: clean higher notes also repeat after two cycles.
            first = cmndf[best_tau]
            doubled = 2 * best_tau
            radius = max(2, doubled // 50)
            left = doubled - radius
            if first >= 0.025 and left > best_tau and left <= max_period:
                right = min(max_period, doubled + radius)
                longer = left + int(np.argmin(cmndf[left:right + 1]))
                value = cmndf[longer]
                if (value <= first * 0.4 and first - value >= 0.025
                        and value <= cmndf[longer - 1] and value <= cmndf[longer + 1]):
                    best_tau = longer
        else:
            best_tau = min_period + np.argmin(candidates)
            if cmndf[best_tau] > 0.45: # unvoiced
                best_tau = 0

        if best_tau > 0:
            # Parabolic interpolation for sub-sample accuracy
            alpha, beta, gamma = cmndf[best_tau - 1:best_tau + 2]
            denom = 2 * (alpha - 2 * beta + gamma)
            interp_tau = float(best_tau)
            if denom > 1e-6:
                interp_tau += np.clip((alpha - gamma) / denom, -0.5, 0.5)
                
            est_f0 = sr / interp_tau
            if fmin <= est_f0 <= fmax:
                f0[i] = est_f0
                confidence[i] = max(0.0, 1.0 - cmndf[best_tau])

    return times, f0, confidence
