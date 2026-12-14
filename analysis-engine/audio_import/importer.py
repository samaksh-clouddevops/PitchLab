import os
import hashlib
import soundfile as sf
import numpy as np

SUPPORTED_FORMATS = {".mp3", ".wav", ".flac", ".m4a", ".aac", ".aiff"}

def compute_file_hash(filepath: str) -> str:
    """Compute SHA256 hash of an audio file to prevent duplicate processing."""
    hasher = hashlib.sha256()
    with open(filepath, "rb") as f:
        while chunk := f.read(65536):
            hasher.update(chunk)
    return hasher.hexdigest()

def load_audio(filepath: str, target_sr: int = 44100):
    """
    Load any audio file into mono floating point array normalized to [-1.0, 1.0].
    """
    ext = os.path.splitext(filepath)[1].lower()
    if ext not in SUPPORTED_FORMATS:
        raise ValueError(f"Unsupported format {ext}. Supported: {SUPPORTED_FORMATS}")
        
    data, sr = sf.read(filepath)
    # Downmix to mono if stereo
    if len(data.shape) > 1:
        data = np.mean(data, axis=1)
        
    data = data.astype(np.float32)
    max_val = np.max(np.abs(data))
    if max_val > 0:
        data /= max_val
        
    return data, sr
