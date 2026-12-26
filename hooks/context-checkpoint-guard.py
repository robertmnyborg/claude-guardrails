#!/usr/bin/env python3
# context-checkpoint-guard: Stop hook (2026-11-24).
# Rule it replaces: "every project folder keeps a CONTEXT.md; update it after significant steps."
# As prose that rule held in few folders: 59 of 166 project folders had no CONTEXT.md and 41
# more were over 30 days old, so a session that died mid-task left nothing to resume from.
# The idea comes from agent platforms that keep a session's state outside the sandbox and
# restore from a checkpoint; for a local harness the checkpoint is a short state file.
#
# Blocks ONCE per project per session when the session wrote files under <root>/<project>/
# (Write, Edit, MultiEdit, NotebookEdit) but did not change <root>/<project>/CONTEXT.md.
# A CONTEXT.md modified after the session started also counts, since shell writes never show
# up as Write/Edit calls. The block tells the model to skip the update when the change was
# trivial, so a false fire costs one short turn.
#
# 2026-12-18: the user typed "update context" 18 times in 28 days, and at least 13 times it was
# already written and the reply never said so. Two additions:
#   notice: when this turn saved a state file, show "Notes saved: <path>" (no model turn).
#   stale:  block once per merge, PR, deploy or sent message newer than the project's state file.
#
# Env (all optional):
#   CHECKPOINT_ROOT   folder whose children are projects (default ~/Projects)
#   CHECKPOINT_FILE   state file name (default CONTEXT.md)
#   CHECKPOINT_SKIP   comma list of top-level folders to ignore (default none)
#   CHECKPOINT_LOG    fire log (default ~/.claude/hooks/context-checkpoint-guard.log)
import json, os, re, sys, datetime

HOME = os.path.expanduser("~")
ROOT = os.path.abspath(os.path.expanduser(os.environ.get("CHECKPOINT_ROOT", "~/Projects"))) + os.sep
STATE_FILE = os.environ.get("CHECKPOINT_FILE", "CONTEXT.md")
SKIP = {s for s in os.environ.get("CHECKPOINT_SKIP", "").split(",") if s}
LOG = os.path.expanduser(os.environ.get("CHECKPOINT_LOG", "~/.claude/hooks/context-checkpoint-guard.log"))
SEEN_DIR = os.path.join(os.path.dirname(LOG), ".context-checkpoint-seen")
WRITE_TOOLS = {"Write", "Edit", "NotebookEdit", "MultiEdit"}


def project_of(path):
    path = os.path.abspath(os.path.expanduser(path))
    if not path.startswith(ROOT):
        return None
    top = path[len(ROOT):].split(os.sep, 1)[0]
    if not top or top in SKIP or top.startswith("."):
        return None
    root = os.path.join(ROOT, top)
    return root if os.path.isdir(root) else None


def written_paths(transcript):
    paths = []
    with open(transcript) as f:
        for line in f:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("type") != "assistant":
                continue
            for c in e.get("message", {}).get("content", []):
                if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") in WRITE_TOOLS:
                    p = (c.get("input") or {}).get("file_path") or (c.get("input") or {}).get("notebook_path")
                    if p:
                        paths.append(p)
    return paths


SHIP_CMD = re.compile(r"\bgh(?:-axi)?\s+(?:pr\s+(?:merge|create)|workflow\s+run\s+\S*(?:deploy|release))\b")
SEND_TOOL = re.compile(r"__(?:slack_send_message|slack_send|send_email)$|Gmail__(?:send_message|reply|forward)$")
_REL = os.path.relpath(ROOT, HOME)
_BASE = r"(?:" + re.escape(ROOT.rstrip(os.sep)) + (r"|(?:~|\$HOME)/" + re.escape(_REL) if not _REL.startswith("..") else "") + r")"
CTX_PATH = re.compile(_BASE + r"/[\w./-]*?" + re.escape(STATE_FILE))
CD_PATH = re.compile(r"\bcd\s+[\"']?(" + _BASE + r"/[\w./-]+)")


def expand(path):
    return os.path.abspath(os.path.expanduser(path.replace("$HOME", "~")))


def epoch(ts):
    return datetime.datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()


