import sys
import os
import json
import argparse
import shutil
from collections import OrderedDict
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import soundfile as sf
import numpy as np

# Ensure analysis-engine is in PYTHONPATH
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from audio_import.importer import load_audio, compute_file_hash
from vocal_separation.separator import separate_vocals
from vocal_separation.hdemucs import checkpoint_version
from pitch_analysis.yin import fast_yin
from note_segmentation.segmenter import segment_pitch_to_notes, detect_vocal_techniques
from song_segmentation.structure import segment_song_structure
from pitch_analysis.music_context import estimate_music_context

def report_progress(stage: str, message: str, percent: int | None = None):
    payload = {"stage": stage, "message": message, "percent": percent}
    print("PITCHLAB_PROGRESS|" + json.dumps(payload), file=sys.stderr, flush=True)

_AUDIO_FILES = {"original_mix_path": "original_mix.wav", "vocal_stem": "vocals.wav",
                "instrumental_stem": "instrumental.wav"}


def _versions(folder):
    versions = []
    for name in (*_AUDIO_FILES.values(), "analysis.json"):
        stat = (folder / name).stat()
        versions.append((stat.st_ino, stat.st_size, stat.st_mtime_ns))
    return versions


def _reuse(entry, source, destination):
    # Only copy worker-created files into a fresh import. Never follow paths
    # supplied by a saved JSON document or share mutable files across songs.
    folder, versions = entry
    if any(destination.iterdir()) or versions != _versions(folder):
        return None
    with (folder / "analysis.json").open() as stream:
        result = json.load(stream)
    report_progress("reuse", "Reusing the local analysis of this recording")
    for field, filename in _AUDIO_FILES.items():
        target = destination / filename
        shutil.copyfile(folder / filename, target)
        result[field] = str(target)
    if versions != _versions(folder):
        return None
    result["audio_path"] = os.path.abspath(source)
    with (destination / "analysis.json").open("w") as stream:
        json.dump(result, stream, separators=(",", ":"))
    report_progress("complete", "Your song is ready to practice", 100)
    return result


def analyze_song(audio_path: str, output_dir: str, mode: str = "demucs_local", max_phrase_seconds: float = 12.0,
                 *, cache=None):
    report_progress("prepare", "Opening audio and checking its format")
    file_hash = compute_file_hash(audio_path)
    if cache is None:
        return _decode_song(audio_path, output_dir, mode, max_phrase_seconds, file_hash)

    folder = Path(output_dir).absolute()
    folder.mkdir(parents=True, exist_ok=True)
    checkpoint = checkpoint_version() if mode == "demucs_local" else None
    key = (file_hash, Path(audio_path).suffix.lower(), mode, max_phrase_seconds, checkpoint)
    entry = cache.pop(key, None)
    result = None
    if entry is not None:
        try:
            result = _reuse(entry, audio_path, folder)
        except (OSError, ValueError):
            pass  # A deleted or changed library entry is a cache miss.
    if result is None:
        result = _decode_song(audio_path, output_dir, mode, max_phrase_seconds, file_hash)
    cache[key] = (folder, _versions(folder))
    if len(cache) > 16:
        cache.popitem(last=False)
    return result


def _decode_song(audio_path, output_dir, mode, max_phrase_seconds, file_hash):
    audio, sr = load_audio(audio_path)
    duration = float(len(audio) / sr)
    # AVFoundation does not reliably decode FLAC on all supported macOS versions.
    # Keep an app-playable local copy of the original mix alongside the stems.
    original_mix_path = os.path.join(output_dir, "original_mix.wav")
    os.makedirs(output_dir, exist_ok=True)
    if os.path.realpath(original_mix_path) == os.path.realpath(audio_path):
        raise ValueError("Choose an output directory separate from your source mix.")
    sf.write(original_mix_path, audio, sr, subtype="FLOAT")
    if audio.ndim == 2:
        audio = audio.mean(axis=1)

    # Tempo/key use the original mix, independently of vocal pitch. Join even on
    # errors so no previous job's work survives into the next worker request.
    with ThreadPoolExecutor(max_workers=1) as pool:
        context = pool.submit(estimate_music_context, audio, sr)
        return _analyze_stems(audio_path, output_dir, mode, max_phrase_seconds, original_mix_path,
                              duration, sr, file_hash, context)


