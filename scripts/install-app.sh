#!/bin/bash
# Installs (or updates) JARVIS from the latest published build: downloads the disk image, checks it
# against its published checksum, copies JARVIS.app into /Applications, signs it with this Mac's own
# JARVIS signing identity, and opens it.
#   curl -fsSL https://github.com/BireshwarChakravarty/JarvisServer/releases/latest/download/install-app.sh | bash
#
# Why sign here: macOS remembers permissions (microphone, camera, accessibility, calendars…) by who
# signed an app. A build's own signature changes every time, so each update would ask again. Signed
# with one identity made on this Mac and kept, every update keeps what you allowed.
set -euo pipefail


SIGN_DIR="${JARVIS_SIGNING_DIR:-$HOME/Library/Application Support/JARVIS/Signing}"
SIGN_NAME="JARVIS Local Signing"

# Makes the identity once: a code-signing certificate in its own keychain, whose password lives
# beside it (readable only by you), so signing never asks for anything.
make_identity() {
  local kc="$1" pwf="$2" t pw before
  t="$(mktemp -d)"
  ( umask 077; openssl rand -hex 24 > "$pwf" )
  pw="$(cat "$pwf")"
  cat > "$t/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$SIGN_NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CFG
  openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$t/cfg" -keyout "$t/key.pem" -out "$t/cert.pem" 2>/dev/null
  # the older packing macOS's keychain tool reads (newer openssl defaults it can't)
  openssl pkcs12 -export -inkey "$t/key.pem" -in "$t/cert.pem" -name "$SIGN_NAME" -out "$t/id.p12" -passout "pass:$pw" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 2>/dev/null || { rm -rf "$t"; return 1; }
  before="$(security list-keychains -d user)"
  security create-keychain -p "$pw" "$kc"
  # keep it out of the keychains apps search (it's only for signing JARVIS)
  echo "$before" | sed -e 's/^ *"//' -e 's/"$//' | tr '\n' '\0' | xargs -0 security list-keychains -d user -s
  security set-keychain-settings "$kc"
  security unlock-keychain -p "$pw" "$kc"
  security import "$t/id.p12" -k "$kc" -P "$pw" -T /usr/bin/codesign >/dev/null || { rm -rf "$t"; return 1; }
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
  rm -rf "$t"
}

# Signs the app with this Mac's identity; falls back to the build's own signature if it can't.
sign_locally() {
  local app="$1" kc pwf hash
  kc="$SIGN_DIR/jarvis-signing.keychain-db"; pwf="$SIGN_DIR/password"
  mkdir -p "$SIGN_DIR"; chmod 700 "$SIGN_DIR"
  if [ ! -f "$kc" ] || [ ! -f "$pwf" ]; then
    rm -f "$kc" "$pwf"
    make_identity "$kc" "$pwf" || { security delete-keychain "$kc" 2>/dev/null; rm -f "$kc" "$pwf"; return 1; }
  fi
  security unlock-keychain -p "$(cat "$pwf")" "$kc" || return 1
  hash="$(security find-certificate -c "$SIGN_NAME" -Z "$kc" 2>/dev/null | awk '/SHA-1/{print $NF; exit}')"
  if [ -z "$hash" ]; then
    # a half-made identity: remove it so the next install starts clean
    security delete-keychain "$kc" 2>/dev/null; rm -f "$kc" "$pwf"
    return 1
  fi
  if ! codesign --force --deep --sign "$hash" --keychain "$kc" --timestamp=none "$app" 2>/dev/null; then
    # some versions of codesign only find identities in keychains on the search list: add it for
    # this one signature, then put the list back exactly as it was
    local before ok=0
    before="$(security list-keychains -d user)"
    { echo "$before" | sed -e 's/^ *"//' -e 's/"$//'; echo "$kc"; } | tr '\n' '\0' | xargs -0 security list-keychains -d user -s
    codesign --force --deep --sign "$hash" --timestamp=none "$app" && ok=1
    echo "$before" | sed -e 's/^ *"//' -e 's/"$//' | tr '\n' '\0' | xargs -0 security list-keychains -d user -s
    if [ $ok != 1 ]; then
      if [ -n "${JARVIS_SIGNING_DEBUG:-}" ]; then
        echo "-- identities (code signing):" >&2; security find-identity -p codesigning "$kc" >&2 || true
        echo "-- identities (any):" >&2; security find-identity "$kc" >&2 || true
      fi
      return 1
    fi
  fi
  codesign --verify "$app"
}

