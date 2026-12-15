#!/bin/bash
# A stand-in for Claude Code (the build's Claude Code isn't signed in): answers each request in
# Claude Code's stream-json format, in two streamed pieces, and records its arguments. Like Claude
# Code, it reaches JARVIS's hands through the --mcp-config it was given, and records what they said.
echo "$@" > "${STANDIN_ARGS:-/tmp/standin-claude-args}"
CONFIG=""; prev=""
for a in "$@"; do [ "$prev" = "--mcp-config" ] && CONFIG="$a"; prev="$a"; done
URL=$(printf '%s' "$CONFIG" | sed -E 's/.*"url":"([^"]+)".*/\1/')
TOKEN=$(printf '%s' "$CONFIG" | sed -E 's/.*"Bearer ([0-9a-f]+)".*/\1/')
while IFS= read -r line; do
  echo '{"type":"system","subtype":"init","session_id":"standin","model":"standin","mcp_servers":[{"name":"jarvis","status":"connected"}]}'
  echo '{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"mcp__jarvis__now"}},"parent_tool_use_id":null}'
  if [ -n "$CONFIG" ]; then
    curl -s -m 10 -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
      -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"now","arguments":{}}}' "$URL" >> "${STANDIN_ARGS:-/tmp/standin-claude-args}.mcp"
    echo >> "${STANDIN_ARGS:-/tmp/standin-claude-args}.mcp"
  fi
  echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"It is "}},"parent_tool_use_id":null}'
  echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"17:10."}},"parent_tool_use_id":null}'
  sleep 0.5
  echo '{"type":"result","subtype":"success","is_error":false,"result":"It is 17:10.","session_id":"standin"}'
done
