"""Offline practice stems. Never modify the source or pitch-shift the full mix."""

import argparse
import json
from pathlib import Path
import sys

import numpy as np
import soundfile as sf


def shift_voice(samples, sr, ratio):
    # Praat's pitch-synchronous overlap-add moves whole glottal cycles, not
    # the spectral envelope. Only the pitch tier changes, not the duration tier.
    try:
        import parselmouth
        from parselmouth.praat import call
    except ImportError as exc:
        raise ValueError("Install praat-parselmouth in the selected Python environment or use the original key.") from exc

    mono = samples.mean(axis=1) if samples.ndim == 2 else samples
    sound = parselmouth.Sound(mono, sampling_frequency=sr)
    manipulation = call(sound, "To Manipulation", 0.01, 60, 1100)
    pitch = call(manipulation, "Extract pitch tier")
    if not call(pitch, "Get number of points"):
        raise ValueError("No voiced pitch found for key shifting. Try the original key or a clearer vocal.")
    call(pitch, "Multiply frequencies", 0, sound.duration, ratio)
    call([pitch, manipulation], "Replace pitch tier")
    result = call(manipulation, "Get resynthesis (overlap-add)").values[0]
    if len(result) != len(mono) or not np.isfinite(result).all():
        raise ValueError("Could not preserve the vocal timeline. Try the original key.")
    return result


def shift_backing(source, output, ratio):
    """Streaming phase vocoder for polyphonic audio, using one shared frame clock."""
    size = 2048 if source.samplerate <= 48000 else 4096
    half, hop = size // 2, size // 4
    window = np.hanning(size)
    omega = 2 * np.pi * np.fft.rfftfreq(size)
    # Interpolate the pitch-shifted grains on the original sample clock. The
    # oversampled inverse FFT avoids coarse interpolation at high frequencies.
    radius = int(half / ratio)
    offsets = np.arange(-radius, radius + 1)
    positions = (half + offsets * ratio) * 2
    grid = np.arange(size * 2)
    weights = np.interp(positions, grid, np.repeat(window, 2))
    high = omega * ratio >= np.pi
    previous = None
    correction = np.zeros((source.channels, len(omega)))
    frame = np.zeros((source.channels, size))
    frame[:, half:] = source.read(half, always_2d=True, fill_value=0).T
    pending = np.zeros((len(offsets), source.channels))
    norm = np.zeros(len(offsets))
    for center in range(0, len(source) + radius, hop):
        spectrum = np.fft.rfft(frame * window)
        phase = np.angle(spectrum)
        if previous is not None:
            expected = omega * hop
            residual = (phase - previous - expected + np.pi) % (2 * np.pi) - np.pi
            correction += (ratio - 1) * (expected + residual)
        previous = phase
        # Rotate around the frame center, where the grain keeps its timestamp.
        spectrum[:, high] = 0
        grains = 2 * np.fft.irfft(spectrum * np.exp(1j * correction), n=2 * size)
        for channel, grain in enumerate(grains):
            pending[:, channel] += np.interp(positions, grid, grain) * weights
        norm += weights ** 2
        start = center - radius
        left, right = max(0, -start), min(hop, len(source) - start)
        if right > left:
            output.write(pending[left:right] / norm[left:right, None])
        pending[:-hop], norm[:-hop] = pending[hop:], norm[hop:]
        pending[-hop:] = 0
        norm[-hop:] = 0
        frame[:, :-hop] = frame[:, hop:]
        frame[:, -hop:] = source.read(hop, always_2d=True, fill_value=0).T


def render(vocal, backing, folder, steps, preview=None):
    if not -4 <= steps <= 4:
        raise ValueError("Practice key must be within four semitones of the original.")
    if steps == 0:
        return vocal, backing
    ratio = 2 ** (steps / 12)
    # A new, private render directory avoids collisions and partial cache hits.
    folder.mkdir(mode=0o700, exist_ok=False)
    voice_path = folder / "voice.wav"
    with sf.SoundFile(vocal) as source:
        sr = source.samplerate
        if preview is None:
            samples = source.read()
        else:
            start, end = preview
            first, last = round(start * sr), min(len(source), round(end * sr))
            if not 0 <= first < last:
                raise ValueError("Invalid preview range.")
            pad = min(first, sr // 4)
            source.seek(first - pad)
            samples = source.read(last - first + pad + sr // 4)
    voice = shift_voice(samples, sr, ratio)
    if preview is not None:
        voice = voice[pad:pad + last - first]
    sf.write(voice_path, voice, sr, subtype="FLOAT")
    if preview is not None or backing is None:
        return voice_path, backing
    music_path = folder / "backing.wav"
    with sf.SoundFile(backing) as source, sf.SoundFile(
        music_path, "x", source.samplerate, source.channels, subtype="FLOAT"
    ) as output:
        shift_backing(source, output, ratio)
        if output.tell() != len(source):
            raise ValueError("Backing duration changed. Try the original key.")
    return voice_path, music_path


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--vocal", type=Path, required=True)
    parser.add_argument("--backing", type=Path)
    parser.add_argument("--folder", type=Path, required=True)
    parser.add_argument("--steps", type=int, required=True)
    parser.add_argument("--preview", type=float, nargs=2)
    try:
        render(**vars(parser.parse_args()))
        print(json.dumps({"status": "success"}))
    except Exception as exc:
        print(json.dumps({"error": str(exc)}), file=sys.stderr)
        sys.exit(1)