#!/usr/bin/env bash
# commit-evidence-gate — PreToolUse(Bash) hook.
# Enforces "replace trust with evidence" (Nick Nisi / WorkOS): a `git commit` is
# only allowed when a fresh, cryptographically-verified test-evidence marker
# exists for the repo. The agent can't just *say* it ran tests — it has to have
# run `prove-tests`, which SHA-256s the real test output into .claude-verified.
#
# Modes (env CLAUDE_COMMIT_GATE), read from THIS hook's environment — i.e. the
# Claude Code process env. Prefixing the git command (`CLAUDE_COMMIT_GATE=off git
# commit ...`) sets it for git, not for this hook, and has no effect.
#   block (default) — missing/stale evidence blocks the commit
#   warn            — missing/stale evidence prints an advisory, commit proceeds
#   off             — no-op
#
# Per-commit escape hatch that DOES work from the command line: --no-verify
# (also --amend). Intended for repos with no tests to run at all.
#
# Reads the PreToolUse JSON payload on stdin: { tool_input: { command } }.
set -uo pipefail
MODE="${CLAUDE_COMMIT_GATE:-block}"
[ "$MODE" = "off" ] && exit 0

PAYLOAD=$(cat)
CMD=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null)
# only care about real commits (ignore commit --amend metadata-only, -h, etc.)
# Options may carry a separate value (`git -C <dir> commit`, `git -c k=v commit`); before
# 2026-12-18 that form did not match and skipped the gate.
ARG="((\"[^\"]*\"|'[^']*'|[^[:space:];&|\"'])+)"
printf '%s' "$CMD" | grep -qE "(^|[;&|(/[:space:]])git([[:space:]]+(-[Cc][[:space:]]+$ARG|-[^[:space:]]+))*[[:space:]]+commit([[:space:];&|)]|\$)" || exit 0

# The commit may target another repo: `cd <dir> && git ...` or `git -C <dir> ...`.
# Resolve the root from that dir, not the session cwd (2026-10-06: a commit in
# one repo was checked against a different repo's 166-minute-old marker).
DIR=$(printf '%s' "$CMD" | grep -oE "git[[:space:]]+-C[[:space:]]+$ARG([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]-][^[:space:]]*=[^[:space:]]*)?)*[[:space:]]+commit" | tail -1 | sed -E "s/^git[[:space:]]+-C[[:space:]]+$ARG.*/\1/")
if [ -z "$DIR" ]; then  # leading `cd <dir>`, optionally after `W=/path &&`
  LEAD="^[[:space:](]*([A-Za-z_][A-Za-z0-9_]*=$ARG[[:space:];&]+)*cd[[:space:]]+"
  DIR=$(printf '%s' "$CMD" | grep -oE "$LEAD$ARG" | head -1 | sed -E "s/$LEAD//")
fi
DIR="${DIR#[\"\']}"; DIR="${DIR%[\"\']}"
# `W=/path; git -C "$W" commit`: read the value from the assignment in the same command.
VAR=$(printf '%s' "$DIR" | sed -nE 's/^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(\/.*)?$/\1/p')
if [ -n "$VAR" ]; then
  VAL=$(printf '%s' "$CMD" | grep -oE "(^|[;&[:space:]])$VAR=$ARG" | tail -1 | sed -E 's/^[^=]*=//')
  VAL="${VAL#[\"\']}"; VAL="${VAL%[\"\']}"
  [ -n "$VAL" ] && DIR="$VAL$(printf '%s' "$DIR" | sed -E 's/^\$\{?[A-Za-z_][A-Za-z0-9_]*\}?//')"
fi
DIR="${DIR/#\~/$HOME}"; DIR="${DIR/#\$HOME/$HOME}"; DIR="${DIR/#\$\{HOME\}/$HOME}"
ROOT=$(git -C "${DIR:-.}" rev-parse --show-toplevel 2>/dev/null) || {
  printf '%s\tunresolved-path\t%s\n' "$(date -u +%FT%TZ)" "$DIR" >> "${COMMIT_GATE_LOG:-$HOME/.claude/hooks/commit-gate.log}"; exit 0; }

