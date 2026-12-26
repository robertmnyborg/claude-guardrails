#!/usr/bin/env python3
# agent-fanout-model-guard: PreToolUse(Agent) hook (2026-10-10).
#
# WHY THIS EXISTS
# One session launched 58 general-purpose subagents with the same "Follow
# scorer-prompt.md exactly" prompt. None set `model`, so all 58 inherited Opus:
# $80.44, the week's top session, with 48.7 MB of subagent context. A per-row rubric judgment repeated 58 times is the Sonnet/Haiku case.
#
# PREDICATE: same session, same first 60 prompt characters, 4th or later Agent call, and
# no `model` key -> deny. Passing any model (including "opus", when the judgment really
# needs it) is allowed. Calls 1-3 always pass, so a pilot batch runs unchanged.
import json, os, sys

p = json.load(sys.stdin)
if p.get('tool_name') != 'Agent':
    sys.exit(0)
inp = p.get('tool_input') or {}
key = (inp.get('prompt') or '')[:60]
state = f"/tmp/agent-fanout-{p.get('session_id', 'x')}.json"
try:
    counts = json.load(open(state))
except Exception:
    counts = {}
counts[key] = counts.get(key, 0) + 1
json.dump(counts, open(state, 'w'))
if counts[key] >= 4 and not inp.get('model'):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": (
            f"agent-fanout-model-guard: this is Agent call #{counts[key]} with the same prompt and no `model`, "
            "so it inherits this session's model. Repeated per-item work (scoring, extraction, labeling) runs on "
            "model: \"sonnet\" (or \"haiku\" for plain extraction). Re-issue the call with `model` set. "
            "Pass model: \"opus\" explicitly only if the judgment needs it, and say why.")}}))
