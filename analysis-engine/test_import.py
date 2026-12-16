import json
import subprocess
import sys
from collections import OrderedDict
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

from cli import analyze_song
from vocal_separation.hdemucs import separate_with_hdemucs


def test_worker_survives_failure_and_keeps_songs_independent(tmp_path):
    source = tmp_path / "mélodie test.wav"
    sf.write(source, 0.4 * np.sin(2 * np.pi * 330 * np.arange(44100) / 44100), 44100)
    silence = tmp_path / "quiet.wav"
    sf.write(silence, np.zeros(44100), 44100)
    requests = []
    for i, path in enumerate([source, tmp_path / "missing.wav", silence]):
        args = ["--audio", str(path), "--outdir", str(tmp_path / str(i)), "--mode", "isolated_vocal"]
        requests.append(json.dumps({"id": str(i), "arguments": args}))
    result = subprocess.run([sys.executable, str(Path(__file__).with_name('cli.py')), '--worker'],
                            input='\n'.join(requests) + '\n', capture_output=True, text=True, timeout=30, check=True)
    ready, first, error, last = map(json.loads, result.stdout.splitlines())
    assert ready == {"type": "ready"}
    assert [reply['id'] for reply in (first, error, last)] == ['0', '1', '2']
    assert [reply['type'] for reply in (first, error, last)] == ['complete', 'error', 'complete']
    assert result.stderr.count('"stage": "complete"') == 2
    assert json.loads(Path(first['analysis_path']).read_text())['notes'][0]['frequency_hz'] == pytest.approx(330, abs=0.1)
    assert not json.loads(Path(last['analysis_path']).read_text())['pitch_contour']


def test_worker_reuses_identical_audio_but_not_edited_stems_or_different_settings(tmp_path, capsys):
    source = tmp_path / 'source.wav'
    renamed = tmp_path / 'renamed.wav'
    sf.write(source, 0.4 * np.sin(2 * np.pi * 220 * np.arange(44100) / 44100), 44100)
    renamed.write_bytes(source.read_bytes())
    cache = OrderedDict()

    def run(index, path=renamed, mode='isolated_vocal', limit=12, reused=False):
        folder = tmp_path / str(index)
        result = analyze_song(str(path), str(folder), mode, limit, cache=cache)
        messages = capsys.readouterr().err
        assert ('"stage": "reuse"' in messages) == reused
        assert ('"stage": "pitch"' in messages) != reused
        assert result['audio_path'] == str(path)
        for field in ('vocal_stem', 'instrumental_stem', 'original_mix_path'):
            assert Path(result[field]).parent == folder and Path(result[field]).is_file()
        return result

    first = run(1, source)
    copy = run(2, reused=True)
    assert copy['pitch_contour'] == first['pitch_contour']
    assert not Path(first['vocal_stem']).samefile(copy['vocal_stem'])
    Path(copy['vocal_stem']).write_bytes(b'changed')
    assert run(3)['notes'] == first['notes']
    run(4, limit=6)
    run(5, mode='center_cancel')
    sf.write(renamed, np.zeros(44100), 44100)
    assert not run(6)['pitch_contour']


def test_demucs_reduction_matches_separate_source_overlap_add():
    torch = pytest.importorskip('torch')
    from vocal_separation.hdemucs import _stem_pair
    sources = ['other', 'vocals', 'drums', 'bass']
    original = torch.zeros(4, 2, 150)
    pair = torch.zeros(2, 2, 150)
    weights = torch.zeros(150)
    for start in (0, 50):
        samples = torch.sin(torch.arange(800).float().view(4, 2, 100) * 0.05 + start)
        window = torch.linspace(0.2, 1, 100)
        original[:, :, start:start+100] += samples * window
        pair[:, :, start:start+100].addcmul_(_stem_pair(samples, sources), window)
        weights[start:start+100] += window
    original = original / weights * 0.2 + 0.03
    pair = pair / weights * 0.2
    torch.testing.assert_close(pair[0] + 0.03, original[1])
    torch.testing.assert_close(pair[1] + 0.09, original[[2, 3, 0]].sum(dim=0))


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