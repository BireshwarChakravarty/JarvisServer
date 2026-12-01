#!/bin/bash
# Removes JARVIS from this Mac completely: the app and everything it ever stored (JARVIS 2, 3 and 4).
#   curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/uninstall.sh | bash
# Add  -s -- --yes  after "bash" to skip the question.
#
# Left alone: Claude Code and your Claude sign-in, your other Claude Code projects, Tailscale,
# Mailspring, WhatsApp, your Shortcuts, and anything that isn't JARVIS's.
set -uo pipefail

YES=0
for arg in "$@"; do [[ "$arg" == "--yes" || "$arg" == "-y" ]] && YES=1; done

if [[ "$(uname -s)" != "Darwin" ]]; then echo "This is for a Mac." >&2; exit 1; fi

echo "This removes JARVIS and everything it stored on this Mac:"
echo "  the app, settings, memory, history, timers, logs, Voice ID, your face, the iPhone pairing,"
echo "  the Gemini key and Gmail sign-in, its signing identity, its permissions, its Claude Code history,"
echo "  and anything JARVIS 2 left behind (its Python data, voice models and background agent)."
if [[ $YES == 0 ]]; then
  if [[ -r /dev/tty ]]; then
    printf "Type DELETE to go ahead: "
    read -r answer < /dev/tty
    [[ "$answer" == "DELETE" ]] || { echo "Nothing was removed."; exit 0; }
  else
    echo "Run it again with --yes to confirm." >&2; exit 1
  fi
fi

SUPPORT="$HOME/Library/Application Support/JARVIS"
gone() { echo "  ✓ $1"; }

echo "▸ Stopping JARVIS…"
osascript -e 'tell application id "com.jarvisassistant.jarvis" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -f "JARVIS.app/Contents/MacOS" >/dev/null 2>&1 || true
pkill -f "JARVIS-brain-workspace" >/dev/null 2>&1 || true
pkill -f "Application Support/JARVIS/Brain" >/dev/null 2>&1 || true
# JARVIS 2's background agent
launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.jarvis.assistant.plist" >/dev/null 2>&1 || true
gone "stopped"

echo "▸ Removing the app…"
rm -rf "/Applications/JARVIS.app" "$HOME/Applications/JARVIS.app" 2>/dev/null || sudo rm -rf "/Applications/JARVIS.app"
osascript -e 'tell application "System Events" to delete every login item whose name is "JARVIS"' >/dev/null 2>&1 || true
rm -f "$HOME/Library/LaunchAgents/com.jarvis.assistant.plist"
gone "app, login item and background agent"

echo "▸ Removing its data…"
# its private signing keychain lives in here; make sure it isn't on the keychain search list first
if [[ -f "$SUPPORT/signing/jarvis-signing.keychain-db" ]]; then
  security delete-keychain "$SUPPORT/signing/jarvis-signing.keychain-db" >/dev/null 2>&1 || true
fi
rm -rf "$SUPPORT" "$HOME/Library/Logs/JARVIS" "$HOME/.jarvis"
for id in com.jarvisassistant.jarvis com.jarvis.assistant; do
  defaults delete "$id" >/dev/null 2>&1 || true
  rm -rf "$HOME/Library/Preferences/$id.plist" "$HOME/Library/Caches/$id" "$HOME/Library/HTTPStorages/$id" \
         "$HOME/Library/HTTPStorages/$id.binarycookies" "$HOME/Library/Saved Application State/$id.savedState" \
         "$HOME/Library/WebKit/$id" "$HOME/Library/Containers/$id" "$HOME/Library/Application Scripts/$id"
done
killall cfprefsd >/dev/null 2>&1 || true     # so the deleted settings don't linger in memory
gone "settings, memory, history, Voice ID, face, iPhone pairing, logs and caches"

echo "▸ Removing saved keys and sign-ins…"
for svc in "JARVIS Gemini API Key" "JARVIS Gmail" "JARVIS Anthropic API Key"; do
  while security delete-generic-password -s "$svc" >/dev/null 2>&1; do :; done
done
gone "Gemini key, Gmail sign-in (and JARVIS 2's key)"

echo "▸ Resetting its permissions…"
for id in com.jarvisassistant.jarvis com.jarvis.assistant; do tccutil reset All "$id" >/dev/null 2>&1 || true; done
gone "microphone, speech, calendars, contacts, accessibility, screen, camera… all withdrawn"

echo "▸ Removing its Claude Code history…"
find "$HOME/.claude/projects" -maxdepth 1 -type d \( -name "*JARVIS-Brain*" -o -name "*JARVIS-brain-workspace*" \) -exec rm -rf {} + 2>/dev/null || true
gone "JARVIS's conversations only (your other projects and your sign-in stay)"

echo "▸ Removing JARVIS 2's voice models…"
HF="$HOME/.cache/huggingface/hub"
for repo in Kokoro-82M-bf16 whisper-large-v3-turbo whisper-large-v3-mlx whisper-medium.en-mlx \
            whisper-small.en-mlx whisper-base.en-mlx whisper-tiny.en-mlx; do
  rm -rf "$HF/models--mlx-community--$repo"
done
rm -rf "$HF/"models--mlx-community--Qwen3-TTS-* "$HF/"models--kyutai--pocket-tts* 2>/dev/null || true
gone "done"

echo
left=()
for p in "/Applications/JARVIS.app" "$HOME/Applications/JARVIS.app" "$SUPPORT" "$HOME/Library/Logs/JARVIS" "$HOME/.jarvis" \
         "$HOME/Library/Preferences/com.jarvisassistant.jarvis.plist" "$HOME/Library/LaunchAgents/com.jarvis.assistant.plist"; do
  [[ -e "$p" ]] && left+=("$p")
done
security find-generic-password -s "JARVIS Gemini API Key" >/dev/null 2>&1 && left+=("Keychain: JARVIS Gemini API Key")
security find-generic-password -s "JARVIS Gmail" >/dev/null 2>&1 && left+=("Keychain: JARVIS Gmail")
pgrep -f "JARVIS.app/Contents/MacOS" >/dev/null 2>&1 && left+=("a running JARVIS process")

if (( ${#left[@]} == 0 )); then
  echo "✓ JARVIS is gone from this Mac. Nothing of it is left."
else
  echo "Almost: these couldn't be removed (try again, or delete them by hand):"
  printf '  • %s\n' "${left[@]}"
  exit 1
fi
