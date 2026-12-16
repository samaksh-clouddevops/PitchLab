"""Local multilingual Whisper transcription with LRC line timestamps."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

import numpy as np
import soundfile as sf


def _stamp(seconds: float) -> str:
    centiseconds = max(0, round(seconds * 100))
    minutes, remainder = divmod(centiseconds, 6000)
    whole_seconds, fraction = divmod(remainder, 100)
    return f"[{minutes:02d}:{whole_seconds:02d}.{fraction:02d}]"


def _compress_repeated_phrase(text: str) -> str:
    tokens = text.split()
    normalized = [re.sub(r"[^\w']", "", token.lower()) for token in tokens]
    output: list[str] = []
    index = 0
    collapsed_prefixes: set[str] = set()
    while index < len(tokens):
        compressed = False
        max_width = min(8, (len(tokens) - index) // 4)
        for width in range(1, max_width + 1):
            phrase = normalized[index:index + width]
            if not all(phrase):
                continue
            repetitions = 1
            while normalized[index + repetitions * width:index + (repetitions + 1) * width] == phrase:
                repetitions += 1
            if repetitions >= 4:
                output.extend(tokens[index:index + width])
                collapsed_prefixes.add(phrase[0])
                index += repetitions * width
                compressed = True
                break
        if not compressed:
            # Whisper can stop a repeated hallucination on a partial chorus
            # (for example, "My world, my"). Drop that dangling prefix.
            if index == len(tokens) - 1 and normalized[index] in collapsed_prefixes:
                break
            output.append(tokens[index])
            index += 1
    return " ".join(output)


def _timed_lines(segments: list[dict]) -> list[str]:
    lines: list[str] = []
    for segment in segments:
        text = _compress_repeated_phrase(str(segment.get("text", "")).strip())
        start = float(segment.get("start", 0.0))
        end = float(segment.get("end", start))
        if not text or not (start >= 0 and end >= start):
            continue
        lines.append(_stamp(start) + " " + text)
    return lines


def _align_supplied_lyrics(lyrics_text: str, segments: list[dict], duration: float) -> list[str]:
    """Keep supplied lyrics verbatim and distribute their lines over Whisper speech timing."""
    lyric_lines = [line.strip() for line in lyrics_text.splitlines() if line.strip()]
    if not lyric_lines:
        return []
    if not segments:
        return [
            _stamp(duration * index / max(1, len(lyric_lines))) + " " + line
            for index, line in enumerate(lyric_lines)
        ]

    segment_words = [max(1, len(re.findall(r"\w+", str(segment.get("text", ""))))) for segment in segments]
    lyric_words = [max(1, len(re.findall(r"\w+", line))) for line in lyric_lines]
    total_lyric_words = sum(lyric_words)
    total_segment_words = sum(segment_words)
    cumulative_lyric_words = 0
    lines: list[str] = []
    segment_offset = 0
    segment_start = 0
    for line, word_count in zip(lyric_lines, lyric_words):
        target = (cumulative_lyric_words + word_count / 2) / total_lyric_words * total_segment_words
        while segment_start < len(segments) - 1 and segment_offset + segment_words[segment_start] < target:
            segment_offset += segment_words[segment_start]
            segment_start += 1
        raw_start = float(segments[segment_start].get("start", 0.0))
        raw_end = float(segments[segment_start].get("end", raw_start))
        local_fraction = min(1.0, max(0.0, (target - segment_offset) / segment_words[segment_start]))
        time = raw_start + (raw_end - raw_start) * local_fraction
        lines.append(_stamp(time) + " " + line)
        cumulative_lyric_words += word_count

    # Online lyric providers often differ in punctuation and repeated chorus
    # spelling. Keep their text unchanged; monotonic timing is the useful signal.
    return lines


def _leading_vocal_onset(audio_path: str) -> float:
    audio, sample_rate = sf.read(audio_path, dtype="float32", always_2d=True)
    mono = audio.mean(axis=1)
    frame = max(1, int(sample_rate * 0.02))
    hop = max(1, int(sample_rate * 0.01))
    rms = np.asarray([
        np.sqrt(np.mean(mono[start:start + frame] ** 2))
        for start in range(0, max(1, len(mono) - frame + 1), hop)
    ])
    if not len(rms) or float(np.max(rms)) < 1e-4:
        return 0.0
    threshold = max(0.002, float(np.percentile(rms, 95)) * 0.02)
    active = rms >= threshold
    stable = np.convolve(active.astype(np.int8), np.ones(3, dtype=np.int8), mode="valid") >= 3
    first = np.flatnonzero(stable)
    return float(first[0] * hop / sample_rate) if len(first) else 0.0


def transcribe(audio_path: str, output_path: str, model_path: str | None = None, lyrics_input: str | None = None) -> dict:
    cache = Path.home() / ".cache" / "whisper"
    model_source = Path(model_path or "large-v3").expanduser()
    if not model_source.is_file() and model_source.parent == Path("."):
        model_source = cache / model_source.with_suffix(".pt")
    if not model_source.is_file():
        raise FileNotFoundError(f"Install the local Whisper checkpoint at {model_source} before transcribing.")
    import torch
    import whisper
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    model = whisper.load_model(str(model_source.resolve()), device=device)
    result = model.transcribe(
        audio_path,
        # For supplied lyrics, transcribe in the original language to estimate
        # syllable/word density for timing only. Never replace those words.
        # Use translation only when no trusted lyric text was supplied.
        task="transcribe" if lyrics_input else "translate",
        language=None,
        word_timestamps=False,
        condition_on_previous_text=False,
        no_speech_threshold=0.5,
        logprob_threshold=-0.7,
        compression_ratio_threshold=2.2,
        temperature=0.0,
        fp16=False,
        verbose=False,
    )
    segments = result.get("segments", [])
    if segments:
        first_segment_start = float(segments[0].get("start", 0.0))
        vocal_onset = _leading_vocal_onset(audio_path)
        # Keep translation aligned at segment granularity; Whisper's translated
        # word-level alignment is less reliable than segment boundaries.
        if 0.08 < vocal_onset - first_segment_start <= 2.0:
            segments[0]["start"] = vocal_onset
    if lyrics_input:
        supplied_lyrics = Path(lyrics_input).read_text(encoding="utf-8")
        audio, sample_rate = sf.read(audio_path, dtype="float32", always_2d=True)
        lines = _align_supplied_lyrics(supplied_lyrics, segments, len(audio) / sample_rate)
    else:
        lines = _timed_lines(segments)
    if not lines:
        raise RuntimeError("The local model could not find clear lyric words in this vocal track.")
    output = Path(output_path)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return {"status": "success", "source_language": result.get("language"), "output_language": "supplied" if lyrics_input else "en", "line_count": len(lines), "output": str(output)}


def main() -> None:
    parser = argparse.ArgumentParser(description="Transcribe and sync lyrics locally")
    parser.add_argument("--audio", required=True, help="Local vocal stem audio path")
    parser.add_argument("--output", required=True, help="Output LRC path")
    parser.add_argument("--model", help="Whisper model name or local checkpoint path (defaults to large-v3)")
    parser.add_argument("--lyrics-input", help="Optional online/plain lyrics file. Preserve its words and attach Whisper timing.")
    args = parser.parse_args()
    try:
        print(json.dumps(transcribe(args.audio, args.output, args.model, args.lyrics_input), ensure_ascii=False))
    except Exception as exc:
        print(json.dumps({"status": "error", "message": str(exc)}, ensure_ascii=False), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
