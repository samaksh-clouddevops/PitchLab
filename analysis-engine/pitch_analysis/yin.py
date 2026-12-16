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

    # Only the current batch is materialized, even on a multi-hour recording.
    windows = np.lib.stride_tricks.sliding_window_view(audio, frame_length)[::hop_length]
    # No wraparound for lags through max_period + 1. Avoid computing unused
    # long lags; round up to a multiple that is friendly to the FFT library.
    fft_length = ((frame_length + max_period + 1 + 511) // 512) * 512
    batch = 16
    for start in range(0, n_frames, batch):
        frames = np.asarray(windows[start:start + batch], dtype=np.float64)
        squares = frames * frames
        active = np.flatnonzero(np.sqrt(squares.mean(axis=1)) >= 0.005)
        if not active.size:
            continue
        if active.size != len(frames):
            frames, squares = frames[active], squares[active]
        spectrum = np.fft.rfft(frames, fft_length, axis=1)
        acf = np.fft.irfft(spectrum * spectrum.conj(), axis=1)[:, :len(tau)]
        energy = np.empty((len(frames), frame_length + 1))
        energy[:, 0] = 0
        np.cumsum(squares, axis=1, out=energy[:, 1:])
        # Match the autocorrelation's overlap: [0,n-tau) and [tau,n).
        d = energy[:, -1:-len(tau)-1:-1] + (energy[:, -1:] - energy[:, :len(tau)])
        np.maximum(0, d - 2 * acf, out=d)
        d[:, 0] = 0
        cumulative = np.cumsum(d, axis=1)
        cmndf = np.divide(d * tau, cumulative, out=np.ones_like(d), where=cumulative > 0)

        # First below-threshold point that stops descending (including plateaus).
        candidates = cmndf[:, min_period:max_period + 1]
        troughs = candidates < trough_threshold
        troughs[:, :-1] &= candidates[:, :-1] <= candidates[:, 1:]
        found = troughs.any(axis=1)
        best = min_period + troughs.argmax(axis=1)
        if not found.all():
            best[~found] = min_period + candidates[~found].argmin(axis=1)
        rows = np.arange(len(frames))
        first = cmndf[rows, best]
        # Preserve the second-harmonic check only for threshold-selected lags.
        for row in np.flatnonzero(found & (first >= 0.025)):
            doubled = 2 * best[row]
            radius = max(2, doubled // 50)
            left, right = doubled - radius, min(max_period, doubled + radius)
            if best[row] < left <= right:
                curve = cmndf[row]
                longer = left + np.argmin(curve[left:right + 1])
                value = curve[longer]
                if (value <= first[row] * 0.4 and first[row] - value >= 0.025
                        and value <= curve[longer - 1] and value <= curve[longer + 1]):
                    best[row] = longer

        alpha, beta, gamma = (cmndf[rows, best + shift] for shift in (-1, 0, 1))
        denom = 2 * (alpha - 2 * beta + gamma)
        offset = np.divide(alpha - gamma, denom, out=np.zeros_like(beta), where=denom > 1e-6)
        hz = sr / (best + np.clip(offset, -0.5, 0.5))
        voiced = (found | (beta <= 0.45)) & (hz >= fmin) & (hz <= fmax)
        indices = start + active[voiced]
        f0[indices] = hz[voiced]
        confidence[indices] = np.maximum(0, 1 - beta[voiced])

    return times, f0, confidence
