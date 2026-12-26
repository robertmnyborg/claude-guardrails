#!/bin/bash
H="$(cd "$(dirname "$0")/.." && pwd)/hooks/agent-fanout-model-guard.py"
rm -f /tmp/agent-fanout-testsess.json
mk() { printf '{"tool_name":"Agent","session_id":"testsess","tool_input":{"prompt":"Follow the scoring prompt in kb/scorer-prompt.md exactly for this row. Call %s"%s}}' "$1" "$2"; }
for i in 1 2 3; do out=$(mk $i '' | python3 $H); [ -z "$out" ] && echo "ok  call $i passes" || echo "FAIL call $i"; done
mk 4 '' | python3 $H | grep -q '"deny"' && echo "ok  call 4 no model denied" || echo "FAIL call 4"
out=$(mk 5 ',"model":"sonnet"' | python3 $H); [ -z "$out" ] && echo "ok  call 5 with model passes" || echo "FAIL call 5"
out=$(printf '{"tool_name":"Agent","session_id":"testsess","tool_input":{"prompt":"Different task entirely"}}' | python3 $H); [ -z "$out" ] && echo "ok  other prompt passes" || echo "FAIL other"
rm -f /tmp/agent-fanout-testsess.json
