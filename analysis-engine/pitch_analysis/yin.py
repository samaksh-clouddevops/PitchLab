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
    min_period = int(sr / fmax)
    max_period = int(sr / fmin)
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
        frame = audio[start : start + frame_length]
        
        # Energy check for silence
        rms = np.sqrt(np.mean(frame ** 2))
        if rms < 0.005:
            continue
            
        # Step 1: Difference function d_t(tau)
        # Using correlation via FFT for high efficiency
        n = frame_length
        f_fft = np.fft.rfft(frame, 2 * n)
        power_spec = f_fft * np.conj(f_fft)
        acf = np.fft.irfft(power_spec)[:max_period + 1]
        
        # Energy terms
        energy = np.cumsum(frame ** 2)
        total_energy = energy[-1]
        
        # d(tau) = r(0) + r_tau(0) - 2 * acf(tau)
        tau = np.arange(max_period + 1)
        r0 = total_energy
        d = r0 + r0 - 2 * acf
        # Safeguard numerical precision
        d = np.maximum(0, d)
        
        # Step 2: Cumulative Mean Normalized Difference Function (CMNDF)
        cmndf = np.zeros_like(d)
        cmndf[0] = 1.0
        cumsum = 0.0
        for t_idx in range(1, len(d)):
            cumsum += d[t_idx]
            cmndf[t_idx] = d[t_idx] / (cumsum / t_idx) if cumsum > 0 else 1.0
            
        # Step 3: Absolute thresholding
        best_tau = 0
        for t_idx in range(min_period, max_period):
            if cmndf[t_idx] < trough_threshold:
                # Seek local minimum
                while t_idx + 1 < max_period and cmndf[t_idx + 1] < cmndf[t_idx]:
                    t_idx += 1
                best_tau = t_idx
                break
                
        if best_tau == 0:
            # Fallback to global minimum in range
            best_tau = min_period + np.argmin(cmndf[min_period:max_period])
            if cmndf[best_tau] > 0.45: # unvoiced
                best_tau = 0

        if best_tau > 0:
            # Parabolic interpolation for sub-sample accuracy
            if 0 < best_tau < max_period:
                alpha = cmndf[best_tau - 1]
                beta = cmndf[best_tau]
                gamma = cmndf[best_tau + 1]
                denom = 2 * (alpha - 2 * beta + gamma)
                if abs(denom) > 1e-6:
                    delta = (alpha - gamma) / denom
                    interp_tau = best_tau + delta
                else:
                    interp_tau = float(best_tau)
            else:
                interp_tau = float(best_tau)
                
            est_f0 = sr / interp_tau
            if fmin <= est_f0 <= fmax:
                f0[i] = est_f0
                confidence[i] = max(0.0, 1.0 - cmndf[best_tau])

    return times, f0, confidence
