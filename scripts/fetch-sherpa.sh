#!/bin/bash
# Fetches sherpa-onnx's prebuilt macOS libraries (Apache 2.0), which run his voice (Kokoro) on the
# Mac. Pinned to one release and checked against its checksum; kept in Vendor/ (not in git).
# 1.13.8 is the last release with espeak-ng built in, so he can pronounce any word, not just a list.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=v1.13.8
NAME="sherpa-onnx-$VERSION-osx-arm64-shared"
SHA256="${SHERPA_SHA256:-$(cat scripts/sherpa-onnx.sha256 2>/dev/null || true)}"
DEST=Vendor/sherpa-onnx
if [ -f "$DEST/.version" ] && [ "$(cat "$DEST/.version")" = "$NAME" ]; then echo "sherpa-onnx $VERSION already here"; exit 0; fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL --retry 4 -o "$TMP/s.tar.bz2" "https://github.com/k2-fsa/sherpa-onnx/releases/download/$VERSION/$NAME.tar.bz2"
GOT="$(shasum -a 256 "$TMP/s.tar.bz2" | cut -d' ' -f1)"
if [ -z "$SHA256" ]; then
  echo "::warning::no pinned checksum for $NAME; got $GOT"
elif [ "$GOT" != "$SHA256" ]; then
  echo "sherpa-onnx download doesn't match its checksum ($GOT)"; exit 1
fi
tar -xjf "$TMP/s.tar.bz2" -C "$TMP"
rm -rf "$DEST"; mkdir -p "$DEST"
cp -a "$TMP/$NAME/lib" "$TMP/$NAME/include" "$DEST/"
echo "$NAME" > "$DEST/.version"
echo "sherpa-onnx $VERSION: $(ls "$DEST/lib" | tr '\n' ' ')"
