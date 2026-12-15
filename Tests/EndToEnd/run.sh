#!/bin/bash
# The whole app, end to end, on GitHub's Mac. Every wait has a limit; the logs are always printed.
#   run.sh <JARVIS.app> <scratch folder>
# 1. Online: "Jarvis, what time is it?" goes through the microphone path; his on-device ears must
#    catch his name; a stand-in speaking Gemini Live's protocol hears the request and hands a job
#    to a stand-in for Claude Code; the result comes back and he answers.
# 2. Offline: no Gemini at all; he hears the whole request, works, and answers in the Mac's voice.
# GitHub's Macs have no microphone: recorded speech goes through the microphone's path instead, and
# the real microphone, speaker and echo cancellation are checked on a real Mac by "Check this Mac".
set -u
APP="$1"; T="$2"; mkdir -p "$T"
HERE="$(cd "$(dirname "$0")" && pwd)"
LOG="$HOME/Library/Logs/JARVIS/jarvis.log"; mkdir -p "$(dirname "$LOG")"
SLOG="$T/standin-gemini.log"; ARGS="$T/claude-args"
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
waitfor() { for _ in $(seq 1 "$2"); do grep -q "$1" "$LOG" 2>/dev/null && return 0; sleep 1; done; return 1; }
# He didn't answer: show what every thread in the app is doing (the main thread first).
diagnose() {
  echo "---- he didn't answer: what the app is doing ----"
  limit 30 sample JARVIS 2 -file "$T/sample.txt" >/dev/null 2>&1
  [ -f "$T/sample.txt" ] && awk '/^Call graph:/{p=1} p{print} /^Total number in stack/{exit}' "$T/sample.txt" 2>/dev/null | head -120
}
ok=1
check() { if eval "$2"; then echo "[PASS] $1"; else echo "[FAIL] $1"; ok=0; fi; }

limit 60 say -v Daniel -o "$T/ask.wav" --data-format=LEI16@16000 "Jarvis, what time is it?" || echo "couldn't render the test speech"
ls -la "$T/ask.wav" 2>/dev/null

defaults write com.jarvis.mac onboarded -bool true      # setup is photographed separately
"$T/py/bin/python" "$HERE/standin_gemini.py" "$SLOG" & SERVER=$!
: > "$LOG"
HANDS="$T/hands-address"; rm -f "$HANDS" "$ARGS.mcp"
open --env JARVIS_ECHO_CANCELLATION=off --env JARVIS_LIVE_URL=ws://127.0.0.1:8765 --env JARVIS_CLAUDE="$HERE/standin_claude.sh" \
     --env STANDIN_ARGS="$ARGS" --env JARVIS_TEST_SPEECH="$T/ask.wav" --env JARVIS_TEST_HEARD="Jarvis what time is it" \
     --env JARVIS_HANDS_ADDRESS_FILE="$HANDS" --env JARVIS_CONFIRM=cancel "$APP"
waitfor "listening for his name\|not listening\|couldn't start" 120
waitfor "\[said\]" 60 || diagnose
sleep 2

