#!/bin/bash
# Runs the real hook against fixture transcripts in a throwaway HOME.
# "Notes saved" notice and the stale-notes block.
set -u
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/context-checkpoint-guard.py"
export HOME="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$HOME"' EXIT
mkdir -p "$HOME/.claude/hooks" "$HOME/Projects/demo"
python3 - "$HOOK" <<'PY'
import datetime, json, os, subprocess, sys
H = os.environ["HOME"]; CTX = H + "/Projects/demo/CONTEXT.md"; bad = 0; n = 0
T0 = datetime.datetime.now(datetime.timezone.utc).timestamp() - 1000
ts = lambda s: datetime.datetime.fromtimestamp(T0 + s, datetime.timezone.utc).isoformat().replace("+00:00", "Z")
user = lambda s: {"type": "user", "origin": {"kind": "human"}, "timestamp": ts(s), "message": {"content": "go"}}
tool = lambda s, name, **i: {"type": "assistant", "timestamp": ts(s), "cwd": H, "message": {"content": [{"type": "tool_use", "id": "t%d" % s, "name": name, "input": i}]}}
err = lambda s, i: {"type": "user", "timestamp": ts(s), "message": {"content": [{"type": "tool_result", "tool_use_id": i, "is_error": True}]}}
SEND = "mcp__claude_ai_Slack__slack_send_message"
LOGCMD = "cd ~/Projects/demo && cat >> CONTEXT.md <<'EOF'\nx\nEOF"
def run(name, events, mtime, block, notice, session=None, active=False):
    global bad, n; n += 1
    open(CTX, "w").write("x"); os.utime(CTX, (T0 + mtime,) * 2)
    t = H + "/t%d.jsonl" % n; open(t, "w").write("\n".join(map(json.dumps, events)))
    r = subprocess.run([sys.executable, sys.argv[1]], input=json.dumps({"session_id": session or "s%d" % n, "transcript_path": t, "stop_hook_active": active}), capture_output=True, text=True)
    o = json.loads(r.stdout) if r.stdout.strip() else {}
    ok = r.returncode == 0 and (o.get("decision") == "block") == block and ("systemMessage" in o) == notice
    bad += not ok; print("ok  " if ok else "FAIL", name, "" if ok else (r.stdout, r.stderr))
saved = [user(0), tool(10, "Bash", command=LOGCMD)]
run("shell-written notes are announced", saved, 11, False, True, "A")
run("the same save is announced once", saved, 11, False, False, "A")
run("announced after another check blocked", saved, 11, False, True, active=True)
run("reading notes announces nothing", [user(0), tool(10, "Bash", command="cat ~/Projects/demo/CONTEXT.md")], -50, False, False)
stale = [user(0), tool(10, "Bash", command=LOGCMD), user(20), tool(30, SEND)]
run("message sent after the last note blocks", stale, 11, True, False, "B")
run("the same message blocks once", stale, 11, False, False, "B")
run("merge after the last note blocks", [user(0), tool(10, "Bash", command=LOGCMD), user(20), tool(30, "Bash", command="npx -y gh-axi pr merge 5")], 11, True, False)
run("merge and note in one command passes", [user(0), tool(30, "Bash", command="gh pr merge 5 && echo x >> ~/Projects/demo/CONTEXT.md")], 32, False, True)
run("failed send does not block", stale + [err(31, "t30")], 11, False, False)
run("earlier turn's send does not block", stale + [user(40)], 11, False, False)
run("send with no project notes in play passes", [user(0), tool(10, SEND)], -50, False, False)
run("no loop while already continuing", stale, 11, False, False, active=True)
run("original check: changed files, no note", [user(0), tool(10, "Write", file_path=H + "/Projects/demo/a.py")], -50, True, False)
print(n - bad, "of", n, "passed"); sys.exit(bool(bad))
PY
