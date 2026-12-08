#!/bin/bash
# A stand-in for Claude Code (the build's Claude Code isn't signed in): answers each request in
# Claude Code's stream-json format, in two streamed pieces, and records its arguments.
echo "$@" > "${STANDIN_ARGS:-/tmp/standin-claude-args}"
while IFS= read -r line; do
  echo '{"type":"system","subtype":"init","session_id":"standin","model":"standin"}'
  echo '{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"WebSearch"}},"parent_tool_use_id":null}'
  echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"It is "}},"parent_tool_use_id":null}'
  sleep 0.5
  echo '{"type":"result","subtype":"success","is_error":false,"result":"It is 17:10.","session_id":"standin"}'
done
