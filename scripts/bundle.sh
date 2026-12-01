#!/bin/bash
# Builds JARVIS.app from the Swift package: dist/JARVIS.app and dist/JARVIS-macOS-AppleSilicon.zip.
# Runs on a Mac with Xcode 26 or later.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(scripts/version.sh)"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo dev)"
APP=dist/JARVIS.app

swift build -c release --arch arm64 --product JARVIS
BIN="$(swift build -c release --arch arm64 --show-bin-path)/JARVIS"

rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/JARVIS"
# the icon is drawn by the app itself (Sources/JARVIS/UI/AppIcon.swift), then packed by iconutil
ICONSET="$(mktemp -d)/JARVIS.iconset"
if "$APP/Contents/MacOS/JARVIS" --render-icon "$ICONSET" && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/JARVIS.icns"; then
  echo "icon drawn"
else
  echo "couldn't draw the icon; using the packaged one" >&2
  cp packaging/jarvis.icns "$APP/Contents/Resources/JARVIS.icns"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.jarvisassistant.jarvis</string>
  <key>CFBundleName</key><string>JARVIS</string>
  <key>CFBundleDisplayName</key><string>JARVIS</string>
  <key>CFBundleExecutable</key><string>JARVIS</string>
  <key>CFBundleIconFile</key><string>JARVIS</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>JARVISCommit</key><string>${COMMIT}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><false/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>JARVIS listens for his name and to what you ask him.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>JARVIS turns what you say into words on this Mac.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>JARVIS reads and adds events when you ask.</string>
  <key>NSCalendarsUsageDescription</key><string>JARVIS reads and adds events when you ask.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>JARVIS reads and adds reminders when you ask.</string>
  <key>NSRemindersUsageDescription</key><string>JARVIS reads and adds reminders when you ask.</string>
  <key>NSContactsUsageDescription</key><string>JARVIS finds the people you ask him to message.</string>
  <key>NSAppleEventsUsageDescription</key><string>JARVIS controls Music, Messages and your Mac's settings when you ask.</string>
  <key>NSCameraUsageDescription</key><string>JARVIS can recognise you and your gestures when you turn that on.</string>
  <key>NSLocalNetworkUsageDescription</key><string>JARVIS answers your iPhone over your home network when you turn on the iPhone companion.</string>
  <key>NSLocationUsageDescription</key><string>JARVIS uses your location for local weather.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign - --identifier com.jarvisassistant.jarvis "$APP"
codesign --verify --verbose=1 "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/JARVIS-macOS-AppleSilicon.zip
shasum -a 256 dist/JARVIS-macOS-AppleSilicon.zip | tee dist/SHA256SUMS.txt
echo "JARVIS ${VERSION} (${COMMIT}): $(du -sh "$APP" | cut -f1) app, $(du -sh dist/JARVIS-macOS-AppleSilicon.zip | cut -f1) download"
echo "JARVIS_VERSION=${VERSION}" >> "${GITHUB_ENV:-/dev/null}"
