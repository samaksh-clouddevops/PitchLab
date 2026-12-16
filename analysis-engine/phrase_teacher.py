"""Grounded local phrase coach backed by an on-device Ollama model."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from typing import Any

MODEL = os.environ.get("PITCHLAB_TEACHER_MODEL", "qwen3.5:4b")
OLLAMA_URL = "http://127.0.0.1:11434"


def _request(url: str, payload: dict[str, Any] | None = None, timeout: float = 3) -> dict[str, Any]:
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read().decode("utf-8"))


def ensure_ollama() -> None:
    try:
        _request(f"{OLLAMA_URL}/api/tags")
        return
    except (OSError, urllib.error.URLError):
        pass

    executable = shutil.which("ollama")
    if not executable:
        raise RuntimeError("Ollama is not installed. Install Ollama and download the local llama3.2:3b model to use phrase lessons.")
    subprocess.Popen([executable, "serve"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            _request(f"{OLLAMA_URL}/api/tags")
            return
        except (OSError, urllib.error.URLError):
            time.sleep(0.25)
    raise RuntimeError("Could not start the local Ollama service. Open Ollama and try again.")


def _available_model() -> str:
    tags = _request(f"{OLLAMA_URL}/api/tags")
    names = {item.get("name", "") for item in tags.get("models", [])}
    if MODEL in names or any(name.split(":", 1)[0] == MODEL.split(":", 1)[0] for name in names):
        return MODEL
    raise RuntimeError(f"Local model {MODEL} is not downloaded. Run `ollama pull {MODEL}` once, then retry.")


def _lesson_prompt(evidence: dict[str, Any]) -> str:
    return f"""You are PitchLab, a careful singing practice teacher. Explain one phrase using only the supplied measured evidence.
This is the reference recording, not the learner's take. Do not evaluate the learner or discuss register, vowels, jaw or mouth opening.
Do not infer anatomy, vocal-cavity use, breath support, strain, emotion, style, or intent. Do not describe timbre or use adjectives such as clear, bright, soft, airy, strong, or smooth; no timbre or loudness evidence was supplied. You may describe note movement, range, note duration, timing, and listed acoustic technique markers only.
The overview must explain the measured note movement. The listening cue must refer to a supplied marker or explicitly say no technique marker was detected, then point to a measurable note event. The practice step must tell the learner to hum or sing the actual note sequence slowly and attend to a specific duration or transition in the data. Do not merely print the note names. Keep each field to one short sentence.
Return only JSON matching this schema:
{{"overview":"one sentence","listen_for":"one concrete thing to hear, or state that technique evidence is limited","practice_step":"one short exercise for this phrase","evidence_note":"brief limitation/certainty note"}}

Measured phrase evidence:
{json.dumps(evidence, ensure_ascii=False, separators=(',', ':'))}
"""


def generate_lesson(evidence: dict[str, Any]) -> dict[str, Any]:
    ensure_ollama()
    model = _available_model()
    result = _request(
        f"{OLLAMA_URL}/api/generate",
        {
            "model": model,
            "prompt": _lesson_prompt(evidence),
            "format": "json",
            "stream": False,
            "think": False,
            "options": {"temperature": 0.15, "num_predict": 220},
        },
        timeout=180,
    )
    lesson = json.loads(result.get("response", "{}"))
    required = ("overview", "listen_for", "practice_step", "evidence_note")
    if not isinstance(lesson, dict) or any(not isinstance(lesson.get(key), str) or not lesson[key].strip() for key in required):
        raise RuntimeError("The local model returned an incomplete lesson. Please try again.")
    unsupported_terms = (
        "vocal fold", "vocal cord", "larynx", "diaphragm", "soft palate", "nasal cavity", "throat",
        "breath support", "bright", "airy", "breathy", "smooth", "clear", "strong", "soft",
        "register", "vowel", "jaw", "mouth", "tongue", "chest voice", "head voice", "mixed voice", "falsetto",
    )
    text = " ".join(lesson[key].lower() for key in required)
    if any(term in text for term in unsupported_terms):
        raise RuntimeError("The local model made an unsupported vocal-technique claim. Please generate the lesson again.")
    lesson["model"] = model
    lesson["local_only"] = True
    return lesson


def main() -> int:
    try:
        evidence = json.load(sys.stdin)
        if not isinstance(evidence, dict) or not evidence.get("notes"):
            raise ValueError("This phrase has no detected notes to teach from.")
        json.dump(generate_lesson(evidence), sys.stdout, ensure_ascii=False)
        return 0
    except Exception as exc:
        print(json.dumps({"error": str(exc)}, ensure_ascii=False), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
