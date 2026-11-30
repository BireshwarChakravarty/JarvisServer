#!/bin/bash
# Installs (or updates) JARVIS.app in /Applications and opens it.
#   curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/install-app.sh | bash
#
# Start completely fresh (removes JARVIS, its settings, memory, key and permissions first):
#   curl -fsSL …/install-app.sh | bash -s -- --fresh
#
# Why it re-signs the app: macOS ties every privacy permission (microphone, calendars,
# automation…) to the app's code-signing identity. Downloaded builds are ad-hoc signed, so each
# update would look like a new app and your permissions would silently stop applying. Here we
# create a private "JARVIS Local" signing identity on THIS Mac (the key is generated here and never
# leaves it) and sign every installed version with it, so macOS keeps recognising JARVIS.
set -euo pipefail
REPO="BireshwarChakravarty/JarvisServer"
URL="https://github.com/$REPO/releases/download/jarvis-latest/JARVIS-macOS-AppleSilicon.zip"
APP="/Applications/JARVIS.app"
BUNDLE_ID="com.jarvisassistant.jarvis"
SUPPORT="$HOME/Library/Application Support/JARVIS"
SIGN_DIR="$SUPPORT/signing"
KC="$SIGN_DIR/jarvis-signing.keychain-db"
NAME="JARVIS Local Code Signing"
OPENSSL=/usr/bin/openssl   # macOS's LibreSSL: its PKCS#12 output is what `security import` reads

FRESH=0
for arg in "$@"; do [[ "$arg" == "--fresh" ]] && FRESH=1; done

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
  echo "JARVIS needs a Mac with Apple Silicon." >&2; exit 1
fi
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if (( MACOS_MAJOR < 14 )); then echo "JARVIS needs macOS 14 or later." >&2; exit 1; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# download first: if it fails, nothing on this Mac has been touched yet
echo "▸ Downloading JARVIS…"
curl -fL --progress-bar "$URL" -o "$TMP/JARVIS.zip"
ditto -x -k "$TMP/JARVIS.zip" "$TMP/x"
[[ -d "$TMP/x/JARVIS.app" ]] || { echo "The download didn't contain JARVIS.app; nothing was changed." >&2; exit 1; }

quit_jarvis() {
  osascript -e 'tell application id "com.jarvisassistant.jarvis" to quit' >/dev/null 2>&1 || true
  sleep 1
  pkill -f "JARVIS.app/Contents/MacOS" >/dev/null 2>&1 || true
  pkill -f "JARVIS-brain-workspace" >/dev/null 2>&1 || true
}

# ── JARVIS 2 (the Python version) left things behind that V3 doesn't use: remove them once ────
remove_v2_leftovers() {
  local found=0
  [[ -e "$HOME/.jarvis" || -f "$SUPPORT/config.yaml" || -d "$HOME/.cache/huggingface/hub/models--mlx-community--Kokoro-82M-bf16" ]] && found=1
  ls -d "$HOME/.cache/huggingface/hub/"models--mlx-community--Qwen3-TTS-* >/dev/null 2>&1 && found=1
  [[ $found == 1 ]] || return 0
  echo "▸ Removing what JARVIS 2 left behind (its Python runtime data and voice models)…"
  launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.jarvis.assistant.plist" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/LaunchAgents/com.jarvis.assistant.plist"
  rm -rf "$HOME/.jarvis"
  if [[ -d "$SUPPORT" ]]; then
    # keep the signing identity (so permissions carry over); everything else of V2's goes
    find "$SUPPORT" -mindepth 1 -maxdepth 1 ! -name signing -exec rm -rf {} + 2>/dev/null || true
  fi
  for repo in Kokoro-82M-bf16 whisper-large-v3-turbo whisper-large-v3-mlx whisper-medium.en-mlx \
              whisper-small.en-mlx whisper-base.en-mlx whisper-tiny.en-mlx; do
    rm -rf "$HOME/.cache/huggingface/hub/models--mlx-community--$repo"
  done
  rm -rf "$HOME/.cache/huggingface/hub/"models--mlx-community--Qwen3-TTS-* 2>/dev/null || true
  rm -rf "$HOME/.cache/huggingface/hub/"models--kyutai--pocket-tts* 2>/dev/null || true
  find "$HOME/.claude/projects" -maxdepth 1 -type d -name "*JARVIS-brain-workspace*" -exec rm -rf {} + 2>/dev/null || true
  while security delete-generic-password -s "JARVIS Anthropic API Key" >/dev/null 2>&1; do :; done
  echo "  ✓ cleaned up"
}

