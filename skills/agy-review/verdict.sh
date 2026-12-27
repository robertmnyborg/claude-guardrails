#!/usr/bin/env bash
# Record how many agy findings held up after checking them against the code.
# Usage: verdict.sh <confirmed> <dropped> [missed_by_claude]
#   missed_by_claude = confirmed agy findings that your own review did not have.
set -euo pipefail
STATE="${AGY_REVIEW_STATE:-$HOME/.claude/state/agy-review}"; mkdir -p "$STATE"
sha=$(git rev-parse HEAD); repo=$(basename "$(git rev-parse --show-toplevel)")
printf '{"ts":"%s","repo":"%s","sha":"%s","verdict":{"confirmed":%d,"dropped":%d,"missed_by_claude":%d}}\n' \
  "$(date -u +%FT%TZ)" "$repo" "$sha" "$1" "$2" "${3:-0}" >> "$STATE/log.jsonl"
n=$(grep -c '"verdict"' "$STATE/log.jsonl")
python3 - "$STATE/log.jsonl" "$n" <<'PY'
import json,sys
rows=[json.loads(l)["verdict"] for l in open(sys.argv[1]) if '"verdict"' in l]
c=sum(r["confirmed"] for r in rows); d=sum(r["dropped"] for r in rows); m=sum(r["missed_by_claude"] for r in rows)
print(f"agy-review log: {len(rows)} reviews, {c} confirmed, {d} dropped, {m} that Claude missed"
      + (f", precision {c/(c+d):.0%}" if c+d else ""))
if len(rows)==20:
    print("20 reviews reached: report this precision to the user, who decides whether the PR gate stays.")
PY
