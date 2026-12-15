#!/bin/bash
# Builds JARVIS.app from the Swift package: dist/JARVIS.app, ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION).$(git rev-list --count HEAD 2>/dev/null || echo 0)"
swift build -c release --product JARVIS -Xswiftc -warnings-as-errors
BIN="$(swift build -c release --show-bin-path)/JARVIS"
APP=dist/JARVIS.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/JARVIS"
cp -R App/Fonts "$APP/Contents/Resources/Fonts"           # the themes' fonts (SIL Open Font License)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.jarvis.mac</string>
  <key>CFBundleName</key><string>JARVIS</string>
  <key>CFBundleDisplayName</key><string>JARVIS</string>
  <key>CFBundleExecutable</key><string>JARVIS</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
  <key>NSMicrophoneUsageDescription</key><string>JARVIS listens for his name on this Mac, and hears you when you talk to him.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>JARVIS recognises his name on this Mac, without sending audio anywhere.</string>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$APP"
echo "Built $APP ($VERSION)"
