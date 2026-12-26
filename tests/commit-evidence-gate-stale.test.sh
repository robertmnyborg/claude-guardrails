#!/bin/bash
# Evidence must match the code being committed, and every spelling of `git commit` is gated.
D="$(cd "$(dirname "$0")/.." && pwd)"; H="$D/hooks/commit-evidence-gate.sh"; PT="$D/bin/prove-tests"; export TREE_FINGERPRINT="$D/hooks/tree-fingerprint.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/stalegate.XXXXXX"); T=$(cd "$T" && pwd -P); R="$T/my repo"; P="$T/plain"; export COMMIT_GATE_LOG="$T/commit-gate.log"
g() { git -C "$P" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
gate() { jq -nc --arg c "$1" '{tool_input:{command:$c}}' | bash "$H" 2>&1; }
blocks() { gate "$2" | grep -q "$3" && echo "ok  $1" || echo "FAIL $1"; }
passes() { out=$(gate "$2"); [ -z "$out" ] && echo "ok  $1" || echo "FAIL $1: $out"; }
M='-m "feat: x" -m "Deviations: none"'; N='No test evidence'; C='Code changed after'
mkdir "$P" && g init -q; echo 'exit 0' > "$P/t.sh"; echo a > "$P/app.sh"; echo b > "$P/b.sh"; g add -A; g commit -qm init
cp -R "$P" "$R"; echo z > "$R/app.sh"; echo a2 > "$P/app.sh"; echo b2 > "$P/b.sh"
cd "$T"
blocks "cd form"           "cd $P && git commit $M" "$N"
blocks "-C form"           "git -C $P commit $M" "$N"
blocks "-C then -c"        "git -C $P -c user.name=t commit $M" "$N"
blocks "-C after add"      "git -C $P add -A && git -C $P commit $M" "$N"
blocks "-C quoted, space"  "git -C \"$R\" commit $M" "$N"
blocks "-C variable"       "W=$P; git -C \"\$W\" commit $M" "$N"
blocks "cd variable"       "W=$P && cd \$W && git commit $M" "$N" 
passes "git log mentioning commit" "git -C $P log --grep commit"
passes "git -C status"     "git -C $P status"
(cd "$P" && "$PT" "bash t.sh") >/dev/null 2>&1
idx=$(shasum "$P/.git/index")
passes "fresh evidence"    "git -C $P commit $M"
[ "$(shasum "$P/.git/index")" = "$idx" ] && echo "ok  index untouched" || echo "FAIL index changed"
g add app.sh; passes "staging keeps evidence" "git -C $P commit $M"
g commit -qm one; passes "second commit, same run" "git -C $P commit -am x $M"
echo doc > "$P/README.md"; passes "doc edit keeps evidence" "git -C $P commit $M"
echo c > "$P/b.sh"; blocks "edit after tests" "git -C $P commit $M" "$C"
echo b2 > "$P/b.sh"; passes "edit undone" "git -C $P commit $M"
echo n > "$P/new.sh"; blocks "new file after tests" "git -C $P commit $M" "$C"
rm "$P/new.sh" "$P/t.sh"; blocks "deleted file after tests" "git -C $P commit $M" "$C"
rm -rf "$T"
