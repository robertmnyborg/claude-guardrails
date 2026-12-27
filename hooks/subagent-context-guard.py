#!/usr/bin/env python3
# subagent-context-guard: PostToolUse hook (2026-12-12).
#
# WHY: one session cost $133.55. Two background builders inside it grew to 690k and 665k tokens over
# about 280 turns each and made up 240M of its 312M cached-read tokens. session-age-guard only
# speaks to the main session, so nothing told the helpers. Simulated on 158 helpers from
# one week: handing off at 250k would cut at most 35% of helper context tokens (21 helpers hit).
#
# PREDICATE: the call comes from a helper (agent_id set) and its last recorded context is at or over
# LIMIT. Advice only, never a block; repeats once per further STEP tokens.
# KILL CONDITION: if helpers that pass LIMIT carry on past it as before, delete this.
# ROLLBACK: remove the PostToolUse entry from ~/.claude/settings.json.
import glob, json, os, sys

LIMIT = int(os.environ.get("SUBAGENT_CTX_LIMIT", "250000"))
STEP = 100000
TAIL = 400000  # bytes; enough to hold the last assistant turn unless it sits behind a huge image


def last_context(path):
    with open(path, "rb") as f:
        f.seek(0, 2)
        f.seek(max(0, f.tell() - TAIL))
        lines = f.read().decode("utf-8", "ignore").splitlines()
    for line in reversed(lines):
        if '"usage"' not in line:
            continue
        try:
            u = json.loads(line)["message"]["usage"]
        except (ValueError, KeyError, TypeError):
            continue
        if not isinstance(u, dict):
            continue
        return sum(u.get(k) or 0 for k in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
    return 0


p = json.load(sys.stdin)
aid, tp = p.get("agent_id"), p.get("transcript_path")
if not aid or not tp:
    sys.exit(0)
hits = [tp] if os.path.basename(tp) == f"agent-{aid}.jsonl" else glob.glob(
    os.path.join(glob.escape(tp[:-6]), "subagents", "**", f"agent-{glob.escape(aid)}.jsonl"), recursive=True)
if not hits or not os.path.exists(hits[0]):
    sys.exit(0)
ctx = last_context(hits[0])
if ctx < LIMIT:
    sys.exit(0)
level = (ctx - LIMIT) // STEP
mark = f"/tmp/subagent-ctx-{aid}"
try:
    seen = int(open(mark).read())
except (OSError, ValueError):
    seen = -1
if level <= seen:
    sys.exit(0)
with open(mark, "w") as f:
    f.write(str(level))
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": (
    f"subagent-context-guard: your context is at {ctx // 1000}k tokens and every further call re-reads all of it. "
    "Finish the step you are on, then save state (commit or write the files, update your notes or a handoff file) "
    "and return to your caller with what is done, what is left, and the paths a fresh helper needs to continue. "
    "Keep going only if what is left takes under about 10 more calls.")}}))
