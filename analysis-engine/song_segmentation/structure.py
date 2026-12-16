from typing import List, Dict, Any
import math

def segment_song_structure(
    duration: float,
    notes: List[Dict[str, Any]],
    max_seconds: float = 12.0,
) -> List[Dict[str, Any]]:
    """
    Splits detected notes into practice phrases at vocal pauses. These labels
    describe segmentation only; musical sections are not inferred here.
    """
    if not math.isfinite(max_seconds) or max_seconds < 0.1:
        raise ValueError("Phrase limit must be at least 0.1 seconds")
    if not notes:
        return [{
            "id": "phrase_0",
            "section": "Full Song",
            "start_time": 0.0,
            "end_time": duration,
            "duration": duration,
            "notes": [],
            "note_count": 0
        }]

    # Subdivide sustained notes only in practice copies, never in the original
    # note list (used by MIDI export). Avoid a very short last fragment.
    practice_notes = []
    for note in notes:
        start, end = note["start_time"], note["end_time"]
        parts = max(1, math.ceil((end - start - 1e-9) / max_seconds))
        if parts == 1:
            practice_notes.append(note)
            continue
        for part in range(parts):
            left = round(start + (end - start) * part / parts, 3)
            right = round(start + (end - start) * (part + 1) / parts, 3)
            practice_notes.append(dict(note, start_time=left, end_time=right, duration=round(right - left, 3)))

    # Plan backwards within the breath limit. Minimize phrase count first,
    # then prefer balanced lengths and gaps over cuts between connected notes.
    count = len(practice_notes)
    costs = [(0, 0.0)] * (count + 1)
    next_start = [0] * count
    for start in range(count - 1, -1, -1):
        first = practice_notes[start]["start_time"]
        for stop in range(start + 1, count + 1):
            end = practice_notes[stop - 1]["end_time"]
            span = end - first
            if stop > start + 1 and span > max_seconds + 1e-9:
                break
            gap = practice_notes[stop]["start_time"] - end if stop < count else math.inf
            mandatory = gap > 0.5 + 1e-9
            # A 350 ms pause is a full opportunity to breathe. Don't force a
            # split at a shorter pause if the entire passage already fits.
            cut_penalty = max(0.0, 1.0 - max(0.0, gap) / 0.35)
            remaining, penalty = costs[stop]
            cost = (remaining + 1, penalty + (1 - span / max_seconds) ** 2 + cut_penalty)
            if stop == start + 1 or cost < costs[start]:
                costs[start] = cost
                next_start[start] = stop
            if mandatory:
                break

    phrases = []
    start = 0
    while start < count:
        group = practice_notes[start:next_start[start]]
        phrase_idx = len(phrases) + 1
        p_start, p_end = group[0]["start_time"], group[-1]["end_time"]
        phrases.append({
            "id": f"phrase_{phrase_idx}",
            "section": f"Phrase {phrase_idx}",
            "start_time": round(p_start, 3),
            "end_time": round(p_end, 3),
            "duration": round(p_end - p_start, 3),
            "note_count": len(group),
            "notes": group
        })
        start = next_start[start]

    return phrases
