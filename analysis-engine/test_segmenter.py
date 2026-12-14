import json
import soundfile as sf
import numpy as np
from pitch_analysis.yin import fast_yin
from note_segmentation.segmenter import segment_pitch_to_notes, detect_vocal_techniques

def test_melody_segmentation():
    audio, sr = sf.read("shared/fixtures/stepped_melody_c_major.wav")
    times, f0, conf = fast_yin(audio, sr)
    notes = segment_pitch_to_notes(times, f0, conf)
    
    print(f"Extracted {len(notes)} notes from C major stepped melody:")
    for n in notes:
        print(f"  Note {n['note_name']} (MIDI {n['midi_note']}): {n['start_time']}s - {n['end_time']}s ({n['duration']}s), freq={n['frequency_hz']}Hz, dev={n['pitch_deviation_cents']} cents")
        
    assert len(notes) == 4, f"Expected 4 notes, got {len(notes)}"
    names = [n["note_name"] for n in notes]
    expected = ["C4", "E4", "G4", "C5"]
    assert names == expected, f"Expected {expected}, got {names}"
    print("All melody segmentation assertions passed!")


def test_one_frame_pitch_glitch_does_not_split_a_note():
    from pitch_analysis.yin import midi_to_hz
    times = np.arange(0, 1, 0.01)
    f0 = np.full(len(times), midi_to_hz(69), dtype=float)
    f0[50] = midi_to_hz(76)
    confidence = np.full(len(times), 0.95)
    notes = segment_pitch_to_notes(times, f0, confidence)
    assert len(notes) == 1
    assert notes[0]["note_name"] == "A4"


def test_vibrato_annotation_finds_exact_sustained_region():
    times = np.arange(0, 2, 0.01)
    cents = 28 * np.sin(2 * np.pi * 5.5 * times)
    f0 = 440 * 2 ** (cents / 1200)
    confidence = np.full(len(times), 0.95)
    markers = detect_vocal_techniques(times, f0, confidence)
    assert markers
    assert markers[0]["kind"] == "vibrato"
    assert markers[0]["start_time"] <= 0.3
    assert markers[-1]["end_time"] >= 1.6

if __name__ == "__main__":
    test_melody_segmentation()
    test_one_frame_pitch_glitch_does_not_split_a_note()
    test_vibrato_annotation_finds_exact_sustained_region()
