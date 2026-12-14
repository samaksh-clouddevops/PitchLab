import json
from technique.diagnostic_matrix import evaluate_vocal_diagnostics

def test_diagnostic_matrix():
    # 1. Clean balanced take
    clean_bio = {
        "jitter_local_percent": 0.35,
        "shimmer_local_percent": 1.8,
        "hnr_db": 24.5,
        "vibrato_rate_hz": 5.8,
        "vibrato_extent_cents": 35.0
    }
    diag_clean = evaluate_vocal_diagnostics(clean_bio, pitch_accuracy_percent=95.0, average_cents_error=6.2)
    assert diag_clean["technique_score"] == 100
    assert diag_clean["phonation_mode"] == "Flow Phonation (Balanced)"
    assert diag_clean["vibrato_status"] == "Healthy Natural Vibrato"

    # 2. Strained take
    strained_bio = {
        "jitter_local_percent": 2.4,
        "shimmer_local_percent": 6.2,
        "hnr_db": 16.0,
        "vibrato_rate_hz": 7.8,
        "vibrato_extent_cents": 42.0
    }
    diag_strained = evaluate_vocal_diagnostics(strained_bio, pitch_accuracy_percent=78.0, average_cents_error=32.0)
    assert diag_strained["technique_score"] < 80
    assert "Pressed" in diag_strained["phonation_mode"]
    assert "Tremolo" in diag_strained["vibrato_status"]
    assert any(f["code"] == "PRESSED_STRAIN" for f in diag_strained["flaws"])

    print("Diagnostic Matrix Tests Passed!")
    print("\nStrained Take Diagnosis Output:")
    print(json.dumps(diag_strained, indent=2))

if __name__ == "__main__":
    test_diagnostic_matrix()