if [ "${1:-}" = "--sign" ]; then
  sign_locally "$2"
  exit $?
fi

# JARVIS_RELEASE_BASE points the installer at another copy of a release (the build checks use a local one)
BASE="${JARVIS_RELEASE_BASE:-https://github.com/BireshwarChakravarty/JarvisServer/releases/latest/download}"
DMG="JARVIS-macOS.dmg"
APP_BIN="/Applications/JARVIS.app/Contents/MacOS/JARVIS"
TMP="$(mktemp -d)"; MNT=""
cleanup() { [ -n "$MNT" ] && hdiutil detach -quiet "$MNT" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT
# a progress bar when someone is watching; quiet when the app runs this to update itself
if [ -t 2 ]; then PROGRESS=(--progress-bar); else PROGRESS=(-s); fi
SIZE="$(curl -fsIL --retry 3 "$BASE/$DMG" 2>/dev/null | awk 'tolower($1)=="content-length:"{n=$2+0} END{if (n>0) printf "%d", n/1048576}' || true)"
echo "Downloading JARVIS${SIZE:+ ($SIZE MB)}…"
curl -fL --retry 3 "${PROGRESS[@]}" "$BASE/$DMG" -o "$TMP/$DMG"
curl -fsSL --retry 3 "$BASE/SHA256SUMS.txt" -o "$TMP/SHA256SUMS.txt"
echo "Checking the download…"
(cd "$TMP" && grep " $DMG\$" SHA256SUMS.txt | shasum -a 256 -c -) >/dev/null || { echo "The download doesn't match its checksum; nothing was installed."; exit 1; }
MNT="$(mktemp -d)"
# already checked against the published checksum, so skip the disk image's own (slow) verification
hdiutil attach -quiet -nobrowse -readonly -noverify -mountpoint "$MNT" "$TMP/$DMG"
[ -d "$MNT/JARVIS.app" ] || { echo "The disk image has no JARVIS.app; nothing was installed."; exit 1; }
# quit the running copy (it may be the one that asked for this update), only if it is running: asking an
# app that isn't running to quit can start it first
if pgrep -f "$APP_BIN" >/dev/null; then
  echo "Closing JARVIS…"
  osascript -e 'tell application id "com.jarvisassistant.jarvis" to quit' >/dev/null 2>&1 &
  for _ in $(seq 1 20); do pgrep -f "$APP_BIN" >/dev/null || break; sleep 0.5; done
  pkill -f "$APP_BIN" 2>/dev/null || true
fi
echo "Installing into Applications…"
rm -rf /Applications/JARVIS.app
ditto "$MNT/JARVIS.app" /Applications/JARVIS.app
hdiutil detach -quiet "$MNT" && MNT=""
xattr -dr com.apple.quarantine /Applications/JARVIS.app 2>/dev/null || true
echo "Signing with this Mac's JARVIS identity…"
if sign_locally /Applications/JARVIS.app >/dev/null; then
  echo "Signed with this Mac's JARVIS identity: the permissions you give him stay through updates."
else
  echo "Couldn't sign with this Mac's JARVIS identity; macOS may ask for his permissions again after updates."
fi
echo "Installed $(defaults read /Applications/JARVIS.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null | sed 's/^/Build /')."
if [ -z "${JARVIS_NO_OPEN:-}" ]; then
  echo "Opening JARVIS…"
  open /Applications/JARVIS.app
fi
