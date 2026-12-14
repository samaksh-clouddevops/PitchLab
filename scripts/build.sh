#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR/macos-app"

echo "Building PitchLab native macOS application..."
swift build -c release

APP_DIR="$DIR/dist/PitchLab.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$DIR/macos-app/.build/arm64-apple-macosx/release/PitchLab" "$APP_DIR/Contents/MacOS/PitchLab"

echo "PitchLab.app packaged successfully at $APP_DIR"
