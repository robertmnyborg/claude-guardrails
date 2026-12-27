#!/usr/bin/env bash
# tree-fingerprint <repo-root>: one hash over the content of every non-ignored file in the
# working tree. prove-tests stores it; commit-evidence-gate recomputes it, so a code edit
# after the tests invalidates the evidence. Staging and committing do not change it, so
# several commits can share one test run. Docs (.md/.txt) and evidence files are left out.
# Works on a copy of the index; the real index is never touched.
set -uo pipefail
ROOT="$1"
IDX=$(git -C "$ROOT" rev-parse --path-format=absolute --git-path index) || exit 1
D=$(mktemp -d "${TMPDIR:-/tmp}/treefp.XXXXXX") || exit 1
trap 'rm -rf "$D"' EXIT
[ -f "$IDX" ] && { cp -p "$IDX" "$D/index" || exit 1; }
export GIT_INDEX_FILE="$D/index"
git -C "$ROOT" -c advice.addEmbeddedRepo=false -c core.safecrlf=false add -A . 2>"$D/err" \
  || { cat "$D/err" >&2; exit 1; }
git -C "$ROOT" ls-files -s > "$D/list" || exit 1
{ grep -vE '(\.(md|txt)"?$)|'$'\t''"?(\.claude-verified|\.claude-visual/)' "$D/list" || true; } \
  | if command -v shasum >/dev/null; then shasum -a 256; else sha256sum; fi | awk '{print $1}'
