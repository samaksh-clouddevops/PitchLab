"""Offline vocal separation using torchaudio's pretrained Hybrid Demucs model."""

from __future__ import annotations

import os
from pathlib import Path

import numpy as np
import soundfile as sf


def _model_cache_dir() -> Path:
    configured = os.environ.get("PITCHLAB_MODEL_DIR")
    if configured:
        return Path(configured).expanduser() / "torch" / "hub"
    return Path.home() / "Library" / "Application Support" / "PitchLab" / "Models" / "torch" / "hub"


def separate_with_hdemucs(audio_path: str, vocal_out: str, inst_out: str, segment_seconds: float = 10.0, overlap_seconds: float = 0.5) -> None:
    """Write aligned vocal and accompaniment WAV stems using local model weights."""
    checkpoint = _model_cache_dir() / "torchaudio" / "models" / "hdemucs_high_trained.pt"
    if not checkpoint.is_file():
        raise FileNotFoundError(f"Install the local Hybrid Demucs weights at {checkpoint} for mixed songs, "
                                "or choose Isolated vocal for a vocal-only recording.")
    import torch
    import torchaudio

    # get_model() can initiate a download. Load only the installed state dict.
    model = torchaudio.models.hdemucs_high(sources=["drums", "bass", "other", "vocals"])
    model.load_state_dict(torch.load(checkpoint, map_location="cpu", weights_only=True))
    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    model = model.to(device).eval()

    samples, sample_rate = sf.read(audio_path, dtype="float32", always_2d=True)
    if samples.shape[1] == 1:
        samples = np.repeat(samples, 2, axis=1)
    mix = torch.from_numpy(samples.T.copy())
    model_rate = torchaudio.pipelines.HDEMUCS_HIGH_MUSDB_PLUS.sample_rate
    if sample_rate != model_rate:
        mix = torchaudio.functional.resample(mix, sample_rate, model_rate)
        sample_rate = model_rate

    reference = mix.mean(dim=0)
    mean = reference.mean()
    scale = reference.std().clamp_min(1e-6)
    normalized = (mix - mean) / scale

    total_frames = normalized.shape[-1]
    chunk_frames = int(segment_seconds * sample_rate)
    overlap_frames = int(overlap_seconds * sample_rate)
    stride = max(1, chunk_frames - 2 * overlap_frames)
    separated = torch.zeros((len(model.sources), mix.shape[0], total_frames), dtype=torch.float32)
    weights = torch.zeros(total_frames, dtype=torch.float32)

    if total_frames <= chunk_frames:
        starts = [0]
    else:
        starts = list(range(0, total_frames - chunk_frames + 1, stride))
        last_start = total_frames - chunk_frames
        if starts[-1] != last_start:
            starts.append(last_start)
    with torch.inference_mode():
        for index, start in enumerate(starts):
            end = min(total_frames, start + chunk_frames)
            chunk = normalized[:, start:end].unsqueeze(0).to(device)
            estimate = model(chunk)[0].float().cpu()
            valid = end - start
            window = torch.ones(valid, dtype=torch.float32)
            ramp = min(overlap_frames, valid // 2)
            if index > 0 and ramp:
                window[:ramp] = torch.linspace(0.0, 1.0, ramp)
            if index < len(starts) - 1 and ramp:
                window[-ramp:] = torch.linspace(1.0, 0.0, ramp)
            separated[:, :, start:end] += estimate[:, :, :valid] * window
            weights[start:end] += window
            progress = min(100, int(end * 100 / total_frames))
            print(f"PITCHLAB_PROGRESS|{{\"stage\":\"separation\",\"message\":\"Separating vocals from instruments\",\"percent\":{progress}}}", file=__import__("sys").stderr, flush=True)

    separated /= weights.clamp_min(1e-6)[None, None, :]
    separated = separated * scale + mean
    source_index = {name: index for index, name in enumerate(model.sources)}
    vocal = separated[source_index["vocals"]].T.numpy()
    accompaniment = separated[[source_index[name] for name in ("drums", "bass", "other")]].sum(dim=0).T.numpy()
    vocal = np.nan_to_num(vocal)
    accompaniment = np.nan_to_num(accompaniment)
    sf.write(vocal_out, vocal, sample_rate, subtype="PCM_24")
    sf.write(inst_out, accompaniment, sample_rate, subtype="PCM_24")
