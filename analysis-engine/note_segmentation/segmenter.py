from typing import List, Dict, Any
import numpy as np
from pitch_analysis.yin import hz_to_midi, midi_to_note_name, midi_to_hz


def _boundary_pitches(pitches: np.ndarray, step: float, tolerance: float) -> np.ndarray:
    """Follow the center of repeated smooth swings only for finding note edges."""
    if step <= 0:
        return pitches
    width = max(5, 2 * round(0.2 / step) + 1)
    result = pitches.copy()
    # Never average across a rest or an abrupt step, even inside a trill.
    breaks = np.flatnonzero(np.abs(np.diff(pitches)) > tolerance) + 1
    edges = np.r_[0, breaks, len(pitches)]
    for left, right in zip(edges, edges[1:]):
        if right - left < width or pitches[left] == 0:
            continue
        run = pitches[left:right]
        windows = np.lib.stride_tricks.sliding_window_view(run, width)
        span = np.ptp(windows, axis=1)
        motion = np.lib.stride_tricks.sliding_window_view(np.abs(np.diff(run)), width - 1)
        # A slide traverses its range once. Vibrato traverses it several times
        # and keeps moving, unlike alternating notes with flat plateaus.
        moving = np.mean(motion > 5 * step, axis=1)  # fraction above 5 semitones/s
        swings = ((span >= tolerance) & (span <= 1.8)
                  & (motion.sum(axis=1) >= 2.5 * span) & (moving > 0.5))
        if np.any(swings):
            indices = np.clip(np.arange(len(run)) - width // 2, 0, len(windows) - 1)
            result[left:right] = np.where(swings[indices], windows.mean(axis=1)[indices], run)
    return result


def segment_pitch_to_notes(
    times: np.ndarray,
    f0: np.ndarray,
    confidence: np.ndarray,
    min_confidence: float = 0.6,
    min_duration: float = 0.10,
    pitch_tolerance_semitones: float = 0.6,
) -> List[Dict[str, Any]]:
    """Convert a continuous contour to stable note events, discarding brief glitches."""
    if not len(f0):
        return []
    step = float(np.median(np.diff(times))) if len(times) > 1 else 0.01
    valid = (f0 > 0) & (confidence >= min_confidence)
    pitches = np.zeros(len(f0), dtype=float)
    pitches[valid] = np.array([hz_to_midi(float(value)) for value in f0[valid]])

    # Suppress isolated one-frame octave/period errors when both neighbors agree.
    for i in range(1, len(pitches) - 1):
        if valid[i - 1] and valid[i] and valid[i + 1]:
            neighbors = float(np.median([pitches[i - 1], pitches[i + 1]]))
            if abs(pitches[i] - neighbors) > 1.2 and abs(pitches[i - 1] - pitches[i + 1]) < 0.35:
                pitches[i] = neighbors

    boundaries = _boundary_pitches(pitches, step, pitch_tolerance_semitones)
    events: List[Dict[str, Any]] = []
    start: int | None = None
    values: list[float] = []
    confs: list[float] = []

    def finish(end_index: int) -> None:
        nonlocal start, values, confs
        if start is not None and values:
            # Frame centers define half-open intervals; round the edges once.
            left = round(max(0.0, float(times[start] - step / 2)), 3)
            right = round(float(times[end_index] + step / 2), 3)
            duration = round(right - left, 3)
            if duration >= min_duration:
                # Measure the actual pitch, not the smoothed boundary signal.
                median = float(np.median(pitches[start:end_index + 1]))
                midi = int(round(median))
                frequency = float(midi_to_hz(median))
                target = float(midi_to_hz(midi))
                events.append({
                    "start_time": left,
                    "end_time": right,
                    "duration": round(duration, 3),
                    "midi_note": midi,
                    "fractional_midi": round(median, 2),
                    "note_name": midi_to_note_name(median),
                    "frequency_hz": round(frequency, 2),
                    "target_frequency_hz": round(target, 2),
                    "pitch_deviation_cents": round(1200.0 * np.log2(frequency / target), 1),
                    "average_confidence": round(float(np.mean(confs)), 2),
                })
        start, values, confs = None, [], []

    for i, pitch in enumerate(boundaries):
        if pitch <= 0:
            finish(i - 1)
            continue
        if start is None:
            start, values, confs = i, [float(pitch)], [float(confidence[i])]
            continue
        if abs(float(pitch) - float(np.median(values))) <= pitch_tolerance_semitones:
            values.append(float(pitch))
            confs.append(float(confidence[i]))
        else:
            finish(i - 1)
            start, values, confs = i, [float(pitch)], [float(confidence[i])]
    finish(len(pitches) - 1)

    # Join a brief same-note break; discard tiny intermediate detections only
    # when both neighboring notes agree on pitch. Keep real ornaments/transitions.
    cleaned: List[Dict[str, Any]] = []
    index = 0
    while index < len(events):
        event = events[index]
        if (event["duration"] < 0.06 and index > 0 and index + 1 < len(events)
                and events[index - 1]["midi_note"] == events[index + 1]["midi_note"]):
            index += 1
            following = events[index]
            previous = cleaned[-1]
            previous["end_time"] = following["end_time"]
            previous["duration"] = round(previous["end_time"] - previous["start_time"], 3)
            index += 1
            continue
        if cleaned and event["midi_note"] == cleaned[-1]["midi_note"] and event["start_time"] - cleaned[-1]["end_time"] <= 0.06:
            previous = cleaned[-1]
            previous["end_time"] = event["end_time"]
            previous["duration"] = round(previous["end_time"] - previous["start_time"], 3)
            previous["average_confidence"] = round((previous["average_confidence"] + event["average_confidence"]) / 2, 2)
            index += 1
            continue
        cleaned.append(event)
        index += 1
    return cleaned


def detect_vocal_techniques(times: np.ndarray, f0: np.ndarray, confidence: np.ndarray) -> List[Dict[str, Any]]:
    """Find likely sustained vibrato spans in a pitch contour for contextual coaching."""
    if len(times) < 80:
        return []
    step = float(np.median(np.diff(times)))
    if step <= 0:
        return []
    window = max(60, round(0.8 / step))
    stride = max(1, round(0.2 / step))
    midi = np.zeros(len(f0), dtype=float)
    valid = (f0 > 0) & (confidence >= 0.55)
    midi[valid] = 69 + 12 * np.log2(f0[valid] / 440.0)
    candidates = []
    for left in range(0, len(times) - window + 1, stride):
        right = left + window
        if np.mean(valid[left:right]) < 0.9:
            continue
        curve = midi[left:right]
        # Remove the singer's slow pitch drift before testing periodic modulation.
        x = np.arange(window, dtype=float)
        slope, intercept = np.polyfit(x, curve, 1)
        residual = curve - (slope * x + intercept)
        residual -= np.mean(residual)
        spectrum = np.abs(np.fft.rfft(residual * np.hanning(window)))
        frequencies = np.fft.rfftfreq(window, d=step)
        band = np.flatnonzero((frequencies >= 3.5) & (frequencies <= 8.5))
        if not len(band):
            continue
        peak_index = int(band[np.argmax(spectrum[band])])
        amplitude_semitones = 2.0 * spectrum[peak_index] / max(float(np.sum(np.hanning(window))), 1.0)
        total = float(np.sum(spectrum[1:] ** 2))
        band_power = float(np.sum(spectrum[band] ** 2))
        if amplitude_semitones * 100 >= 12 and band_power / max(total, 1e-9) >= 0.38:
            candidates.append({
                "start_time": round(float(times[left]), 2),
                "end_time": round(float(times[right - 1]), 2),
                "kind": "vibrato",
                "label": "Possible vibrato",
                "detail": f"Regular pitch movement near {frequencies[peak_index]:.1f} Hz",
            })
    merged: List[Dict[str, Any]] = []
    for marker in candidates:
        if merged and marker["start_time"] <= merged[-1]["end_time"] + 0.08:
            merged[-1]["end_time"] = marker["end_time"]
        else:
            merged.append(marker)
    return merged
