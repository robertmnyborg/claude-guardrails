#!/usr/bin/env bash
# sleep-poll-guard: long chained sleeps are refused; short pauses, poll loops and background timers pass.
H="$(cd "$(dirname "$0")/.." && pwd)/hooks/sleep-poll-guard.sh"; bad=0
t() { jq -nc --arg c "$2" --argjson b "${3:-false}" '{tool_input:{command:$c,run_in_background:$b}}' | bash "$H" >/dev/null 2>&1; got=$?
  if [ "$got" = "$1" ]; then echo "ok   $2"; else echo "FAIL $2 (exit $got, want $1)"; bad=1; fi; }
t 2 'sleep 590; tail -3 enrich.log'
t 2 'cmd && sleep 60; tail x.log'
t 2 'sleep 45; gh pr checks 61'
t 2 'sleep 30; cat out'
t 0 'open -g X.app; sleep 12; pgrep X'
t 0 'launchctl kickstart x; sleep 20; tail -2 x.log'
t 0 'until curl -sf localhost:8080; do sleep 40; done'
t 0 'for i in 1 2 3; do sleep 40; tail -1 x.log; done'
t 0 'sleep 240; echo done' true
t 0 'tail -3 enrich.log'
exit $bad