# Deviation line (2026-11-24, idea from goose-deuce's deviation log,
# https://github.com/SnoobieJunes/goose-deuce). The commit
# message must carry a `Deviations:` line: `Deviations: none`, or what departed from
# the plan (scope cut, approach change, shortcut, deferral) and why. Runs before the
# --amend/--no-verify escape, so a test-less commit still states its deviations.
# Skips commits whose message this hook cannot read (editor, --no-edit, -C/-c reuse).
# Guardrail: refuses a commit with no line (false pass = a silent deviation) and
# accepts that a bare "Deviations: none" can still lie; a false block costs one
# message rewrite. Every decision goes to COMMIT_GATE_LOG. Kill condition: drop it if,
# after a month, no logged commit names a real deviation.
MSG=""
if printf '%s' "$CMD" | grep -qE '(^|[[:space:]])(-[a-zA-Z]*m|--message)([[:space:]=]|$)'; then
  MSG="$CMD"
else
  MF=$(printf '%s' "$CMD" | sed -nE 's/.*[[:space:]](-F|--file)[[:space:]=]+([^[:space:];&|]+).*/\2/p')
  MF="${MF/#\~/$HOME}"
  [ -n "$MF" ] && [ "${MF#/}" = "$MF" ] && MF="${DIR:-$PWD}/$MF"
  [ -n "$MF" ] && [ -f "$MF" ] && MSG=$(cat "$MF")
fi
GLOG="${COMMIT_GATE_LOG:-$HOME/.claude/hooks/commit-gate.log}"
# Every failing check is collected and reported in ONE denial (2026-11-28: 12 of
# 14 committing sessions hit 2-3 different checks on successive retries, one per turn,
# because each check exited on its own failure).
REASONS=()
block_or_warn() {  # $1=mode-for-this-check $2=reason
  if [ "$1" = block ] && [ "$MODE" = block ]; then REASONS+=("$2")
  else printf '⚠ commit-evidence-gate: %s\n' "$2" >&2; fi
}
flush() {
  if [ "${#REASONS[@]}" -gt 0 ]; then
    if [ "${#REASONS[@]}" -eq 1 ]; then OUT="${REASONS[0]}"
    else
      OUT="This commit fails ${#REASONS[@]} checks. Fix all of them before retrying:"
      i=1; for r in "${REASONS[@]}"; do OUT="$OUT
$i. $r"; i=$((i+1)); done
      [ -n "${FIXNOTE:-}" ] && OUT="$OUT
$FIXNOTE"
    fi
    jq -nc --arg r "$OUT" '{decision:"block", reason:$r}'
  fi
  exit 0
}
if [ -z "$MSG" ]; then
  printf '%s\tdeviation-unreadable\t%s\n' "$(date -u +%FT%TZ)" "$ROOT" >> "$GLOG"
elif printf '%s' "$MSG" | grep -qE "Deviations:[[:space:]]*[^[:space:]\"']"; then
  DEV=$(printf '%s' "$MSG" | grep -oE "Deviations:[^\"'\$]*" | head -1 | cut -c1-120)
  printf '%s\tdeviation-ok\t%s\t%s\n' "$(date -u +%FT%TZ)" "$ROOT" "$DEV" >> "$GLOG"
else
  printf '%s\tdeviation-missing\t%s\n' "$(date -u +%FT%TZ)" "$ROOT" >> "$GLOG"
  R="Commit message has no \`Deviations:\` line. Add one to the body: \`Deviations: none\`, or each departure from the plan (scope cut, approach change, shortcut, deferral) with why, plus the follow-up task for anything deferred."
  block_or_warn block "$R"
fi

printf '%s' "$CMD" | grep -qE '\-\-amend|--no-verify' && flush
MARK="$ROOT/.claude-verified"
STALE_MIN="${CLAUDE_COMMIT_GATE_STALE_MIN:-120}"   # evidence older than this many minutes is stale

