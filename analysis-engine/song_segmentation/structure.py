from typing import List, Dict, Any
import numpy as np

def segment_song_structure(
    duration: float,
    notes: List[Dict[str, Any]]
) -> List[Dict[str, Any]]:
    """
    Splits detected notes into practice phrases at vocal pauses. These labels
    describe segmentation only; musical sections are not inferred here.
    """
    if not notes:
        return [{
            "id": "phrase_0",
            "section": "Full Song",
            "start_time": 0.0,
            "end_time": duration,
            "note_count": 0
        }]

    phrases = []
    current_phrase_notes = []
    phrase_idx = 1

    for i, n in enumerate(notes):
        current_phrase_notes.append(n)
        # If gap between this note and next note is > 0.5s or end of notes
        is_last = (i == len(notes) - 1)
        gap = (notes[i+1]["start_time"] - n["end_time"]) if not is_last else 999.0

        if gap > 0.5 or is_last:
            p_start = current_phrase_notes[0]["start_time"]
            p_end = current_phrase_notes[-1]["end_time"]
            
            phrases.append({
                "id": f"phrase_{phrase_idx}",
                "section": f"Phrase {phrase_idx}",
                "start_time": round(p_start, 3),
                "end_time": round(p_end, 3),
                "duration": round(p_end - p_start, 3),
                "note_count": len(current_phrase_notes),
                "notes": current_phrase_notes
            })
            phrase_idx += 1
            current_phrase_notes = []

    return phrases
