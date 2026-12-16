#!/usr/bin/env bash
set -euo pipefail

echo "========================================="
echo "   PitchLab Test & Verification Suite    "
echo "========================================="

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"

echo "1. Testing Python Analysis Engine..."
source .venv/bin/activate
python scripts/generate_fixtures.py
python -m pytest -q analysis-engine/test_{yin,segmenter,music_context,import,transcribe_lyrics,practice_key}.py

echo "2. Testing Voice Science DSP Extractor (Phase 1)..."
PYTHONPATH=analysis-engine python analysis-engine/test_dsp_extractor.py

echo "3. Testing Pedagogical Diagnostic Matrix (Phase 2)..."
PYTHONPATH=analysis-engine python analysis-engine/test_diagnostic_matrix.py

echo "4. Testing Local AI Coach Pipeline (Phase 3)..."
python analysis-engine/coach_cli.py --audio shared/fixtures/vibrato_e4_329.wav --pitch_acc 92.5 --cents_err 8.4 > /dev/null
echo "Coach CLI Pipeline Verified!"
python -m pytest analysis-engine/test_phrase_teacher.py -q

echo "5. Running Swift Core Engine & Unit Tests..."
cd macos-app
swift test

echo "6. Running Swift DSP Benchmark Executable..."
swift run PitchLabCli

echo "========================================="
echo "  All PitchLab Tests Verified Passed!    "
echo "========================================="
