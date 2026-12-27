#!/usr/bin/env bash
# Tests for subagent-context-guard.py against fake transcripts.
set -uo pipefail
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/subagent-context-guard.py"
D=$(mktemp -d); A="t$$"; mkdir -p "$D/s1/subagents"; : > "$D/s1.jsonl"; fail=0
put() { echo "{\"type\":\"assistant\",\"message\":{\"usage\":{\"input_tokens\":1,\"cache_read_input_tokens\":$1,\"cache_creation_input_tokens\":0}}}" >> "$D/s1/subagents/agent-$A.jsonl"; }
run() { echo "{\"session_id\":\"s1\",\"transcript_path\":\"$D/s1.jsonl\"$1}" | python3 "$HOOK"; }
want() { if [ "$1" = hint ]; then [[ "$3" == *additionalContext* ]]; else [ -z "$3" ]; fi && echo "ok   $2" || { echo "FAIL $2: $3"; fail=1; }; }
AG=",\"agent_id\":\"$A\""
put 100000; want none "under the limit" "$(run "$AG")"
put 260000; want hint "over the limit" "$(run "$AG")"
want none "no repeat at the same level" "$(run "$AG")"
put 360000; want hint "repeats after another 100k" "$(run "$AG")"
want none "main session is ignored" "$(run "")"
want none "unknown helper is ignored" "$(run ",\"agent_id\":\"nope$$\"")"
rm -rf "$D" "/tmp/subagent-ctx-$A"; exit $fail
