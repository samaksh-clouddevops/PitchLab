import os
import shutil
import numpy as np
import soundfile as sf

def separate_vocals(
    audio_path: str,
    output_dir: str,
    mode: str = "demucs_local"
):
    """
    Separates vocal and instrumental stems.
    Modes:
      - 'isolated_vocal': Assumes input is already an isolated vocal track.
      - 'center_cancel': DSP vocal extraction using mid-side phase cancellation.
      - 'demucs_local': Advanced neural separation (when model weights available).
    """
    os.makedirs(output_dir, exist_ok=True)
    vocal_out = os.path.join(output_dir, "vocals.wav")
    inst_out = os.path.join(output_dir, "instrumental.wav")

    if mode == "demucs_local":
        from vocal_separation.hdemucs import separate_with_hdemucs
        separate_with_hdemucs(audio_path, vocal_out, inst_out)
        return vocal_out, inst_out

    if mode == "isolated_vocal":
        # Direct pass-through for 100% natural timbre & zero phase distortion
        shutil.copy2(audio_path, vocal_out)
        # Create silent/empty instrumental track
        data, sr = sf.read(audio_path)
        silent = np.zeros_like(data)
        sf.write(inst_out, silent, sr)
        return vocal_out, inst_out

    # DSP Vocal/Instrumental isolation for mixed stereo
    data, sr = sf.read(audio_path)
    if len(data.shape) > 1 and data.shape[1] == 2:
        left = data[:, 0]
        right = data[:, 1]
        # Mid (vocal center) and Side (stereo accompaniment)
        mid = 0.5 * (left + right)
        side = 0.5 * (left - right)
        sf.write(vocal_out, mid, sr)
        sf.write(inst_out, side, sr)
    else:
        # Mono fallback
        sf.write(vocal_out, data, sr)
        sf.write(inst_out, np.zeros_like(data), sr)

    return vocal_out, inst_out
