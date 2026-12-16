import json
import subprocess
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

from cli import analyze_song
from vocal_separation.hdemucs import separate_with_hdemucs


def test_silent_song_has_decodable_phrase(tmp_path):
    source = tmp_path / "silence.wav"
    sf.write(source, np.zeros(44100), 44100)
    analyze_song(str(source), str(tmp_path / "song"), "isolated_vocal")
    data = json.loads((tmp_path / "song" / "analysis.json").read_text())
    assert data["phrases"] == [dict(id="phrase_0", section="Full Song", start_time=0,
                                    end_time=1, duration=1, note_count=0, notes=[])]
    assert data["pitch_contour"] == []


def test_original_mix_and_stems_use_decoded_stereo(tmp_path):
    source = tmp_path / "tone.flac"
    t = np.arange(48000) / 48000
    tone = np.sin(2 * np.pi * 110 * t)
    stereo = np.column_stack((tone * 0.25, tone * 0.125))
    sf.write(source, stereo, 48000, subtype="PCM_24")
    result = analyze_song(str(source), str(tmp_path / "song"), "isolated_vocal")
    assert result["notes"][0]["frequency_hz"] == pytest.approx(110, abs=0.1)
    for key in ("original_mix_path", "vocal_stem"):
        samples, rate = sf.read(result[key])
        assert rate == 48000 and sf.info(result[key]).format == "WAV"
        np.testing.assert_allclose(samples, stereo, atol=2e-7)


@pytest.mark.parametrize('rate', [44100, 48000])
def test_later_phrases_follow_absolute_audio_time(tmp_path, rate):
    source = tmp_path / 'phrases.wav'
    samples = np.zeros(14 * rate)
    starts = [0.25, 4.125, 12.75]
    tone = 0.3 * np.sin(2 * np.pi * 220 * np.arange(rate // 2) / rate)
    for start in starts:
        offset = round(start * rate)
        samples[offset:offset + len(tone)] = tone
    sf.write(source, samples, rate)
    result = analyze_song(str(source), str(tmp_path / 'song'), 'isolated_vocal')
    assert len(result['phrases']) == len(starts)
    for phrase, start in zip(result['phrases'], starts):
        assert phrase['start_time'] == pytest.approx(start, abs=0.03)
        assert phrase['notes'][0]['start_time'] == phrase['start_time']
        assert phrase['end_time'] == pytest.approx(start + 0.5, abs=0.03)


@pytest.mark.parametrize('rate', [44100, 48000])
def test_expressive_vibrato_keeps_one_target_and_continuous_pitch(tmp_path, rate):
    time = np.arange(rate * 2) / rate
    cents = 70 * np.sin(2 * np.pi * 5.5 * time)
    phase = 2 * np.pi * np.cumsum(220 * 2 ** (cents / 1200)) / rate
    audio = 0.35 * np.sin(phase) + 0.2 * np.sin(2 * phase)
    source = tmp_path / 'sustained.wav'
    sf.write(source, audio, rate)
    data = analyze_song(str(source), str(tmp_path / 'song'), 'isolated_vocal')
    assert [n['note_name'] for n in data['notes']] == ['A3']
    assert data['notes'][0]['duration'] > 1.9
    assert data['phrases'][0]['note_count'] == 1
    assert any(m['kind'] == 'vibrato' for m in data['technique_markers'])
    curve = data['pitch_contour']
    assert len(curve) >= 190
    observed = 1200 * np.log2(np.array([p['f0'] for p in curve]) / 220)
    expected = 70 * np.sin(2 * np.pi * 5.5 * np.array([p['t'] for p in curve]))
    assert np.percentile(np.abs(observed - expected), 95) < 10


def test_missing_weights_do_not_trigger_download(tmp_path, monkeypatch):
    monkeypatch.setenv("PITCHLAB_MODEL_DIR", str(tmp_path))
    with pytest.raises(FileNotFoundError, match="Hybrid Demucs"):
        separate_with_hdemucs("song.wav", "vocals.wav", "backing.wav")


@pytest.mark.skipif(not Path("/usr/bin/afconvert").exists(), reason="Requires macOS Core Audio")
def test_aac_in_m4a_decodes_before_separation(tmp_path):
    wav, m4a = tmp_path / "test.wav", tmp_path / "test.m4a"
    sf.write(wav, 0.3 * np.sin(2 * np.pi * 220 * np.arange(44100) / 44100), 44100)
    subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac", str(wav), str(m4a)], check=True)
    result = analyze_song(str(m4a), str(tmp_path / "song"), "isolated_vocal")
    assert result["notes"][0]["frequency_hz"] == pytest.approx(220, abs=1)