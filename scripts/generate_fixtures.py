import numpy as np
import soundfile as sf
import os

def generate_fixtures(out_dir: str):
    os.makedirs(out_dir, exist_ok=True)
    sr = 44100
    duration = 3.0
    t = np.linspace(0, duration, int(sr * duration), endpoint=False)

    # 1. Pure sine wave: A4 = 440.0 Hz
    f0_a4 = 440.0
    sine_a4 = 0.5 * np.sin(2 * np.pi * f0_a4 * t)
    sf.write(os.path.join(out_dir, "sine_a4_440.wav"), sine_a4, sr)

    # 2. Harmonic vocal-like tone with formants: C4 = 261.63 Hz
    f0_c4 = 261.63
    harmonics = (
        0.6 * np.sin(2 * np.pi * f0_c4 * t) +
        0.3 * np.sin(2 * np.pi * 2 * f0_c4 * t) +
        0.15 * np.sin(2 * np.pi * 3 * f0_c4 * t) +
        0.08 * np.sin(2 * np.pi * 4 * f0_c4 * t)
    )
    sf.write(os.path.join(out_dir, "vocal_c4_261.wav"), harmonics, sr)

    # 3. Vibrato signal: Center E4 = 329.63 Hz, vibrato rate 5.5 Hz, depth 35 cents
    f0_e4 = 329.63
    vib_rate = 5.5
    vib_depth_cents = 35.0
    freq_mod = f0_e4 * (2.0 ** ((vib_depth_cents / 1200.0) * np.sin(2 * np.pi * vib_rate * t)))
    phase = 2 * np.pi * np.cumsum(freq_mod) / sr
    vibrato = 0.5 * np.sin(phase)
    sf.write(os.path.join(out_dir, "vibrato_e4_329.wav"), vibrato, sr)

    # 4. Stepped melody: C4 (261.63 Hz) -> E4 (329.63 Hz) -> G4 (392.00 Hz) -> C5 (523.25 Hz)
    step_dur = 0.75
    melody = []
    notes = [261.63, 329.63, 392.00, 523.25]
    for freq in notes:
        t_step = np.linspace(0, step_dur, int(sr * step_dur), endpoint=False)
        step_sig = 0.5 * np.sin(2 * np.pi * freq * t_step)
        # Apply gentle cosine envelope on/off
        fade = int(0.02 * sr)
        step_sig[:fade] *= np.linspace(0, 1, fade)
        step_sig[-fade:] *= np.linspace(1, 0, fade)
        melody.append(step_sig)
    melody_sig = np.concatenate(melody)
    sf.write(os.path.join(out_dir, "stepped_melody_c_major.wav"), melody_sig, sr)

    # 5. Linear pitch glide: A3 (220 Hz) to A4 (440 Hz) over 2 seconds
    t_glide = np.linspace(0, 2.0, int(sr * 2.0), endpoint=False)
    f_start = 220.0
    f_end = 440.0
    f_glide = np.linspace(f_start, f_end, len(t_glide))
    phase_glide = 2 * np.pi * np.cumsum(f_glide) / sr
    glide_sig = 0.5 * np.sin(phase_glide)
    sf.write(os.path.join(out_dir, "glide_a3_a4.wav"), glide_sig, sr)

    print(f"Generated 5 synthetic audio fixtures in {out_dir}")

if __name__ == "__main__":
    generate_fixtures("shared/fixtures")
