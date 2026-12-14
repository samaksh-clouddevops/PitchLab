from typing import Dict, Any, List

def evaluate_vocal_diagnostics(
    biomarkers: Dict[str, Any],
    pitch_accuracy_percent: float,
    average_cents_error: float
) -> Dict[str, Any]:
    """
    Evaluates acoustic voice biomarkers against pedagogical vocal technique thresholds:
    1. Phonation Quality: Flow (Optimal) vs. Pressed (Strained) vs. Breathy (Weak closure)
    2. Breath Support & Stability: Jitter & Shimmer integrity
    3. Vibrato Health: Natural (5.2 - 6.8 Hz) vs. Tremolo/Bleat (> 7.2 Hz) vs. Wobble (< 4.8 Hz)
    4. Vocal Tract Resonance & Singer's Formant
    5. Identified Flaws & Physical Root Causes
    """
    jitter = biomarkers.get("jitter_local_percent", 0.0)
    shimmer = biomarkers.get("shimmer_local_percent", 0.0)
    hnr = biomarkers.get("hnr_db", 20.0)
    vib_rate = biomarkers.get("vibrato_rate_hz", 0.0)
    vib_extent = biomarkers.get("vibrato_extent_cents", 0.0)
    
    flaws = []
    
    # 1. Evaluate Phonation Mode
    if hnr < 14.0 and jitter < 1.5:
        phonation_mode = "Breathy Phonation"
        phonation_desc = "Excessive unphonated air leakage; incomplete vocal fold adduction."
        flaws.append({
            "code": "BREATHY_PHONATION",
            "severity": "Medium",
            "observation": f"Harmonics-to-Noise Ratio is low ({hnr:.1f} dB).",
            "physical_cause": "Vocal folds are not closing completely along their full length.",
            "recommendation": "Engage gentle vocal cord closure. Try singing with a crisp 'B' or 'D' onset."
        })
    elif jitter > 2.0 or shimmer > 5.0:
        phonation_mode = "Pressed / Strained Phonation"
        phonation_desc = "Excessive medial compression and throat constriction."
        flaws.append({
            "code": "PRESSED_STRAIN",
            "severity": "High",
            "observation": f"Elevated frequency perturbation (Jitter: {jitter:.2f}%, Shimmer: {shimmer:.2f}%).",
            "physical_cause": "Throat muscles and false vocal folds are squeezing the larynx.",
            "recommendation": "Release throat tension. Practice silent yawning to lower larynx."
        })
    else:
        phonation_mode = "Flow Phonation (Balanced)"
        phonation_desc = "Balanced vocal fold adduction with optimal acoustic airflow efficiency."

    # 2. Evaluate Breath Support
    if jitter > 1.2 and jitter <= 2.0:
        breath_support = "Inconsistent / Tremulous"
        flaws.append({
            "code": "UNSTABLE_BREATH_SUPPORT",
            "severity": "Medium",
            "observation": f"Mild frequency jitter detected ({jitter:.2f}%).",
            "physical_cause": "Subglottic air pressure is fluctuating across the phrase.",
            "recommendation": "Engage lower abdominal support and maintain steady outward ribcage expansion."
        })
    elif jitter > 2.0:
        breath_support = "Exhausted / Strained"
    else:
        breath_support = "Stable & Well-Supported"

    # 3. Evaluate Vibrato
    vibrato_status = "Straight Tone"
    if vib_extent >= 20.0:
        if 5.0 <= vib_rate <= 7.0:
            vibrato_status = "Healthy Natural Vibrato"
        elif vib_rate > 7.0:
            vibrato_status = "Tremolo / Bleat (Fast)"
            flaws.append({
                "code": "TREMOLO_VIBRATO",
                "severity": "Medium",
                "observation": f"Vibrato rate is too fast ({vib_rate:.1f} Hz).",
                "physical_cause": "Excess tension in jaw, tongue root, or laryngeal suspensory muscles.",
                "recommendation": "Gently shake or massage your jaw while sustaining the note to release muscular trembling."
            })
        elif vib_rate < 5.0 and vib_rate > 0.0:
            vibrato_status = "Wobble (Slow)"
            flaws.append({
                "code": "WOBBLE_VIBRATO",
                "severity": "Low",
                "observation": f"Vibrato rate is sluggish ({vib_rate:.1f} Hz).",
                "physical_cause": "Slack vocal cords or insufficient subglottic air flow speed.",
                "recommendation": "Increase airflow speed and support with diaphragmatic engagement."
            })

    # 4. Pitch Accuracy & Cent Bias
    if average_cents_error > 25.0:
        flaws.append({
            "code": "HIGH_PITCH_DEVIATION",
            "severity": "High",
            "observation": f"Average pitch deviation is {average_cents_error:.1f} cents off target.",
            "physical_cause": "Pitch targeting inaccuracy or insufficient auditory-motor coordination.",
            "recommendation": "Use slow practice mode and loop individual intervals."
        })

    # Compute overall Technique Score (0 to 100)
    # Deductions based on flaws
    deductions = 0
    for f in flaws:
        if f["severity"] == "High": deductions += 20
        elif f["severity"] == "Medium": deductions += 10
        elif f["severity"] == "Low": deductions += 5
        
    technique_score = max(20, 100 - deductions)

    return {
        "technique_score": technique_score,
        "phonation_mode": phonation_mode,
        "phonation_description": phonation_desc,
        "breath_support": breath_support,
        "vibrato_status": vibrato_status,
        "flaw_count": len(flaws),
        "flaws": flaws,
        "summary": (
            f"Vocal evaluation: {phonation_mode} with {breath_support.lower()} breath support. "
            f"{'Detected ' + str(len(flaws)) + ' areas for technical refinement.' if flaws else 'Clean vocal execution!'}"
        )
    }
