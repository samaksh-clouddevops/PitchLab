import json
import soundfile as sf
import numpy as np
from pitch_analysis.yin import fast_yin
from song_segmentation.structure import segment_song_structure
from note_segmentation.segmenter import segment_pitch_to_notes, detect_vocal_techniques

def test_melody_segmentation():
    audio, sr = sf.read("shared/fixtures/stepped_melody_c_major.wav")
    times, f0, conf = fast_yin(audio, sr)
    notes = segment_pitch_to_notes(times, f0, conf)
    
    print(f"Extracted {len(notes)} notes from C major stepped melody:")
    for n in notes:
        print(f"  Note {n['note_name']} (MIDI {n['midi_note']}): {n['start_time']}s - {n['end_time']}s ({n['duration']}s), freq={n['frequency_hz']}Hz, dev={n['pitch_deviation_cents']} cents")
        
    assert len(notes) == 4, f"Expected 4 notes, got {len(notes)}"
    assert all(round(n["end_time"] - n["start_time"], 3) == n["duration"] for n in notes)
    names = [n["note_name"] for n in notes]
    expected = ["C4", "E4", "G4", "C5"]
    assert names == expected, f"Expected {expected}, got {names}"
    print("All melody segmentation assertions passed!")


def test_continuous_and_sustained_notes_fit_breath_limit():
    notes = [{"start_time": start, "end_time": end, "duration": end - start}
             for start, end in [(0, 1), (1, 2), (2, 3), (3, 8)]]
    phrases = segment_song_structure(8, notes, max_seconds=2)
    assert all(0 < phrase["duration"] <= 2 for phrase in phrases)
    assert sum(p["duration"] for p in phrases) == 8
    assert notes[-1]["duration"] == 5


def test_breath_before_limit_beats_a_cut_between_connected_notes():
    notes = [{"start_time": a, "end_time": b, "duration": b - a}
             for a, b in [(0, 1), (1, 2), (2.35, 3.35), (3.35, 4.35), (4.35, 5.35)]]
    phrases = segment_song_structure(6, notes, max_seconds=4)
    assert [p["note_count"] for p in phrases] == [2, 3]
    assert [n for p in phrases for n in p["notes"]] == notes
    assert all(p["duration"] <= 4 for p in phrases)
    assert len(segment_song_structure(6, notes, max_seconds=6)) == 1


def test_balance_connected_notes_without_crossing_a_long_rest():
    notes = [{"start_time": i, "end_time": i + 1, "duration": 1} for i in [0, 1, 2, 3, 4, 8]]
    phrases = segment_song_structure(9, notes, max_seconds=4)
    assert sorted(p["note_count"] for p in phrases[:2]) == [2, 3]
    assert phrases[2]["start_time"] == 8
    assert [p["id"] for p in phrases] == ["phrase_1", "phrase_2", "phrase_3"]


def test_short_semitone_steps_and_rearticulation_are_not_vibrato():
    midi = np.repeat([69, 70, 69, 70, 69, 0, 69], 12)
    times = np.arange(len(midi)) * 0.01 + 0.005
    f0 = np.where(midi == 0, 0, 440 * 2 ** ((midi - 69) / 12))
    notes = segment_pitch_to_notes(times, f0, np.ones(len(times)))
    assert [n["midi_note"] for n in notes] == [69, 70, 69, 70, 69, 69]
    assert all(n["duration"] == 0.12 for n in notes)


def test_quick_notes_with_smooth_transitions_keep_their_plateaus():
    # Real pitch estimates don't switch instantaneously at note onsets.
    midi = np.repeat([69.0, 70.0] * 3, 14)
    curve = np.convolve(np.pad(midi, 1, mode='edge'), np.ones(3) / 3, mode='valid')
    times = np.arange(len(midi)) * 0.01 + 0.005
    f0 = 440 * 2 ** ((curve - 69) / 12)
    notes = segment_pitch_to_notes(times, f0, np.ones(len(times)))
    assert [n['midi_note'] for n in notes] == [69, 70] * 3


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
