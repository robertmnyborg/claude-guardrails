"""agy-review-gate: PreToolUse(Bash). Blocks `pr create` (gh or gh-axi) until the
agy-review skill has run on the current HEAD.

Why: on 24 real bugs from repos the author works in, Claude review + agy review caught 77% vs 67%
for two Claude reviews (2026-12-14, table in skills/agy-review/SKILL.md).
A SKILL.md description is only a retrieval hint, so this is the trigger.

Predicate: command matches `(gh|gh-axi) ... pr create`, and ~/.claude/state/agy-review/<sha>
is missing for HEAD and its 4 parents, and the diff against origin/main or the closest origin/*-dev touches a file that is not docs.
Escapes: a `# skip-agy: <why>` comment in the command (logged); env CLAUDE_AGY_GATE=off.
Log: ~/.claude/hooks/agy-review-gate.log. Guardrail error refused: a code PR opened with no
agy run and no stated reason. Tolerated: a config-only PR (json, yaml) gets blocked and
needs `skip-agy:`.
Kill check: drop the gate if verdict.sh shows agy precision under 30% or 0 bugs
that Claude missed over 20 reviews.
"""
import json, os, re, subprocess, sys, datetime

LOG = os.path.expanduser(os.environ.get("AGY_GATE_LOG", "~/.claude/hooks/agy-review-gate.log"))
STATE = os.path.expanduser(os.environ.get("AGY_REVIEW_STATE", "~/.claude/state/agy-review"))
DOCS = re.compile(r"\.(md|mdx|txt|png|jpg|jpeg|gif|svg|csv)$", re.I)


def log(kind, root, note=""):
    with open(LOG, "a") as f:
        f.write(f"{datetime.datetime.now(datetime.timezone.utc):%FT%TZ}\t{kind}\t{root}\t{note}\n")


def git(root, *a):
    return subprocess.run(["git", "-C", root, *a], capture_output=True, text=True).stdout.strip()


def main():
    if os.environ.get("CLAUDE_AGY_GATE") == "off":
        return
    cmd = json.load(sys.stdin).get("tool_input", {}).get("command", "")
    if not re.search(r"\b(gh|gh-axi)\b[^;&|\n]*\bpr\s+create\b", cmd):
        return
    d = os.getcwd()
    for m in re.finditer(r"""(?:^|[;&|(\n])\s*cd\s+("[^"]*"|'[^']*'|[^\s;&|)]+)""", cmd[:cmd.find("create")]):
        d = os.path.join(d, os.path.expanduser(os.path.expandvars(m.group(1).strip("\"'"))))
    root = git(d, "rev-parse", "--show-toplevel")
    if not root:
        return
    sha = git(root, "rev-parse", "HEAD")
    # The review usually leads to fix commits, which change HEAD; accept a marker on any of
    # the last 5 commits so fixing what agy found does not force a second agy call.
    # Commits already on the base do not count: their review was for another PR.
    bases = ["origin/main"] + git(root, "for-each-ref", "--format=%(refname:short)", "refs/remotes/origin/*-dev").split()
    ranges = [(int(git(root, "rev-list", "--count", f"{b}..HEAD")), b) for b in bases if git(root, "merge-base", "HEAD", b)]
    base = min(ranges)[1] if ranges else None
    for s in git(root, "rev-list", "-n", "5", f"{base}..HEAD" if base else "HEAD").split():
        if os.path.exists(f"{STATE}/{s}"):
            log("reviewed", root, f"{sha[:10]} via {s[:10]}"); return
    esc = re.search(r"#[ \t]*skip-agy:[ \t]*(\S[^'\"\n]*)", cmd)
    if esc:
        log("skip", root, esc.group(1).strip()[:200]); return
    changed = git(root, "-c", "core.quotepath=false", "diff", "--name-only", f"{base}...HEAD").splitlines() if base else []
    if changed and all(DOCS.search(f) for f in changed):
        log("docs-only", root, sha[:10]); return
    log("block", root, sha[:10])
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason":
            "agy-review-gate: this PR's HEAD has no agy review. Use the agy-review skill: run "
            "~/.claude/skills/agy-review/run.sh from the repo (in the background while you do your own review), "
            "check each agy finding against the code, fix confirmed bugs, then record with verdict.sh and retry. "
            "If this PR changes no runtime behavior, add `# skip-agy: <why>` to the command."}}))


if __name__ == "__main__":
    main()
