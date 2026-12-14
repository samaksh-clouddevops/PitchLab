import json
from technique.dsp_extractor import extract_vocal_biomarkers

def test_dsp_extractor():
    # Test on synthetic vibrato file (generated in scripts/generate_fixtures.py)
    # Target: E4 = 329.63 Hz, rate = 5.5 Hz, depth = 35 cents
    vib_file = "shared/fixtures/vibrato_e4_329.wav"
    res = extract_vocal_biomarkers(vib_file)
    print("Vibrato Fixture Results:")
    print(json.dumps(res, indent=2))
    
    assert res["duration"] == 3.0
    assert abs(res["median_f0"] - 329.63) < 2.0, f"Expected ~329.63 Hz, got {res['median_f0']}"
    assert abs(res["vibrato_rate_hz"] - 5.5) < 0.6, f"Expected ~5.5 Hz vibrato rate, got {res['vibrato_rate_hz']}"
    assert abs(res["vibrato_extent_cents"] - 35.0) < 6.0, f"Expected ~35 cents extent, got {res['vibrato_extent_cents']}"
    
    # Test on harmonic C4 file
    c4_file = "shared/fixtures/vocal_c4_261.wav"
    res_c4 = extract_vocal_biomarkers(c4_file)
    print("\nHarmonic C4 Fixture Results:")
    print(json.dumps(res_c4, indent=2))
    assert abs(res_c4["median_f0"] - 261.63) < 2.0
    assert res_c4["hnr_db"] > 15.0, f"Expected high HNR for clean synthetic harmonic tone, got {res_c4['hnr_db']}"
    
    print("\nAll DSP Voice Science extractor tests passed successfully!")

if __name__ == "__main__":
    test_dsp_extractor()
