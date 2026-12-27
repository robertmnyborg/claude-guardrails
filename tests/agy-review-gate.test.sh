#!/bin/bash
# agy-review-gate: blocks `pr create` on unreviewed code; passes docs, reviewed commits and stated skips.
H="$(cd "$(dirname "$0")/.." && pwd)/hooks/agy-review-gate.py"
T=$(cd "$(mktemp -d)" && pwd -P); export AGY_REVIEW_STATE="$T/state" AGY_GATE_LOG="$T/gate.log"; mkdir "$T/state"
g() { git -C "$T/r" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
git init -q "$T/r"; echo a > "$T/r/a.sh"; g add -A; g commit -qm init; g update-ref refs/remotes/origin/main HEAD
gate() { jq -nc --arg c "cd $T/r && $1" '{tool_input:{command:$c}}' | python3 "$H"; }
blocks() { gate "$2" | grep -q '"deny"' && echo "ok  $1" || echo "FAIL $1"; }
passes() { [ -z "$(gate "$2")" ] && echo "ok  $1" || echo "FAIL $1"; }
echo doc > "$T/r/README.md"; g add -A; g commit -qm docs; passes "docs-only PR" "gh pr create --fill"
echo b > "$T/r/a.sh"; g commit -qam code
blocks "unreviewed code" "gh pr create --fill"
passes "other gh commands" "gh pr view 5"
passes "stated skip" "gh pr create --fill # skip-agy: rename only"
touch "$T/state/$(g rev-parse HEAD)"; passes "reviewed HEAD" "gh pr create --fill"
echo c > "$T/r/a.sh"; g commit -qam fix; passes "fix commit after the review" "gh pr create --fill"
rm -rf "$T"
