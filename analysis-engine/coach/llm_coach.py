import json
from typing import Dict, Any

def generate_coaching_critique_deterministic(
    diagnostics: Dict[str, Any],
    pitch_accuracy: float,
    avg_cents_error: float
) -> Dict[str, Any]:
    """
    Expert pedagogical coach response generator.
    Translates DSP and diagnostic findings into conversational, encouraging,
    and anatomically accurate singing advice with tailored vocal exercises.
    """
    score = diagnostics.get("technique_score", 80)
    flaws = diagnostics.get("flaws", [])
    phonation = diagnostics.get("phonation_mode", "Flow Phonation")
    breath = diagnostics.get("breath_support", "Stable")
    
    # 1. Empathetic Coaching Summary
    if not flaws and pitch_accuracy >= 90.0:
        headline = "Superb Vocal Delivery!"
        encouragement = "Your pitch is locked in, your vocal cords are adducting smoothly, and your breath support is rock solid."
    elif "Pressed" in phonation:
        headline = "Let Go of Throat Tension"
        encouragement = "You're committing strong energy to the notes, but your throat and false vocal cords are constricting the sound."
    elif "Breathy" in phonation:
        headline = "Build Cord Closure & Core Breath"
        encouragement = "Your tone is gentle and sweet, but air is leaking through the vocal folds, reducing projection and stability."
    else:
        headline = "Good Practice Effort — Target Accuracy"
        encouragement = f"Your vocal tone is healthy, but pitch accuracy ({pitch_accuracy:.0f}%) needs tighter centering."

    # 2. Targeted Vocal Exercises
    exercises = []
    
    if any(f["code"] == "PRESSED_STRAIN" for f in flaws):
        exercises.append({
            "name": "Silent Yawn & Sigh",
            "category": "Laryngeal Relaxation",
            "duration_minutes": 2,
            "instructions": "Inhale gently like initiating a quiet yawn to drop your larynx. Sigh out gently on an /ah/ without forcing volume.",
            "target_benefit": "Releases throat constriction and resets the larynx to a neutral, strain-free position."
        })
        exercises.append({
            "name": "Lip Trills (Brrr) 1-3-5-3-1 Arpeggio",
            "category": "Subglottic Pressure Balance",
            "duration_minutes": 3,
            "instructions": "Trill your lips loosely while vocalizing through the phrase. Let your cheeks puff out slightly.",
            "target_benefit": "Equalizes breath pressure above and below the vocal cords, preventing throat clenching."
        })
    elif any(f["code"] == "BREATHY_PHONATION" for f in flaws):
        exercises.append({
            "name": "Crisp 'Buh' Staccato Onsets",
            "category": "Glottal Adduction",
            "duration_minutes": 2,
            "instructions": "Sing quick, gentle 'Buh-Buh-Buh' pulses on a single pitch. Feel the cords touch cleanly without slamming.",
            "target_benefit": "Teaches full vocal fold closure to eliminate airy tone and improve projection."
        })
    elif any(f["code"] == "TREMOLO_VIBRATO" for f in flaws):
        exercises.append({
            "name": "Jaw Drop & Tongue Slack Glides",
            "category": "Jaw Tension Release",
            "duration_minutes": 3,
            "instructions": "Place a finger on your chin to ensure the jaw doesn't tremble. Sing steady siren glides on /yah/.",
            "target_benefit": "Decouples jaw shaking from the natural acoustic oscillation of the vocal folds."
        })
    else:
        exercises.append({
            "name": "5-Tone Step Practice",
            "category": "Intonation Precision",
            "duration_minutes": 2,
            "instructions": "Sing 1-2-3-4-5-4-3-2-1 slowly on /noo/, landing dead center on each pitch target.",
            "target_benefit": "Refines auditory feedback and muscle memory for interval targeting."
        })

    return {
        "status": "success",
        "headline": headline,
        "coach_message": encouragement,
        "technique_score": score,
        "pitch_accuracy_percent": round(pitch_accuracy, 1),
        "avg_cents_error": round(avg_cents_error, 1),
        "phonation_mode": phonation,
        "breath_support": breath,
        "key_diagnoses": [f["observation"] + " " + f["physical_cause"] for f in flaws],
        "prescribed_exercises": exercises
    }
