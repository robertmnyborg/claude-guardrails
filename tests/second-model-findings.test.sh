#!/bin/bash
# Bugs a second-model review found in these scripts on 2026-12-26, one case each.
R="$(cd "$(dirname "$0")/.." && pwd)"; T=$(cd "$(mktemp -d)" && pwd -P); export HOME="$T/home"; mkdir -p "$HOME/.claude/hooks"
export COMMIT_GATE_LOG="$T/gate.log" AGY_REVIEW_STATE="$T/state" AGY_GATE_LOG="$T/agy.log"; mkdir "$T/state"
cp -R "$R"/hooks/* "$HOME/.claude/hooks/"
ok() { [ "$1" = "$2" ] && echo "ok  $3" || echo "FAIL $3 (got '$1', want '$2')"; }
g() { git -C "$1" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "${@:2}"; }
new() { mkdir -p "$1"; git init -q "$1"; }

# prove-tests
new "$T/a b"; mkdir "$T/a b/sub"; printf 'exit 1\n' > "$T/a b/sub/run.sh"; chmod +x "$T/a b/sub/run.sh"; ln -s run.sh "$T/a b/sub/link"
g "$T/a b" add -A; g "$T/a b" commit -qm init
printf 'exit 0\n' > "$T/a b/sub/run.sh"; mkdir "$T/a b/tests"; echo 'bash run.sh' > "$T/a b/tests/my test.sh"
(cd "$T/a b" && bash "$R/bin/prove-tests" --fix 'cd sub && bash "../tests/my test.sh"') > "$T/o" 2>&1; ok $? 0 "--fix with a cd in the command"
ok "$(cat "$T/a b/sub/run.sh")" "exit 0" "--fix restores the fix"
[ -x "$T/a b/sub/run.sh" ] && [ -L "$T/a b/sub/link" ] && echo "ok  --fix keeps mode and symlink" || echo "FAIL --fix keeps mode and symlink"
new "$T/docs"; echo x > "$T/docs/a.md"; g "$T/docs" add -A; g "$T/docs" commit -qm d
(cd "$T/docs" && bash "$R/bin/prove-tests" true) > /dev/null 2>&1; ok $? 0 "prove-tests in a docs-only repo"

# commit gate: each form must reach the gate, which blocks a repo with no evidence
mkdir "$HOME/repo"; new "$HOME/repo"; echo 1 > "$HOME/repo/a.sh"; g "$HOME/repo" add -A
gate() { jq -nc --arg c "$1" '{tool_input:{command:$c}}' | (cd "$T" && bash "$R/hooks/commit-evidence-gate.sh" 2>/dev/null) | jq -r '.decision // empty'; }
ok "$(gate 'cd ${HOME}/repo && git commit -m "x"')" block 'cd ${HOME}'
ok "$(gate "(cd $HOME/repo && git commit -m 'x')")" block "cd in a subshell"
ok "$(gate "cd $HOME/repo && git -c user.name=\"Jane Doe\" commit -m 'x'")" block "quoted -c value"

# fan-out counter under parallel calls
rm -f /tmp/agent-fanout-par$$.json
for i in $(seq 12); do jq -nc --arg s "par$$" --arg i "$i" '{tool_name:"Agent",session_id:$s,tool_input:{prompt:("Follow the scoring prompt in kb/scorer-prompt.md exactly for this row. Call "+$i)}}' | python3 "$R/hooks/agent-fanout-model-guard.py" > "$T/f$i" & done; wait
ok "$(cat "$T"/f? "$T"/f?? | grep -c '"deny"')" 9 "12 parallel calls: 3 pass, 9 denied"; rm -f /tmp/agent-fanout-par$$.json

# agy gate
agy() { jq -nc --arg c "$1" '{tool_input:{command:$c}}' | (cd "$T" && python3 "$R/hooks/agy-review-gate.py") | grep -c '"deny"'; }
A="$T/a b"; g "$A" add -A; g "$A" commit -qm fix; touch "$T/state/$(g "$A" rev-parse HEAD)"; g "$A" update-ref refs/remotes/origin/main HEAD
echo 2 > "$A/sub/run.sh"; g "$A" commit -qam next
ok "$(agy "cd \"$A\" && gh pr create --fill")" 1 "review of a merged commit does not cover the next PR; quoted path"
ok "$(agy "cd \"$A\" && gh pr create --title 'document skip-agy: syntax'")" 1 "skip text inside a title does not skip"
ok "$(agy "cd \"$A\" && gh pr view 5
echo 'pr create'")" 0 "pr create on another line"
g "$A" reset -q --hard origin/main; echo d > "$A/user guide.md"; g "$A" add -A; g "$A" commit -qm docs
ok "$(agy "cd \"$A\" && gh pr create --fill")" 0 "docs file with a space in its name"
rm -rf "$T"
