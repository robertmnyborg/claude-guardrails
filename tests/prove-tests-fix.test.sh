#!/bin/bash
# Fail-first regression check: prove-tests --fix plus the fix: rule in commit-evidence-gate.
D="$(cd "$(dirname "$0")/.." && pwd)"; H="$D/hooks/commit-evidence-gate.sh"; PT="$D/bin/prove-tests"; export TREE_FINGERPRINT="$D/hooks/tree-fingerprint.sh"
L=$(mktemp); export COMMIT_GATE_LOG="$L"
T=$(mktemp -d "${TMPDIR:-/tmp}/fixgate.XXXXXX"); cd "$T" && git init -q
g() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
mkdir tests
printf 'add() { echo $(( $1 - $2 )); }\n' > calc.sh                        # bug: subtracts
printf '. ./calc.sh\n[ "$(add 2 2)" = 4 ]\n' > tests/test_calc.sh
echo old > helper.sh
g add -A && g commit -qm init
TC='bash tests/test_calc.sh'
gate() { jq -nc --arg c "$1" '{tool_input:{command:$c}}' | CLAUDE_FIX_GATE="${2:-block}" bash "$H" 2>&1; }
sum() { find . -path ./.git -prune -o -type f ! -name .claude-verified ! -name .gitignore -print | sort | xargs shasum | shasum; }

# a real fix: calc.sh fixed, helper.sh edited, new.sh added
printf 'add() { echo $(( $1 + $2 )); }\n' > calc.sh; echo new > helper.sh; echo extra > new.sh
echo '[ "$(add 1 1)" = 2 ]' >> tests/test_calc.sh
before=$(sum)
"$PT" --fix "$TC" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ]                                        && echo "ok  --fix passes for a real fix"         || echo "FAIL --fix rc=$rc"
[ "$(sum)" = "$before" ]                             && echo "ok  tree restored after red run"       || echo "FAIL tree changed"
[ "$(jq -r .fix.red_exit .claude-verified)" != 0 ]   && echo "ok  marker records the red failure"    || echo "FAIL marker red"
jq -e '.fix.reverted | index("new.sh")' .claude-verified >/dev/null && echo "ok  new file was moved aside" || echo "FAIL new file"
out=$(gate 'git commit -am "fix: add adds" -m "Deviations: none"'); [ -z "$out" ] \
                                                     && echo "ok  gate passes fix with red record"   || echo "FAIL gate pass: $out"
gate 'git commit -am "feat: x" -m "Deviations: none"' | grep -q block && echo "FAIL non-fix blocked" || echo "ok  non-fix commit not checked"

# plain prove-tests run: no red record
"$PT" "$TC" >/dev/null 2>&1
gate 'git commit -am "fix(calc): add" -m "Deviations: none"' | grep -q 'fail-first regression test (missing)' \
                                                     && echo "ok  fix without --fix blocks"          || echo "FAIL missing"
out=$(gate 'git commit -am "fix: add [no-regression-test] config only" -m "Deviations: none"'); [ -z "$out" ] \
                                                     && echo "ok  escape tag passes"                 || echo "FAIL escape: $out"
gate 'git commit -am "fix: add" -m "Deviations: none"' warn | grep -q '⚠' \
                                                     && echo "ok  warn mode warns"                   || echo "FAIL warn"

# a test that passes on the pre-fix code too
g checkout -q -- tests/test_calc.sh; echo '[ 1 = 1 ]' >> tests/test_calc.sh
"$PT" --fix "$TC" >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ]                                        && echo "ok  --fix fails when test passes pre-fix" || echo "FAIL weak test rc=$rc"
gate 'git commit -am "fix: add" -m "Deviations: none"' | grep -q 'red-passed' \
                                                     && echo "ok  gate blocks red-passed"            || echo "FAIL red-passed"

# no test change at all
g checkout -q -- tests/test_calc.sh
"$PT" --fix "$TC" >/dev/null 2>&1; [ $? = 2 ]        && echo "ok  --fix refuses with no test change" || echo "FAIL no-test"
rm -rf "$T" "$L"