if [[ $FRESH == 1 ]]; then
  echo "▸ Fresh install: removing JARVIS and everything it stored on this Mac…"
  quit_jarvis
  rm -rf "$APP" "$HOME/Applications/JARVIS.app"
  remove_v2_leftovers
  rm -rf "$SUPPORT" "$HOME/Library/Logs/JARVIS"                       # settings, memory, timers, logs, signing identity
  for id in com.jarvisassistant.jarvis com.jarvis.assistant; do
    rm -rf "$HOME/Library/Caches/$id" "$HOME/Library/HTTPStorages/$id" "$HOME/Library/HTTPStorages/$id.binarycookies" \
           "$HOME/Library/Saved Application State/$id.savedState" "$HOME/Library/WebKit/$id"
    defaults delete "$id" >/dev/null 2>&1 || true
    rm -f "$HOME/Library/Preferences/$id.plist"
    tccutil reset All "$id" >/dev/null 2>&1 || true                   # every permission, asked afresh
  done
  while security delete-generic-password -s "JARVIS Gemini API Key" >/dev/null 2>&1; do :; done
  while security delete-generic-password -s "JARVIS Gmail" >/dev/null 2>&1; do :; done      # Gmail sign-in and credentials
  # JARVIS's conversations as Claude Code recorded them (only JARVIS's own folder; your other projects stay)
  find "$HOME/.claude/projects" -maxdepth 1 -type d -name "*JARVIS-Brain*" -exec rm -rf {} + 2>/dev/null || true
  echo "  ✓ removed: the app, settings, memory, timers, logs, saved Gemini key, Gmail sign-in, Voice ID, your face,"
  echo "    the iPhone pairing, signing identity, permissions and JARVIS's Claude Code history. (Claude Code itself and your Claude sign-in were left alone.)"
fi

echo "▸ Installing to /Applications…"
quit_jarvis
remove_v2_leftovers
rm -rf "$APP"
ditto "$TMP/x/JARVIS.app" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
mkdir -p "$SUPPORT"

# ── a stable signing identity, created once on this Mac ───────────────────────────────────
make_identity() {
  mkdir -p "$SIGN_DIR"; chmod 700 "$SIGN_DIR"
  local pw; pw="$($OPENSSL rand -hex 24)"
  printf '%s' "$pw" > "$SIGN_DIR/keychain-password"; chmod 600 "$SIGN_DIR/keychain-password"
  cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
  $OPENSSL req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$SIGN_DIR/cert.pem" 2>/dev/null
  $OPENSSL pkcs12 -export -inkey "$TMP/key.pem" -in "$SIGN_DIR/cert.pem" -name "$NAME" \
    -out "$TMP/id.p12" -passout "pass:$pw" 2>/dev/null
  rm -f "$KC"
  security create-keychain -p "$pw" "$KC"
  security set-keychain-settings "$KC"                       # never auto-locks
  security unlock-keychain -p "$pw" "$KC"
  security import "$TMP/id.p12" -k "$KC" -P "$pw" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$KC" >/dev/null
  rm -f "$TMP/key.pem" "$TMP/id.p12"
}

sign_app() {
  [[ -f "$KC" && -f "$SIGN_DIR/keychain-password" && -f "$SIGN_DIR/cert.pem" ]] || make_identity
  local pw sha old
  pw="$(cat "$SIGN_DIR/keychain-password")"
  security unlock-keychain -p "$pw" "$KC"
  sha="$($OPENSSL x509 -in "$SIGN_DIR/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
  # codesign looks identities up through the keychain search list: add ours just for this
  old="$(security list-keychains -d user | tr -d '"' | xargs)"
  # shellcheck disable=SC2086
  security list-keychains -d user -s "$KC" $old
  local ok=0
  codesign --force --deep --preserve-metadata=entitlements,flags --sign "$sha" "$APP" >"$TMP/sign.log" 2>&1 && ok=1
  # shellcheck disable=SC2086
  security list-keychains -d user -s $old
  [[ $ok == 1 ]] && codesign --verify --deep "$APP" >/dev/null 2>&1 || return 1
  echo "$sha"
}

echo "▸ Signing with this Mac's private JARVIS identity (keeps your permissions across updates)…"
if SHA="$(sign_app)"; then
  LAST="$(cat "$SIGN_DIR/installed-identity" 2>/dev/null || true)"
  if [[ "$LAST" != "$SHA" ]]; then
    # First install with this identity: clear grants recorded for the old, ad-hoc builds so
    # macOS asks afresh (otherwise System Settings shows them ON while they no longer apply).
    tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "  JARVIS will ask for each permission once more. After that they stick across updates."
  fi
  printf '%s' "$SHA" > "$SIGN_DIR/installed-identity"
  echo "  ✓ signed"
else
  echo "  (couldn't sign locally, keeping the downloaded signature; see $TMP/sign.log)" >&2
  cat "$TMP/sign.log" >&2 2>/dev/null || true
  xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
fi

VER="$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "?")"
echo "✓ Installed JARVIS $VER. Opening it…"
echo "  JARVIS lives in the menu bar (the waveform icon). Settings opens on first launch."
open "$APP"
