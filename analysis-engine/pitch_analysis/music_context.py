"""Lightweight, local estimates of key and tempo for imported audio."""
import numpy as np


_MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
_MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
_PITCH_NAMES = ("C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B")


def _downsample(audio: np.ndarray, source_sr: int, target_sr: int = 11025) -> tuple[np.ndarray, int]:
    step = max(1, round(source_sr / target_sr))
    signal = np.asarray(audio, dtype=np.float32)
    if step == 1 or not signal.size:
        return signal, source_sr
    # Symmetric low-pass before decimation, with no shift in beat timestamps.
    radius = 12 * step
    taps = np.sinc(0.85 * np.arange(-radius, radius + 1) / step) * np.hanning(2 * radius + 1)
    kernel = (taps / taps.sum()).astype(np.float32)
    filtered = np.convolve(np.pad(signal, radius), kernel, mode="valid")
    return filtered[::step], source_sr // step


def _onset_envelope(audio: np.ndarray, sample_rate: int) -> tuple[np.ndarray, float]:
    signal, sr = _downsample(audio, sample_rate)
    frame, hop = 1024, 256
    if len(signal) < frame * 2:
        return np.array([], dtype=np.float64), hop / sr
    windows = np.lib.stride_tricks.sliding_window_view(signal, frame)[::hop]
    spectrum = np.abs(np.fft.rfft(windows * np.hanning(frame), axis=1))
    flux = np.maximum(0, np.diff(spectrum, axis=0)).sum(axis=1)
    return flux.astype(np.float64), hop / sr


def estimate_tempo(audio: np.ndarray, sample_rate: int) -> float:
    """Estimate quarter-note BPM by autocorrelating spectral flux."""
    return _tempo(*_onset_envelope(audio, sample_rate))


def _tempo(flux, frame_seconds):
    if len(flux) < 2:
        return 0.0
    flux = flux - np.mean(flux)
    if np.max(np.abs(flux)) < 1e-8:
        return 0.0
    frames_per_second = 1 / frame_seconds
    min_lag = max(1, int(frames_per_second * 60 / 200))
    max_lag = min(len(flux) - 1, int(frames_per_second * 60 / 60))
    if max_lag <= min_lag:
        return 0.0
    # Only the 60–200 BPM window matters. Avoid quadratic full-song correlation.
    corr = [np.sum(flux[k:] * flux[:-k]) for k in range(min_lag, max_lag + 1)]
    lag = min_lag + int(np.argmax(corr))
    bpm = 60 * frames_per_second / lag
    return round(float(bpm), 1)


def estimate_beat_offset(audio: np.ndarray, sample_rate: int, bpm: float) -> float:
    """Estimate the strongest rhythmic phase in the opening 24 seconds."""
    if not np.isfinite(bpm) or bpm <= 0:
        return 0.0
    return _beat_offset(*_onset_envelope(audio, sample_rate), bpm)


def _beat_offset(flux, frame_seconds, bpm):
    if not len(flux):
        return 0.0
    period = 60.0 / bpm
    duration = min(len(flux) * frame_seconds, 24.0)
    frame_limit = min(len(flux), int(duration / frame_seconds))
    if frame_limit < 8:
        return 0.0
    onset_times = (np.arange(frame_limit) + 1) * frame_seconds
    onset = flux[:frame_limit]
    phase_step = frame_seconds / 2
    phases = np.arange(0.0, period, phase_step)
    best_phase, best_score = 0.0, -np.inf
    max_beats = int(duration / period) + 1
    for phase in phases:
        beat_times = phase + np.arange(max_beats) * period
        beat_times = beat_times[(beat_times >= 0) & (beat_times < duration)]
        if not len(beat_times):
            continue
        indices = np.rint(beat_times / frame_seconds).astype(int) - 1
        indices = np.clip(indices, 0, frame_limit - 1)
        score = float(np.sum(onset[indices]))
        if score > best_score:
            best_phase, best_score = float(phase), score
    # Spectral windows register a transient a little before its sample peak.
    # Shift by two analysis hops to place the click on the audible onset.
    calibrated_phase = (best_phase + 2 * frame_seconds) % period
    return round(calibrated_phase, 3)


def estimate_key(audio: np.ndarray, sample_rate: int) -> str:
    """Estimate major/minor key from duration-weighted spectral chroma."""
    signal, sr = _downsample(audio, sample_rate)
    frame, hop = 4096, 1024
    if len(signal) < frame:
        return "Unknown"
    windows = np.lib.stride_tricks.sliding_window_view(signal, frame)[::hop]
    spectrum = np.abs(np.fft.rfft(windows * np.hanning(frame), axis=1))
    frequencies = np.fft.rfftfreq(frame, 1 / sr)
    valid = (frequencies >= 55) & (frequencies <= 2000)
    midi = np.rint(69 + 12 * np.log2(np.maximum(frequencies[valid], 1e-6) / 440)).astype(int)
    chroma = np.zeros(12, dtype=np.float64)
    energy = spectrum[:, valid]
    # Suppress broadband noise and reduce the weight of upper harmonics.
    magnitude = np.mean(energy, axis=0)
    tonal = np.maximum(magnitude - np.median(magnitude), 0)
    np.add.at(chroma, midi % 12, tonal / np.sqrt(frequencies[valid] / 440))
    if np.max(chroma) <= 1e-8:
        return "Unknown"
    chroma /= max(np.linalg.norm(chroma), 1e-12)
    scores = []
    for profile, mode in ((_MAJOR, "major"), (_MINOR, "minor")):
        profile = profile / np.linalg.norm(profile)
        for tonic in range(12):
            scores.append((float(np.dot(chroma, np.roll(profile, tonic))), tonic, mode))
    _, tonic, mode = max(scores)
    return f"{_PITCH_NAMES[tonic]} {mode}"


def estimate_music_context(audio: np.ndarray, sample_rate: int) -> dict:
    audio, sample_rate = _downsample(audio, sample_rate)
    flux, seconds = _onset_envelope(audio, sample_rate)
    bpm = _tempo(flux, seconds)
    alternate = round(bpm / 2, 1) if bpm > 100 else (round(bpm * 2, 1) if bpm > 0 else 0.0)
    beat_bpm = min(bpm, alternate) if bpm > 0 and alternate > 0 else bpm
    offset = _beat_offset(flux, seconds, beat_bpm) if beat_bpm > 0 else 0.0
    return {"estimated_key": estimate_key(audio, sample_rate), "estimated_bpm": bpm, "alternate_bpm": alternate, "beat_offset_seconds": offset}