# Docs-only commits need no test run (sweep 2026-11-14: 9 of ~25 blocks that week were
# CONTEXT.md / README / CLAUDE.md appends, each costing a turn plus a full test run).
# Conservative: every path git could commit (staged, unstaged, untracked) must be
# .md/.txt, so a code file anywhere in the tree keeps the gate on.
CHANGED=$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | cut -c4- | sed 's/.* -> //; s/^"//; s/"$//')
if [ -n "$CHANGED" ] && ! printf '%s\n' "$CHANGED" | grep -qvE '\.(md|txt)"?$'; then
  printf '%s\tdocs-only\t%s\n' "$(date -u +%FT%TZ)" "$ROOT" >> "${COMMIT_GATE_LOG:-$HOME/.claude/hooks/commit-gate.log}"
  flush
fi

emit() { block_or_warn "$1" "$2"; }
EVIDENCE_BAD=0

if [ ! -f "$MARK" ]; then
  EVIDENCE_BAD=1
  emit block "No test evidence for this repo. Run \`prove-tests '<your test cmd>'\` as its OWN Bash call, then commit in a second call — chaining \`prove-tests ... && git commit\` in one command is blocked too, because this gate checks the marker before the command runs. The commit must be backed by a real, hashed test run — don't just claim tests passed. (Repo genuinely has no tests, e.g. a docs/planning-only repo? Use \`git commit --no-verify\` and say so in the message. A \`CLAUDE_COMMIT_GATE=off\` prefix on the git command does NOT work — this hook reads that var from its own env, not your command line.)"
fi

# staleness check (cross-platform mtime)
if [ -f "$MARK" ]; then
NOW=$(date +%s)
MT=$(stat -f %m "$MARK" 2>/dev/null || stat -c %Y "$MARK" 2>/dev/null || echo 0)
AGE_MIN=$(( (NOW - MT) / 60 ))
if [ "$AGE_MIN" -gt "$STALE_MIN" ]; then
  EVIDENCE_BAD=1
  # include the last-proven command so the agent can re-run without digging it
  # out of the marker (retro sweep 2026-07-11: 8 sessions paid that discovery cost)
  LAST_CMD=$(jq -r '.cmd // empty' "$MARK" 2>/dev/null)
  if [ -n "$LAST_CMD" ]; then
    emit block "Test evidence is ${AGE_MIN}m old (stale > ${STALE_MIN}m). Re-run: prove-tests '$LAST_CMD'"
  else
    emit block "Test evidence is ${AGE_MIN}m old (stale > ${STALE_MIN}m). Re-run \`prove-tests '<cmd>'\` before committing."
  fi
fi

# integrity check: marker must record a non-empty hash + exit 0
EXIT=$(jq -r '.exit // empty' "$MARK" 2>/dev/null)
HASH=$(jq -r '.sha256 // empty' "$MARK" 2>/dev/null)
if [ -z "$HASH" ] || [ "$EXIT" != "0" ]; then
  EVIDENCE_BAD=1
  emit block "Test evidence exists but records a failing/empty run (exit=$EXIT). Fix tests, re-run prove-tests."
fi

# Content check (2026-12-18): the evidence must be for the code as it is now, not only
# recent. Guardrail: refuses a commit of code the tests never saw (false pass) and accepts
# a rerun after an unrelated code edit. Rollback: remove this block.
if [ "$EVIDENCE_BAD" = 0 ]; then
  WANT=$(jq -r '.tree // empty' "$MARK" 2>/dev/null)
  HAVE=$("${TREE_FINGERPRINT:-$HOME/.claude/hooks/tree-fingerprint.sh}" "$ROOT" 2>/dev/null)
  if [ -z "$WANT" ] || [ "$WANT" != "$HAVE" ]; then
    EVIDENCE_BAD=1
    printf '%s\tstale-tree\t%s\n' "$(date -u +%FT%TZ)" "$ROOT" >> "$GLOG"
    emit block "Code changed after the tests ran (or the evidence predates this check), so the pass does not cover what you are committing. Re-run as its own Bash call: prove-tests '$(jq -r '.cmd // "<cmd>"' "$MARK" 2>/dev/null)'"
  fi
