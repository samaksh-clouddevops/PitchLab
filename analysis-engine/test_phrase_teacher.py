import json
from unittest.mock import patch

import pytest

from phrase_teacher import _lesson_prompt, generate_lesson


EVIDENCE = {
    "phrase_number": 1,
    "duration_seconds": 2.1,
    "notes": [{"name": "G#3", "start_seconds": 0.0, "duration_seconds": 0.7}],
    "vocal_markers": [],
}


def test_prompt_limits_coaching_to_supplied_evidence():
    prompt = _lesson_prompt(EVIDENCE)
    assert "Do not infer anatomy" in prompt
    assert "measured note movement" in prompt
    assert "G#3" in prompt


def test_generated_lesson_is_local_and_has_required_fields():
    completion = {
        "overview": "The phrase holds G#3 for 0.7 seconds.",
        "listen_for": "Listen for the sustained G#3.",
        "practice_step": "Hum G#3 and hold it for 0.7 seconds.",
        "evidence_note": "Based on detected note timing.",
    }
    with patch("phrase_teacher.ensure_ollama"), patch("phrase_teacher._available_model", return_value="llama3.2:3b"), patch(
        "phrase_teacher._request", return_value={"response": json.dumps(completion)}
    ):
        lesson = generate_lesson(EVIDENCE)
    assert lesson["local_only"] is True
    assert lesson["model"] == "llama3.2:3b"
    assert lesson["practice_step"] == completion["practice_step"]


@pytest.mark.parametrize("claim", [
    "You use your soft palate here.", "Wrong register.", "Use head voice.",
    "Your vowel is too wide.", "Open your mouth more.", "Relax your jaw.",
])
def test_unsupported_anatomy_claim_is_rejected(claim):
    completion = {
        "overview": claim,
        "listen_for": "Listen carefully.",
        "practice_step": "Sing the note.",
        "evidence_note": "This is certain.",
    }
    with patch("phrase_teacher.ensure_ollama"), patch("phrase_teacher._available_model", return_value="llama3.2:3b"), patch(
        "phrase_teacher._request", return_value={"response": json.dumps(completion)}
    ), pytest.raises(RuntimeError, match="unsupported vocal-technique claim"):
        generate_lesson(EVIDENCE)
