#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
open "$DIR/dist/PitchLab.app"
echo "Launched PitchLab.app"