fi
fi  # marker exists

# Required checks per repo (2026-12-09, adopted from Uber's inner-loop validation
# policy). ~/.claude/repo-checks.json names, per GitHub repo, the checks CI runs; the
# proven command must cover all of them. Why: the agent picked its own command, and
# markers showed partial proofs (commits proven by a format check or one
# workspace's tests). Predicate: code commit (docs-only already exited) in a
# repo with an entry. Guardrail: refuses a commit whose evidence skipped a required
# check (false pass = partial proof); tolerates false blocks when a required check is
# broken on main, escaped with `[skip-policy: <why>]` in the message, logged. Mode
# CLAUDE_POLICY_GATE: block (default) | warn | off. Kill condition: drop it if, after a
# month, no logged policy-miss led to a re-run that found a failure.
PMODE="${CLAUDE_POLICY_GATE:-block}"
PREG="${REPO_CHECKS:-$HOME/.claude/repo-checks.json}"
if [ "$PMODE" != off ] && [ -f "$PREG" ] && [ "$EVIDENCE_BAD" = 0 ]; then
  RNAME=$(git -C "$ROOT" remote get-url origin 2>/dev/null | sed -E 's#.*/##; s/\.git$//')
  if [ -n "$RNAME" ] && jq -e --arg r "$RNAME" 'has($r)' "$PREG" >/dev/null 2>&1; then
    PCMD=$(jq -r '.cmd // empty' "$MARK")
    MISSING=()
    while IFS= read -r re; do
      printf '%s' "$PCMD" | grep -qE -- "$re" || MISSING+=("$re")
    done < <(jq -r --arg r "$RNAME" '.[$r].require[]' "$PREG")
    if [ "${#MISSING[@]}" -eq 0 ]; then PV=ok
    elif printf '%s' "$MSG" | grep -q '\[skip-policy'; then PV=escaped
    else PV=miss; fi
    printf '%s\tpolicy-%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$PV" "$ROOT" "$(printf '%s' "$PCMD" | cut -c1-100)" >> "$GLOG"
    if [ "$PV" = miss ]; then
      RUN=$(jq -r --arg r "$RNAME" '.[$r].run' "$PREG")
      block_or_warn "$PMODE" "$RNAME requires the checks its CI runs, and the proven command skipped some (missing: ${MISSING[*]}). Run \`prove-tests \"$RUN\"\` as its own Bash call (add your own targeted tests with &&), then commit. If a required check is broken on main and not by you, put [skip-policy: <why>] in the message."
    fi
  fi
fi

