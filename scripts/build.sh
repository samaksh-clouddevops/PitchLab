#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR/macos-app"

echo "Building PitchLab native macOS application..."
swift build -c release

APP_DIR="$DIR/dist/PitchLab.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$(swift build -c release --show-bin-path)/PitchLab" "$APP_DIR/Contents/MacOS/PitchLab"
rsync -a --delete --include='*/' --exclude='test_*.py' --include='*.py' --exclude='*' \
    "$DIR/analysis-engine/" "$APP_DIR/Contents/Resources/analysis-engine/"
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>PitchLab</string>
    <key>CFBundleIdentifier</key><string>com.pitchlab.PitchLab</string>
    <key>CFBundleName</key><string>PitchLab</string>
    <key>CFBundleShortVersionString</key><string>1.6.0</string>
    <key>CFBundleVersion</key><string>33</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>NSMicrophoneUsageDescription</key><string>PitchLab measures your singing pitch locally during practice and calibration.</string>
</dict></plist>
PLIST
plutil -lint "$APP_DIR/Contents/Info.plist"
codesign --force --sign - "$APP_DIR"

echo "PitchLab.app packaged successfully at $APP_DIR"
