import os
import sys
import json
import argparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from technique.dsp_extractor import extract_vocal_biomarkers
from technique.diagnostic_matrix import evaluate_vocal_diagnostics
from coach.llm_coach import generate_coaching_critique_deterministic

def analyze_vocal_take(audio_path: str, pitch_accuracy: float = 90.0, avg_cents_error: float = 12.0) -> dict:
    # 1. Extract DSP Voice Science Biomarkers
    biomarkers = extract_vocal_biomarkers(audio_path)
    
    # 2. Run Pedagogical Diagnostic Matrix
    diagnostics = evaluate_vocal_diagnostics(biomarkers, pitch_accuracy, avg_cents_error)
    
    # 3. Generate Local AI Vocal Coach Advice & Prescribed Exercises
    critique = generate_coaching_critique_deterministic(diagnostics, pitch_accuracy, avg_cents_error)
    
    return {
        "audio_path": os.path.abspath(audio_path),
        "biomarkers": biomarkers,
        "diagnostics": diagnostics,
        "coaching": critique
    }

def main():
    parser = argparse.ArgumentParser(description="PitchLab Local Voice Science & AI Coach CLI")
    parser.add_argument("--audio", required=True, help="Path to vocal take audio file")
    parser.add_argument("--pitch_acc", type=float, default=90.0, help="Pitch accuracy percentage")
    parser.add_argument("--cents_err", type=float, default=12.0, help="Average cents error")
    args = parser.parse_args()

    try:
        report = analyze_vocal_take(args.audio, args.pitch_acc, args.cents_err)
        print(json.dumps(report))
    except Exception as e:
        print(json.dumps({"error": str(e)}), file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__":
    main()