# Fail-first regression test (2026-11-24, adopted from goose-deuce). A fix commit
# (conventional `fix:`/`bugfix:`/`hotfix:` subject, optional scope or !) needs a
# `prove-tests --fix` record: a red run on the pre-fix code that failed, from this
# HEAD, naming a test file that is part of this commit. Escape: `[no-regression-test]`
# in the message (config, copy, CI-only fixes), logged. Guardrail: refuses a fix with
# no proof its test catches the bug (false pass = a test that passes either way) and
# tolerates false blocks on untestable fixes, which cost one escape tag. Mode
# CLAUDE_FIX_GATE: block (default) | warn | off. Kill condition: drop it if, after
# a month, every logged fix commit used the escape.
FMODE="${CLAUDE_FIX_GATE:-block}"
if [ "$FMODE" != off ] && printf '%s' "$MSG" | grep -qE "(^|[\"'[:space:]])(fix|bugfix|hotfix)(\([^)]*\))?!?:"; then
  if printf '%s' "$MSG" | grep -q '\[no-regression-test\]'; then
    FV=escaped
  else
    FV=ok
    RED=$(jq -r '.fix.red_exit // empty' "$MARK" 2>/dev/null)
    if [ -z "$RED" ]; then FV=missing
    elif [ "$RED" = 0 ]; then FV=red-passed
    elif [ -n "$(jq -r '.fix.red_invalid // empty' "$MARK" 2>/dev/null)" ]; then FV=red-never-ran-the-test
    elif [ "$(jq -r '.head // empty' "$MARK")" != "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" ]; then FV=stale-head
    else
      IN=$(printf '%s\n' "$CHANGED" | grep -Fx -f <(jq -r '.fix.tests[]' "$MARK" 2>/dev/null) | head -1)
      [ -z "$IN" ] && FV=test-not-in-commit
    fi
  fi
  printf '%s\tfix-%s\t%s\n' "$(date -u +%FT%TZ)" "$FV" "$ROOT" >> "$GLOG"
  if [ "$FV" != ok ] && [ "$FV" != escaped ]; then
    R="Fix commit without a fail-first regression test ($FV). Run \`prove-tests --fix '$(jq -r '.cmd // "<test cmd>"' "$MARK" 2>/dev/null)'\` as its own Bash call: it reverts your non-test changes, requires the new test to FAIL on the pre-fix code, restores the tree, then requires a pass. Untestable fix (config, copy, CI)? Put [no-regression-test] in the message and say why."
    block_or_warn "$FMODE" "$R"
    [ "$FMODE" = block ] && [ "$EVIDENCE_BAD" = 1 ] && FIXNOTE="One \`prove-tests --fix '<test cmd>'\` run writes fresh evidence too, so it clears the test-evidence item and the fail-first item together."
  fi
fi

# Visual evidence for UI commits (2026-10-19). Opt-in: runs
# only in repos with .claude/visual.json. Mode CLAUDE_VISUAL_GATE: warn (default)
# | block | off. Guardrail: in block mode it refuses a UI commit without fresh
# screenshots (false pass) and tolerates false blocks on type-only .tsx edits,
# which escape with "[no-visual]" in the message. Every decision goes to
# VISUAL_GATE_LOG (default ~/.claude/hooks/visual-gate.log). Kill the check if,
# after two weeks, fewer than 3 warnings preceded a real visual fix.
VMODE="${CLAUDE_VISUAL_GATE:-warn}"
if [ "$VMODE" != "off" ] && [ -f "$ROOT/.claude/visual.json" ]; then
  UI=$( { git -C "$ROOT" diff --cached --name-only
          printf '%s' "$CMD" | grep -qE 'commit[^;&|]*[[:space:]]-[a-zA-Z]*a' && git -C "$ROOT" diff --name-only; } \
        | grep -E '\.(tsx|jsx|css|scss|vue|html)$' | sort -u)
  VLOG="${VISUAL_GATE_LOG:-$HOME/.claude/hooks/visual-gate.log}"
  if [ -n "$UI" ] && ! printf '%s' "$CMD" | grep -q '\[no-visual\]'; then
    VMARK="$ROOT/.claude-visual/marker.json"
    VERDICT=ok
    if [ ! -f "$VMARK" ]; then VERDICT=missing
    elif [ "$(jq -r .head "$VMARK")" != "$(git -C "$ROOT" rev-parse HEAD)" ]; then VERDICT=stale-head
    else
      VMT=$(stat -f %m "$VMARK" 2>/dev/null || stat -c %Y "$VMARK")
      while IFS= read -r f; do
        [ -f "$ROOT/$f" ] && [ "$(stat -f %m "$ROOT/$f" 2>/dev/null || stat -c %Y "$ROOT/$f")" -gt "$VMT" ] && VERDICT=stale-edit && break
      done <<< "$UI"
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$VMODE" "$VERDICT" "$ROOT" "$(echo "$UI" | wc -l | tr -d ' ')" >> "$VLOG"
    if [ "$VERDICT" != ok ]; then
      R="UI files changed but visual evidence is $VERDICT. Run \`prove-visual\` as its own Bash call, Read every PNG, then commit. Type-only change? Put [no-visual] in the message."
      block_or_warn "$VMODE" "(visual) $R"
    fi
  fi
fi

flush