def _analyze_stems(audio_path, output_dir, mode, max_phrase_seconds, original_mix_path,
                   duration, sr, file_hash, context):
    # 1. Separation / Isolation
    report_progress("separation", "Separating the vocal from the accompaniment", 0)
    vocal_stem, inst_stem = separate_vocals(original_mix_path, output_dir, mode=mode)
    
    # 2. Continuous Pitch Analysis on Vocal Stem
    report_progress("pitch", "Following the vocal’s continuous pitch")
    vocal_audio, vocal_sr = sf.read(vocal_stem)
    if len(vocal_audio.shape) > 1:
        vocal_audio = np.mean(vocal_audio, axis=1)
        
    times, f0, conf = fast_yin(vocal_audio, vocal_sr, frame_length=max(2048, round(vocal_sr * 0.04)),
                               hop_length=max(1, round(vocal_sr * 0.01)))
    
    # Format pitch contour (downsample for efficient UI rendering if needed)
    # We round to 3 decimals to keep IPC JSON compact and rapid
    pitch_contour = [
        {
            "t": round(float(t), 3),
            "f0": round(float(f), 1),
            "c": round(float(c), 2)
        }
        for t, f, c in zip(times, f0, conf)
        if f > 0
    ]

    # 3. Note Events Extraction
    report_progress("notes", "Finding sung notes and removing unvoiced gaps")
    notes = segment_pitch_to_notes(times, f0, conf)
    technique_markers = detect_vocal_techniques(times, f0, conf)
    # Keep an energy measurement with each event so MIDI export can reject
    # low-level accompaniment and reverb tails that YIN can still track.
    for note in notes:
        start = max(0, int(float(note["start_time"]) * vocal_sr))
        end = min(len(vocal_audio), int(float(note["end_time"]) * vocal_sr))
        segment = vocal_audio[start:end]
        note["average_rms"] = round(float(np.sqrt(np.mean(segment * segment))), 6) if len(segment) else 0.0

    # 4. Song Structure & Practice Phrases
    report_progress("structure", "Grouping the melody into practice phrases")
    phrases = segment_song_structure(duration, notes, max_phrase_seconds)
    report_progress("context", "Estimating scale and tempo")
    music_context = context.result()

    # Determine vocal range
    voiced_f0 = f0[f0 > 0]
    min_hz = float(np.min(voiced_f0)) if len(voiced_f0) > 0 else 0.0
    max_hz = float(np.max(voiced_f0)) if len(voiced_f0) > 0 else 0.0

    result = {
        "status": "success",
        "separation_mode": mode,
        "file_hash": file_hash,
        "audio_path": os.path.abspath(audio_path),
        "original_mix_path": os.path.abspath(original_mix_path),
        "vocal_stem": os.path.abspath(vocal_stem),
        "instrumental_stem": os.path.abspath(inst_stem),
        "duration": round(duration, 3),
        "sample_rate": sr,
        **music_context,
        "vocal_range": {
            "min_hz": round(min_hz, 1),
            "max_hz": round(max_hz, 1)
        },
        "note_count": len(notes),
        "phrase_count": len(phrases),
        "notes": notes,
        "technique_markers": technique_markers,
        "phrases": phrases,
        "pitch_contour": pitch_contour
    }

    out_json = os.path.join(output_dir, "analysis.json")
    with open(out_json, "w") as f:
        json.dump(result, f, separators=(",", ":"))

    report_progress("complete", "Your song is ready to practice", 100)
    return result

def _parser():
    parser = argparse.ArgumentParser(description="PitchLab Audio Analysis Engine")
    parser.add_argument("--audio", required=True, help="Path to input audio file")
    parser.add_argument("--outdir", required=True, help="Output directory for stems and JSON")
    parser.add_argument("--max-phrase-seconds", type=float, default=12.0)
    parser.add_argument("--mode", default="demucs_local", choices=["isolated_vocal", "center_cancel", "demucs_local"])
    return parser


def _run(args, cache=None):
    analyze_song(args.audio, args.outdir, args.mode, args.max_phrase_seconds, cache=cache)
    return {"type": "complete", "analysis_path": os.path.abspath(os.path.join(args.outdir, "analysis.json"))}


def serve():
    """One import at a time. Only control messages travel through the pipes."""
    parser = _parser()
    cache = OrderedDict()
    print(json.dumps({"type": "ready"}), flush=True)
    for line in sys.stdin:
        request_id = None
        try:
            request = json.loads(line)
            request_id = request["id"]
            arguments = request["arguments"]
            if not isinstance(arguments, list) or not all(isinstance(arg, str) for arg in arguments):
                raise ValueError("Expected a list of analysis arguments")
            reply = _run(parser.parse_args(arguments), cache)
        except SystemExit:
            reply = {"type": "error", "message": "Invalid analysis arguments"}
        except Exception as exc:
            reply = {"type": "error", "message": str(exc)}
        print(json.dumps({"id": request_id, **reply}), flush=True)


def main():
    if sys.argv[1:] == ["--worker"]:
        serve()
        return
    args = _parser().parse_args()

    try:
        print(json.dumps(_run(args)))
    except Exception as e:
        print(json.dumps({"type": "error", "message": str(e)}), file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__":
    main()
