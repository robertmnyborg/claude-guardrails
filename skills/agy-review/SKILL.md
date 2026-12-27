---
name: agy-review
description: Second-model code review. Sends the diff to agy (Google's Antigravity CLI, Gemini) after Claude reviews it, then checks each finding against the code. Use before opening a PR that changes runtime code, or when the user says "second-model review", "multimodel review" or "agy review".
---

# agy-review

Claude reviewing Claude's code misses the same things twice. Measured 2026-12-14 on 24 real bugs from repos the author works in (Claude-written commits that a later commit fixed). Each reviewer saw only the diff, 2 runs each. Claude Opus 5.5 reviewed, Claude Sonnet 5.5 judged.

| Setup | Bugs caught |
|---|---|
| agy alone | 46% |
| Claude alone | 65% |
| Claude twice | 67% |
| Claude + agy | 77% |

agy alone catches less than Claude, so use it as an addition, never a replacement.

The script sends your diff and commit messages to Google. Do not run it on code you may not share.

## Steps

1. From the repo, run `~/.claude/skills/agy-review/run.sh [base-ref]` in the background. The default base is the merge-base with the closest of `origin/main` and `origin/*-dev`. Uncommitted changes are included. A 260-line diff took 3 minutes 10 seconds.
   - `DIFF_TOO_LARGE`: rerun with a closer base ref. The measured range is up to 60,000 characters.
   - `AGY_FAILED`: say so in the report and continue with your own review.
2. While it runs, review the same diff yourself. Do not read the agy output until your review is written, because reading it first anchors you.
3. Check every agy finding against the actual code before you act on it. agy lists about 4 findings per review and their precision was not measured. Drop the ones the code disproves, and say in one line which you dropped and why.
4. Fix the confirmed bugs, rerun the tests, then report the confirmed findings (marked Claude, agy, or both) and the dropped ones.
5. Record the tally: `~/.claude/skills/agy-review/verdict.sh <confirmed> <dropped> <confirmed-that-your-review-missed>`. It prints running precision, so after 20 reviews you can decide whether the second reviewer is worth its time on your code.

Keep the prompt in `run.sh` unchanged. It is the one that was measured.
