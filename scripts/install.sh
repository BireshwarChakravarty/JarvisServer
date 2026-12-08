#!/bin/bash
# Installs (or updates) JARVIS from the latest published build, checks it against its published
# checksum, and opens it.
#   curl -fsSL https://github.com/BireshwarChakravarty/JarvisServer/releases/latest/download/install.sh | bash
set -euo pipefail
BASE="https://github.com/BireshwarChakravarty/JarvisServer/releases/latest/download"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
echo "Downloading JARVIS…"
curl -fsSL "$BASE/JARVIS-macOS.zip" -o "$TMP/JARVIS-macOS.zip"
curl -fsSL "$BASE/SHA256SUMS.txt" -o "$TMP/SHA256SUMS.txt"
(cd "$TMP" && grep "JARVIS-macOS.zip" SHA256SUMS.txt | shasum -a 256 -c -) || { echo "The download doesn't match its checksum; nothing was installed."; exit 1; }
pkill -x JARVIS 2>/dev/null && sleep 1 || true
rm -rf /Applications/JARVIS.app
ditto -x -k "$TMP/JARVIS-macOS.zip" /Applications
xattr -dr com.apple.quarantine /Applications/JARVIS.app 2>/dev/null || true
echo "Installed $(defaults read /Applications/JARVIS.app/Contents/Info.plist CFBundleShortVersionString). Opening JARVIS…"
open /Applications/JARVIS.app
