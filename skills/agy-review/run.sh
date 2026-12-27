#!/usr/bin/env bash
# Second-model review: send a git diff to agy (Google's Antigravity CLI, Gemini) with the prompt that
# was measured on 24 bugs (2026-12-14, see SKILL.md). Diff only, run from an empty dir.
# Usage: run.sh [base-ref]
#   default base: merge-base with whichever of origin/main or origin/*-dev is closest
#   (for repos whose PRs target a dev branch). Uncommitted changes are included.
# Writes ~/.claude/state/agy-review/<HEAD sha> so agy-review-gate.py lets `pr create` through,
# and appends a run row to ~/.claude/state/agy-review/log.jsonl.
set -euo pipefail
STATE="${AGY_REVIEW_STATE:-$HOME/.claude/state/agy-review}"; mkdir -p "$STATE"
if [ -n "${1:-}" ]; then base=$(git merge-base HEAD "$1")
else
  best=""; bestn=999999
  for ref in origin/main $(git for-each-ref --format='%(refname:short)' 'refs/remotes/origin/*-dev'); do
    mb=$(git merge-base HEAD "$ref" 2>/dev/null) || continue
    n=$(git rev-list --count "$mb"..HEAD)
    [ "$n" -lt "$bestn" ] && { best="$mb"; bestn="$n"; }
  done
  base="${best:?no origin/main or origin/*-dev to diff against; pass a base ref}"
fi
sha=$(git rev-parse HEAD); repo=$(basename "$(git rev-parse --show-toplevel)")
msg=$(git log --format='%B' "$base"..HEAD | sed -n 1,60p)   # sed reads to the end; head would stop git with SIGPIPE
diff=$(git diff "$base" -- :/ ':(top,exclude)*.lock' ':(top,exclude)*package-lock.json' ':(top,exclude)*pnpm-lock.yaml')
[ -z "$diff" ] && { echo "NO_DIFF against $base" >&2; exit 2; }
if [ "${#diff}" -gt 60000 ]; then
  echo "DIFF_TOO_LARGE: ${#diff} chars (measured up to 60000). Rerun per commit or stack layer with a closer base ref." >&2
  exit 3
fi
prompt="You are reviewing a commit before it merges. Find correctness bugs: code that will do the wrong thing at runtime, mishandle an input or edge case, or fail to do what the commit message says. Ignore style, naming and missing tests.

For each bug give the file, the code involved, and what goes wrong. List at most 8, most severe first. If you find none, write NONE.

=== COMMIT ===
$msg

$diff
"
tmp=$(mktemp -d); cd "$tmp"
out=$(agy -p "$prompt" --output-format json --print-timeout 600s --disable-slash-commands 2>"$tmp/err") || true
status=$(printf '%s' "$out" | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("status","ERROR"))
except Exception: print("ERROR")')
# A failed agy call still writes the marker: the skill says report the failure and go on,
# so an agy outage must not block every PR.
date -u +%FT%TZ > "$STATE/$sha"
printf '{"ts":"%s","repo":"%s","sha":"%s","status":"%s","diff_chars":%d}\n' \
  "$(date -u +%FT%TZ)" "$repo" "$sha" "$status" "${#diff}" >> "$STATE/log.jsonl"
if [ "$status" = SUCCESS ]; then
  printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["response"])'
else
  echo "AGY_FAILED: $(printf '%s' "$out" | cat - "$tmp/err" | tail -c 500)"
fi
