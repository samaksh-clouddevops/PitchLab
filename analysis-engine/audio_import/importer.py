import os
import hashlib
import subprocess
import tempfile
import soundfile as sf
import numpy as np

SUPPORTED_FORMATS = {".mp3", ".wav", ".flac", ".m4a", ".aac", ".aiff", ".aif", ".caf", ".ogg"}

def compute_file_hash(filepath: str) -> str:
    """Compute SHA256 hash of an audio file to prevent duplicate processing."""
    hasher = hashlib.sha256()
    with open(filepath, "rb") as f:
        while chunk := f.read(65536):
            hasher.update(chunk)
    return hasher.hexdigest()

def load_audio(filepath: str):
    """Decode at the original rate, gain and channel layout for playback."""
    ext = os.path.splitext(filepath)[1].lower()
    if ext not in SUPPORTED_FORMATS:
        raise ValueError(f"Unsupported format {ext}. Supported: {SUPPORTED_FORMATS}")
        
    try:
        data, sr = sf.read(filepath, dtype="float32")
    except RuntimeError as exc:
        # libsndfile lacks AAC support. Use macOS Core Audio, not a network
        # converter or an optional third-party executable.
        if not os.path.isfile("/usr/bin/afconvert"):
            raise ValueError(f"Cannot decode {ext} locally. Convert it to WAV or FLAC.") from exc
        with tempfile.TemporaryDirectory() as temp:
            wav = os.path.join(temp, "decoded.wav")
            result = subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEF32",
                                     os.path.abspath(filepath), wav], capture_output=True)
            if result.returncode:
                raise ValueError(f"Core Audio could not decode {ext}. Try an unprotected WAV or FLAC file.") from exc
            data, sr = sf.read(wav, dtype="float32")
    if not data.size or not np.isfinite(data).all():
        raise ValueError("Audio is empty or contains invalid samples.")
    if data.ndim == 2 and data.shape[1] > 2:
        raise ValueError("Choose a mono or stereo mix for vocal separation.")
    return data, sr