# 3. His hands: the tools Claude Code uses, served from inside the running app.
PORT=0; TOKEN=x
[ -s "$HANDS" ] && read -r PORT TOKEN < "$HANDS" || true
echo "hands at port $PORT"
mcp() { limit 40 curl -s -m 30 -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" -d "$1" "http://127.0.0.1:$PORT/mcp"; }
tool() { mcp "{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}"; }
INIT=$(mcp '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"1"}}}')
LIST=$(mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
NOW=$(tool now '{}')
TIMER=$(tool timer_start '{"minutes":0.05,"label":"test"}')
TIMERS=$(tool timers '{}')
SEND=$(tool send_message '{"to":"+440000000000","text":"Test"}')
WEATHER=$(tool weather '{"place":"London"}')
FIND=$(tool find_files '{"query":"Info.plist","by":"name"}')
OPEN=$(tool open '{"target":"TextEdit"}'); sleep 2; pkill -x TextEdit; sleep 1
NOAUTH=$(curl -s -m 10 -o /dev/null -w "%{http_code}" -d '{}' "http://127.0.0.1:$PORT/mcp")
# working another app through its controls: look, type into a field by its number, look again
printf 'Notes\n' > "$T/note.txt"; open -a TextEdit "$T/note.txt"; sleep 4
LOOK=$(tool ui_look '{"app":"TextEdit"}')
N=$(printf '%s' "$LOOK" | grep -o '#[0-9]* text area' | head -1 | tr -dc '0-9')
TYPED=$(tool ui_type "{\"number\":${N:-0},\"text\":\"Hello from JARVIS\"}")
LOOK2=$(tool ui_look '{"app":"TextEdit"}')
pkill -x TextEdit
waitfor "timer finished: test" 20
sleep 4
echo "---- his hands ----"
for v in INIT NOW TIMER TIMERS SEND WEATHER FIND OPEN NOAUTH LOOK TYPED LOOK2; do echo "$v: $(printf '%s' "${!v}" | head -c 400)"; done
echo "tools: $(printf '%s' "$LIST" | grep -o '"name":"[a-z_]*"' | tr '\n' ' ')"
echo "the stand-in Claude Code's call: $(cat "$ARGS.mcp" 2>/dev/null | head -c 300)"
echo "---- JARVIS's log (online) ----"; cat "$LOG"
echo "---- stand-in Gemini ----"; cat "$SLOG"
echo "---- Claude Code was started with ----"; cat "$ARGS" 2>/dev/null || echo "(not started)"
pkill -x JARVIS; sleep 2
check "his ears started" 'grep -q "listening for his name" "$LOG"'
if [ "${EARS_REQUIRED:-0}" = 1 ]; then
  check "his ears heard his name in the recording" 'grep -q "\[voice\] connecting" "$LOG" && ! grep -q "using the test transcript" "$LOG"'
else
  echo "[INFO] his ears hearing the recording is checked on macOS 26; this machine can't permit speech recognition"
fi
check "he heard his name and connected" 'grep -q "\[voice\] connecting" "$LOG"'
check "his setup matches Gemini's documented shape" 'grep -q "setup ok" "$SLOG"'
check "your words reached the voice" 'grep -q "audio received" "$SLOG"'
check "the voice handed the job to the brain" 'grep -q "\[voice\] tool do_task: Tell me the time" "$LOG"'
check "the brain did it" 'grep -q "\[brain\] call-1 done: It is 17:10" "$LOG"'
check "the result went back to the voice" 'grep -q "toolResponse call-1 .*It is 17:10" "$SLOG"'
check "he answered out loud" 'grep -q "\[said\] It is seventeen ten" "$LOG"'
check "Claude Code ran on the plan, not an API key" 'test -s "$ARGS" && ! grep -q -- "--bare" "$ARGS"'
check "Claude Code was given his hands" 'grep -q -- "--mcp-config" "$ARGS" && grep -q "mcp__jarvis" "$ARGS"'
check "hands: they answer Claude Code's handshake" 'echo "$INIT" | grep -q "\"name\":\"jarvis\""'
check "hands: every tool is listed" '[ "$(printf "%s" "$LIST" | grep -o "\"inputSchema\"" | wc -l | tr -d " ")" -ge 20 ]'
check "hands: the stand-in Claude Code reached them through its config" 'grep -q "\"isError\":false" "$ARGS.mcp"'
check "hands: the time" 'echo "$NOW" | grep -q "\"isError\":false"'
check "hands: a timer runs" 'echo "$TIMERS" | grep -q "test"'
check "hands: when it ends he says so" 'grep -q "timer finished: test" "$LOG" && grep -q "text .*test timer has finished" "$SLOG"'
check "hands: sending waits for a countdown that can cancel it" 'echo "$SEND" | grep -q "cancelled; nothing was sent"'
check "hands: weather" 'echo "$WEATHER" | grep -q "London.*°C"'
check "hands: finding files" 'echo "$FIND" | grep -q "\"isError\":false"'
check "hands: opening an app" 'echo "$OPEN" | grep -q "Opened TextEdit"'
check "hands: no one without the secret gets in" '[ "$NOAUTH" = 401 ]'
check "hands: he sees another app's controls" 'echo "$LOOK" | grep -q "text area"'
check "hands: he types into one by its number, and it's there" 'echo "$LOOK2" | grep -q "Hello from JARVIS"'

: > "$LOG"
open --env JARVIS_ECHO_CANCELLATION=off --env JARVIS_CLAUDE="$HERE/standin_claude.sh" --env STANDIN_ARGS="$ARGS" --env JARVIS_TEST_SPEECH="$T/ask.wav" --env JARVIS_TEST_HEARD="Jarvis what time is it" "$APP"
waitfor "listening for his name\|not listening\|couldn't start" 120
waitfor "\[said\]" 60 || diagnose
sleep 3
echo "---- JARVIS's log (offline) ----"; cat "$LOG"
pkill -x JARVIS; kill "$SERVER" 2>/dev/null
check "offline: he heard the whole request" 'grep -qi "\[brain\] local-1 asked: what time is it" "$LOG"'
check "offline: he answered in the Mac's voice" 'grep -q "\[said\] It is 17:10" "$LOG"'
check "offline: nothing tried to reach Gemini" '! grep -q "\[voice\] connecting" "$LOG"'
[ $ok = 1 ]