def session_facts(lines):
    """Last human prompt time, finished actions, and the state files this session handled."""
    prompt_at, actions, notes, failed = 0.0, [], [], set()
    for line in lines:
        try:
            e = json.loads(line)
        except ValueError:
            continue
        content = (e.get("message") or {}).get("content")
        if e.get("type") == "user":
            if (e.get("origin") or {}).get("kind") == "human":
                prompt_at = epoch(e["timestamp"])
            for c in content if isinstance(content, list) else []:
                if isinstance(c, dict) and c.get("type") == "tool_result" and c.get("is_error"):
                    failed.add(c.get("tool_use_id"))
        if e.get("type") != "assistant" or not isinstance(content, list):
            continue
        for c in content:
            if not isinstance(c, dict) or c.get("type") != "tool_use":
                continue
            name, inp, at = c.get("name", ""), c.get("input") or {}, epoch(e["timestamp"])
            if name in WRITE_TOOLS and os.path.basename(inp.get("file_path") or "") == STATE_FILE:
                notes.append((at, expand(inp["file_path"])))
            if name == "Bash":
                cmd = inp.get("command") or ""
                if STATE_FILE in cmd:
                    found = [expand(m) for m in CTX_PATH.findall(cmd)]
                    if not found:
                        cd = CD_PATH.findall(cmd)
                        found = [os.path.join(expand(cd[-1]) if cd else e.get("cwd") or HOME, STATE_FILE)]
                    notes += [(at, f) for f in found]
                if SHIP_CMD.search(cmd):
                    actions.append((at, c.get("id"), "a merge, PR or deploy"))
            elif SEND_TOOL.search(name):
                actions.append((at, c.get("id"), "a sent message"))
    notes = [(at, f) for at, f in notes if f.startswith(ROOT) and os.path.exists(f)]
    return prompt_at, [a for a in actions if a[1] not in failed], notes


def seen_load(session):
    f = os.path.join(SEEN_DIR, session)
    return set(open(f).read().split("\n")) if os.path.exists(f) else set()


def seen_add(session, keys):
    with open(os.path.join(SEEN_DIR, session), "a") as f:
        f.write("\n".join(keys) + "\n")


data = json.load(sys.stdin)
if not data.get("transcript_path"):
    sys.exit(0)
session = data.get("session_id") or "unknown"
os.makedirs(SEEN_DIR, exist_ok=True)
seen = seen_load(session)
with open(data["transcript_path"]) as f:
    prompt_at, actions, notes = session_facts(f)

saved = {}
for at, path in notes:
    key = "saved:%s:%d" % (path, os.path.getmtime(path))
    if at >= prompt_at and os.path.getmtime(path) >= max(prompt_at, at - 1) and key not in seen:
        saved[path] = key
out = {}
if saved:
    seen_add(session, saved.values())
    out["systemMessage"] = "Notes saved: " + ", ".join(sorted(p.replace(HOME, "~") for p in saved))


def finish(reason=None):
    if reason:
        out.update(decision="block", reason=reason)
    if out:
        print(json.dumps(out))
    sys.exit(0)


if data.get("stop_hook_active"):
    finish()

touched, checkpointed = set(), set()
for p in written_paths(data["transcript_path"]):
    root = project_of(p)
    if not root:
        continue
    if os.path.abspath(os.path.expanduser(p)) == os.path.join(root, STATE_FILE):
        checkpointed.add(root)
    else:
        touched.add(root)

# A state file changed after the session started counts too: shell writes (python, heredocs)
# never show up as Write/Edit tool calls.
st = os.stat(data["transcript_path"])
started = getattr(st, "st_birthtime", st.st_ctime)
for root in touched - checkpointed:
    ctx = os.path.join(root, STATE_FILE)
    if os.path.exists(ctx) and os.path.getmtime(ctx) >= started:
        checkpointed.add(root)

missing = sorted(touched - checkpointed - seen)
if not missing:
    if actions and notes and actions[-1][0] >= prompt_at:
        at, action_id, what = actions[-1]
        paths = {p for _, p in notes}
        if "stale:" + action_id not in seen and max(os.path.getmtime(p) for p in paths) < at:
            seen_add(session, ["stale:" + action_id])
            with open(LOG, "a") as f:
                f.write(json.dumps({"ts": datetime.datetime.now().isoformat(timespec="seconds"), "session": session, "stale": notes[-1][1], "after": what}) + "\n")
            finish(
                "context-checkpoint-guard: this turn ended with " + what + ", and " + notes[-1][1]
                + " was last changed before it. If that finished something, recorded a decision, or now waits on someone, "
                "add a short dated line there (what was done, what is open, who it waits on). Then end your turn with no further "
                "output: the user is shown \"Notes saved\" automatically. If nothing changed state (a casual reply), just end your turn."
            )
    finish()

seen_add(session, missing)
with open(LOG, "a") as f:
    f.write(json.dumps({"ts": datetime.datetime.now().isoformat(timespec="seconds"), "session": session, "projects": missing}) + "\n")

names = ", ".join(os.path.join(m, STATE_FILE) for m in missing)
finish(
        "context-checkpoint-guard: this session changed files in " + ", ".join(missing)
        + " but did not update " + names + ". If the work there reached a state worth resuming from "
        "(something built, decided, or left waiting), add or update a short dated entry: state, what it waits on, next step. "
        "Create the file if it is missing. If the change was trivial (a typo, a scratch file), end your turn with no further output."
)
