"""Offline vocal separation using torchaudio's pretrained Hybrid Demucs model."""

from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

import numpy as np
import soundfile as sf


def _model_cache_dir() -> Path:
    configured = os.environ.get("PITCHLAB_MODEL_DIR")
    if configured:
        return Path(configured).expanduser() / "torch" / "hub"
    return Path.home() / "Library" / "Application Support" / "PitchLab" / "Models" / "torch" / "hub"


def checkpoint_version():
    checkpoint = _model_cache_dir() / "torchaudio" / "models" / "hdemucs_high_trained.pt"
    if not checkpoint.is_file():
        raise FileNotFoundError(f"Install the local Hybrid Demucs weights at {checkpoint} for mixed songs, "
                                "or choose Isolated vocal for a vocal-only recording.")
    stat = checkpoint.stat()
    return checkpoint, stat.st_mtime_ns, stat.st_size, stat.st_ino


@lru_cache(maxsize=1)
def _load_model(checkpoint: Path, modified_ns: int, size: int, inode: int, device: str):
    """Keep one evaluated model per worker, invalidating it on checkpoint changes."""
    import torch
    import torchaudio

    # get_model() can initiate a download. Load only the installed state dict.
    model = torchaudio.models.hdemucs_high(sources=["drums", "bass", "other", "vocals"])
    model.load_state_dict(torch.load(checkpoint, map_location="cpu", weights_only=True))
    return model.to(device).eval()


def _stem_pair(estimate, sources):
    """Reduce the four model outputs before transferring them back to the CPU."""
    import torch
    vocal = estimate[sources.index("vocals")]
    backing = sum(estimate[sources.index(name)] for name in ("drums", "bass", "other"))
    return torch.stack((vocal, backing))


def separate_with_hdemucs(audio_path: str, vocal_out: str, inst_out: str, segment_seconds: float = 10.0, overlap_seconds: float = 0.5) -> None:
    """Write aligned vocal and accompaniment WAV stems using local model weights."""
    version = checkpoint_version()
    import torch
    import torchaudio

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    model = _load_model(*version, device)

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
    separated = torch.zeros((2, mix.shape[0], total_frames), dtype=torch.float32)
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
            estimate = _stem_pair(model(chunk)[0].float(), model.sources).cpu()
            valid = end - start
            window = torch.ones(valid, dtype=torch.float32)
            ramp = min(overlap_frames, valid // 2)
            if index > 0 and ramp:
                window[:ramp] = torch.linspace(0.0, 1.0, ramp)
            if index < len(starts) - 1 and ramp:
                window[-ramp:] = torch.linspace(1.0, 0.0, ramp)
            separated[:, :, start:end].addcmul_(estimate[:, :, :valid], window)
            weights[start:end] += window
            progress = min(100, int(end * 100 / total_frames))
            print(f"PITCHLAB_PROGRESS|{{\"stage\":\"separation\",\"message\":\"Separating vocals from instruments\",\"percent\":{progress}}}", file=__import__("sys").stderr, flush=True)

    separated /= weights.clamp_min(1e-6)[None, None, :]
    # Each of the three backing sources used to have its mean restored separately.
    separated.mul_(scale)
    separated[0].add_(mean)
    separated[1].add_(3 * mean)
    vocal = np.nan_to_num(separated[0].T.numpy(), copy=False)
    accompaniment = np.nan_to_num(separated[1].T.numpy(), copy=False)
    sf.write(vocal_out, vocal, sample_rate, subtype="PCM_24")
    sf.write(inst_out, accompaniment, sample_rate, subtype="PCM_24")
