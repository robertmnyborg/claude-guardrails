# claude-guardrails

Claude Code hooks that enforce rules the model ignores when the rules live only in CLAUDE.md.

A CLAUDE.md rule is a suggestion the model weighs against what it observes. When a rule said "the harness blocks chained `sleep`", the model watched 53 of 55 chained sleeps succeed and stopped believing it. One session then spent about 7.9 hours in 48 foreground sleeps. The fix was a 10-line regex in a hook. After one week of the hook, chained sleeps fell from 138 calls to 1.

Each hook here started as a prose rule that failed, and each one has a dated note in its header saying how it failed and what the hook changed.

| Hook | Event | Blocks or nudges | Motivating number |
|---|---|---|---|
| `sleep-poll-guard.sh` | PreToolUse Bash | blocks `sleep N; cmd` for N >= 30 | 48 sleeps, ~7.9 h in one session; 138 to 1 per week |
| `secret-command-guard.sh` | PreToolUse Bash | blocks commands with a literal credential | three secret leaks before it shipped |
| `push-secret-gate.sh` + `git/pre-push` | PreToolUse Bash, git | blocks `git push` of commits holding a secret | the earlier scan missed punctuation-heavy passwords |
| `commit-evidence-gate.sh` | PreToolUse Bash | blocks `git commit` without a passing test run on the current code, a `Deviations:` line, or (for `fix:` commits) a test that failed before the fix | "tests pass" was a claim, not evidence |
| `agy-review-gate.py` + `skills/agy-review` | PreToolUse Bash | blocks `gh pr create` on code no second model has reviewed | on 24 real bugs, Claude caught 65%, Claude twice 67%, Claude plus Gemini 77% |
| `handoff-guard.py` | Stop | blocks once when a reply hands the user a free lookup | 163 fires in its first 5 weeks; 98 of 148 later blocks only reworded the reply, so it now skips requests for approval |
| `context-checkpoint-guard.py` | Stop | blocks once per project per session when project files changed but its `CONTEXT.md` did not, and once per merge or sent message newer than the notes | 59 of 166 project folders had no `CONTEXT.md` |
| `session-age-guard.sh` | UserPromptSubmit | tells the model to warn the user about context size | 3 sessions ran 2.7 to 4.8 more days after a silent warning |
| `agent-fanout-model-guard.py` | PreToolUse Agent | blocks the 4th subagent with the same prompt and no `model` | 58 helpers inherited Opus: $80.44 in one session |
| `subagent-context-guard.py` | PostToolUse | tells a subagent past 250k tokens to save and hand back | two helpers reached 690k and 665k tokens in a $133.55 session |
| `memory-index-gate.py` | PostToolUse Write/Edit | flags a `MEMORY.md` too large to load | 35 index lines never reached a session |
| `skill-router.sh` | PreToolUse Write/Edit | injects a skill nudge on a file-path match | one skill fired 0 times in 90 days on its description alone |

Helpers in `bin/`: `secret-scan` (shared scanner), `prove-tests` (writes the test evidence), `prove-visual` (writes screenshot evidence). `hooks/tree-fingerprint.sh` hashes the working tree for `prove-tests` and the commit gate.

## Install

Requirements: bash, jq, perl, python3, git. `gitleaks` for directory scans and the pre-push gate (`brew install gitleaks`). Node 22+ and a Chrome with remote debugging for `prove-visual`. Tested on macOS; the scripts fall back to GNU `stat` on Linux.

1. Copy the hooks: `mkdir -p ~/.claude/hooks && cp hooks/*.sh hooks/*.py ~/.claude/hooks/`.
2. Copy the helpers to a directory on your PATH: `cp bin/* ~/bin/`.
   Optional, for the second-model review: `mkdir -p ~/.claude/skills && cp -R skills/agy-review ~/.claude/skills/`. It needs Google's Antigravity CLI (`agy`), signed in.
3. Install the global git pre-push gate: `mkdir -p ~/.config/git/hooks && cp hooks/git/pre-push ~/.config/git/hooks/ && git config --global core.hooksPath ~/.config/git/hooks`.
4. Merge the snippet below into the `hooks` key of `~/.claude/settings.json`.
5. Run `bash tests/run-all.sh` to confirm the scripts work on your machine.

The snippet leaves out `agy-review-gate.py`, because it blocks every code PR until `agy` is set up. To turn it on, add `python3 $HOME/.claude/hooks/agy-review-gate.py` to the Bash list.

Skip any hook you do not want. Each one is independent, except that the two secret hooks need `secret-scan`, and `commit-evidence-gate.sh` needs `prove-tests` and `tree-fingerprint.sh`. Upgrading from an earlier copy: replace `prove-tests` and the commit gate together, because the gate rejects markers the old `prove-tests` wrote.

```json
{
  "hooks": {
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [
        { "type": "command", "command": "bash $HOME/.claude/hooks/sleep-poll-guard.sh" },
        { "type": "command", "command": "bash $HOME/.claude/hooks/secret-command-guard.sh" },
        { "type": "command", "command": "bash $HOME/.claude/hooks/push-secret-gate.sh" },
        { "type": "command", "command": "bash $HOME/.claude/hooks/commit-evidence-gate.sh" }
      ]},
      { "matcher": "Write|Edit|MultiEdit", "hooks": [
        { "type": "command", "command": "bash $HOME/.claude/hooks/skill-router.sh" }
      ]},
      { "matcher": "Agent", "hooks": [
        { "type": "command", "command": "python3 $HOME/.claude/hooks/agent-fanout-model-guard.py" }
      ]}
    ],
    "PostToolUse": [
      { "matcher": "Write|Edit|MultiEdit", "hooks": [
        { "type": "command", "command": "python3 $HOME/.claude/hooks/memory-index-gate.py" }
      ]},
      { "matcher": "Bash|Read|Edit|Write|mcp__.*", "hooks": [
        { "type": "command", "command": "python3 $HOME/.claude/hooks/subagent-context-guard.py", "timeout": 10 }
      ]}
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "bash $HOME/.claude/hooks/session-age-guard.sh" }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "python3 $HOME/.claude/hooks/handoff-guard.py", "timeout": 10 }] },
      { "hooks": [{ "type": "command", "command": "python3 $HOME/.claude/hooks/context-checkpoint-guard.py", "timeout": 10 }] }
    ]
  }
}
```

### Configuration (env vars, all optional)

| Variable | Default | Used by |
|---|---|---|
| `SECRET_SCAN` | `secret-scan` on PATH, else `~/bin/secret-scan` | secret-command-guard, pre-push |
| `PRE_PUSH_HOOK` | `~/.config/git/hooks/pre-push` | push-secret-gate |
| `SLEEP_GUARD_MIN_SECS` | `30` | sleep-poll-guard |
| `CLAUDE_COMMIT_GATE` | `block` (`warn`, `off`) | commit-evidence-gate |
| `CLAUDE_COMMIT_GATE_STALE_MIN` | `120` | commit-evidence-gate |
| `COMMIT_GATE_LOG` | `~/.claude/hooks/commit-gate.log` | commit-evidence-gate |
| `CLAUDE_FIX_GATE` | `block` (`warn`, `off`) | commit-evidence-gate |
| `CLAUDE_POLICY_GATE` / `REPO_CHECKS` | `block` / `~/.claude/repo-checks.json` | commit-evidence-gate |
| `TREE_FINGERPRINT` | `~/.claude/hooks/tree-fingerprint.sh` | commit-evidence-gate, prove-tests |
| `SUBAGENT_CTX_LIMIT` | `250000` | subagent-context-guard |
| `CLAUDE_VISUAL_GATE` | `warn` (`block`, `off`) | commit-evidence-gate |
| `VISUAL_GATE_LOG` | `~/.claude/hooks/visual-gate.log` | commit-evidence-gate |
| `CLAUDE_AGY_GATE` | on (`off`) | agy-review-gate |
| `AGY_REVIEW_STATE` / `AGY_GATE_LOG` | `~/.claude/state/agy-review` / `~/.claude/hooks/agy-review-gate.log` | agy-review, agy-review-gate |
| `HANDOFF_GUARD_LOG` | `~/.claude/hooks/handoff-guard.log` | handoff-guard |
| `CHECKPOINT_ROOT` / `CHECKPOINT_FILE` / `CHECKPOINT_SKIP` / `CHECKPOINT_LOG` | `~/Projects` / `CONTEXT.md` / none / `~/.claude/hooks/context-checkpoint-guard.log` | context-checkpoint-guard |
| `SESSION_GUARD_SIZE_MB` / `_NOTIFY_MB` / `_REWARN_HOURS` | `3` / `8` / `6` | session-age-guard |
| `PROVE_VISUAL_CDP` / `PROVE_VISUAL_LAUNCH` | `http://127.0.0.1:9222` / unset | prove-visual |

Hooks read these from the Claude Code process environment. Set them in the `env` key of `settings.json` or in your shell profile. A prefix on the model's command (`CLAUDE_COMMIT_GATE=off git commit`) reaches git, not the hook, and does nothing.

## The hooks

### sleep-poll-guard

Blocks a Bash command that chains `sleep N` (N >= 30) to another command, such as `sleep 590; tail -3 build.log`. Allows sleeps inside `until`, `while`, and `for VAR in` loops, because a bounded poll loop is the pattern the deny message recommends. Allows sleeps under 30 seconds and commands sent to the background.

Failure: a CLAUDE.md rule claimed the built-in harness blocked chained sleeps. Over two weeks, 53 of 55 chained sleeps succeeded, so the model learned the rule was false. One batch session issued 48 of them, about 7.9 hours of blocked wall clock.

Result: chained sleeps fell from 138 calls in a week to 1. The first version also blocked bounded `for` loops (2 false positives of 3 fires), and the exemption now covers them. The threshold was 10 seconds until 2026-12-26: of 35 blocks in 33 sessions, 18 were pauses of 10 to 25 seconds, where the block and the retry cost about as much time as the pause.

### secret-command-guard

Blocks a Bash command that contains a literal credential: `PGPASSWORD=...`, `user:pass@host` URLs, `token=ghp_...`, PEM private keys. Claude Code saves an approved command verbatim to `settings.local.json`, so a password typed into one command leaks the next time anyone exports or shares that file.

`secret-scan --stdin` makes the decision. It passes placeholders (`$VAR`, `<...>`, `***`), env reads (`os.environ[...]`, `process.env.X`), sed redactions, and localhost URLs. A line containing `secret-scan:allow` passes, and only a human should add that marker.

Failure: three leaks, and an earlier scanner that could not match punctuation-heavy passwords. In its first week the guard denied 5 commands: 1 real key, 1 deliberate test, 1 correct block on fake tokens in a test, and 2 false positives on code that reads a secret from the environment. Those 2 false positives mattered, because the deny message tells the model to read secrets from the environment. The regression cases in `tests/secret-scan-cases/` cover each fix (19 clean lines, 8 dirty lines). One tuning pass opened a hole that let any unquoted end-of-line value through, and the frozen cases caught it: 4 of 10 passed before the fix and 10 of 10 after.

### push-secret-gate and git/pre-push

`git/pre-push` is a global git hook (`core.hooksPath`). It runs `gitleaks` plus `secret-scan` over every outgoing commit, including one that adds a secret and a later commit that deletes it. It prints file names, never values. A human can bypass a confirmed false positive with `SECRET_SCAN_SKIP=1 git push`.

Repos that use husky set a local `core.hooksPath`, which hides the global hook. `push-secret-gate.sh` closes that gap: on any `git push` the model runs in such a repo, it runs the global gate first and denies the push if the gate fails.

### commit-evidence-gate + prove-tests

Blocks `git commit` unless the repo has a `.claude-verified` marker that is under 120 minutes old and records exit 0 and a SHA-256 of real test output. `prove-tests "<cmd>"` runs the tests and writes that marker. The model can still claim tests passed, but the commit stays blocked until `prove-tests` writes a passing run. (Idea from Nick Nisi's WorkOS talk on replacing trust with evidence.)

Commits that change only `.md` or `.txt` files skip the test check: every staged, unstaged, and untracked path must be docs, so one code file anywhere in the tree keeps the gate on. In one week, 9 of about 25 blocks were docs appends, each costing a turn and a full test run.

Escape hatch for repos with no tests: `git commit --no-verify`, stated in the message.

Fixes the header records:
- The stale-evidence message now includes the last proven command, because rediscovering it cost one extra turn in 8 sessions in one week.
- The message says to run `prove-tests` as its own call. `prove-tests ... && git commit` is blocked too, because the hook checks the marker before the command runs.
- The hook resolves the target repo from `cd <dir> &&` or `git -C <dir>`. Before this fix, a commit in one repo was checked against another repo's 166-minute-old marker.

**The evidence must match the code.** `prove-tests` stores a hash of the working tree, and the gate recomputes it. If you edit code after the tests pass, the gate asks for a new run. Staging, committing and doc edits leave the hash unchanged, so several commits can share one run.

**One denial, all failures.** The gate used to stop at its first failed check, and 12 of 14 sessions hit two or three checks on successive retries. It now lists every failed check in one message.

**Fail-first check for fixes.** A `fix:` commit needs `prove-tests --fix "<cmd>"`. That command puts your non-test changes back to `HEAD`, requires the new test to fail, restores your changes, and requires the suite to pass. How often it catches a weak test is unmeasured. `[no-regression-test]` in the message skips the check for config or copy fixes.

**Required checks per repo (opt-in).** Left alone, the model picks its own test command, and some markers recorded only a format check. List what your CI runs in `~/.claude/repo-checks.json`, keyed by GitHub repo name, and the gate rejects evidence that skipped one. `[skip-policy: <why>]` in the message skips it.

```json
{ "my-app": { "require": ["yarn lint", "yarn test"], "run": "yarn lint && yarn test" } }
```

**Deviation line.** Every commit message must carry a `Deviations:` line: `Deviations: none`, or each departure from the plan (scope cut, approach change, shortcut, deferral) with why. An agent that hits friction often switches approach or cuts scope and still reports "done"; the line makes it say so in the commit. The check also runs on `--no-verify` commits, reads messages from `-m` or `-F`, and skips commits whose message it cannot see (editor, `--amend --no-edit`). Each decision, with the deviation text, goes to `COMMIT_GATE_LOG`, so you can see whether the line ever names a real deviation. (Idea from the deviation log in [goose-deuce](https://github.com/SnoobieJunes/goose-deuce).)

**Visual check (opt-in).** In a repo with `.claude/visual.json`, a commit that touches `.tsx/.jsx/.css/.scss/.vue/.html` also needs fresh screenshots from `prove-visual`. `prove-visual` captures light and dark themes at 1280 and 390 px wide, plus a pass with every short label tripled, and writes a hashed marker tied to `HEAD`. The check warns by default. `[no-visual]` in the commit message skips it for type-only edits.

```json
{ "base_url": "http://localhost:3000", "routes": ["/", "/settings"], "stress": true }
```

### agy-review + agy-review-gate

The skill sends the diff to a second model, then has Claude check each finding against the code. The hook blocks `gh pr create` until that review has run on `HEAD` or one of its last 4 parents. Docs-only PRs pass, and `# skip-agy: <why>` in the command skips it with a logged reason.

I took 24 real bugs from repos I work in: Claude-written commits that a later commit fixed. Each reviewer saw only the diff, twice.

| Setup | Bugs caught |
|---|---|
| Gemini (`agy`) alone | 46% |
| Claude alone | 65% |
| Claude twice | 67% |
| Claude + Gemini | 77% |

The precision of the extra findings is unmeasured, so `verdict.sh` keeps a tally on your own code. The script sends your diff and commit messages to Google.

### handoff-guard

A Stop hook. If the last 600 characters of the reply hand the user a step ("Next action:", "reply X and I'll...", "want me to ...?"), it blocks the stop once. The block tells the model to run the step if it is read-only, free, and under 10 minutes, and otherwise to stop without more output. `stop_hook_active` prevents a loop.

Failure: CLAUDE.md said free lookups are never a question for the user, and replies still ended with "say 'check X' and I'll look", which handed the user a 2-minute `git show`. The hook fired 163 times in its first 5 weeks. Each fire goes to a log so you can measure false positives. The fires have not been hand-labeled yet, so its precision is unmeasured.

A later 30-day count found that 98 of 148 blocks only reworded the reply. The hook now lets a reply through when the line asks for approval to send, post, merge, deploy, delete or spend. On those 148 blocks, the change skips 55 of the 98 and also 15 of the 50 that had led to work.

### context-checkpoint-guard

A Stop hook. It reads the session transcript for Write, Edit, MultiEdit and NotebookEdit calls under `CHECKPOINT_ROOT`. If a project folder got changes but its `CONTEXT.md` did not, it blocks the stop once for that project and asks for a short dated entry: state, what it waits on, next step. A `CONTEXT.md` changed by a shell command after the session started also counts. It fires once per project per session, and tells the model to skip the update when the change was trivial.

Failure: CLAUDE.md said every project folder keeps a `CONTEXT.md` updated after significant steps. A count on 2026-11-24 found 59 of 166 project folders with none and 41 more untouched for 30 days, so a session that died mid-task left only its transcript. Hosted agent platforms solve the same problem by checkpointing session state outside the sandbox; this is the local version. Fires go to a log. Its false-positive rate is unmeasured so far.

Two additions from 2026-12-18. When a turn saves the notes, the hook shows "Notes saved: <path>", because the user had typed "update context" 18 times in 28 days and in at least 13 of those the notes were already written. It also blocks once when a merge, PR, deploy or sent message is newer than the project's notes.

### session-age-guard

A UserPromptSubmit hook. Once the main transcript plus subagent transcripts reach 3 MB, it injects an instruction: tell the user the size in the first line of the next reply and recommend `/compact` or a fresh session. Past 8 MB it also sends a macOS notification. It warns at most once per session every 6 hours.

Failures:
- An age threshold (48 h, later 24 h) used the transcript's birth time. Resumed sessions made it fire on 61 of 65 sessions (94%), which was noise. Size fires on 6 of 65 (9%) and caught all three of the most expensive sessions.
- `-gt 15` missed an expensive session that sat at exactly 15 MB. The check uses `-ge` now.
- A stdout note is advisory, and the model absorbed it silently: the guard fired 41 times in one window, and the three sessions it fired in ran 2.7 to 4.8 more days. The text now orders the model to surface it, and the notification goes around the model to the user.

### agent-fanout-model-guard

Counts Agent calls per session that share the same first 60 prompt characters. The 4th call without a `model` is denied, and the message asks the model to choose one. Any explicit choice passes, including the most expensive. Calls 1 to 3 pass, so a pilot batch runs unchanged.

Failure: one session sent 58 helpers the same scoring prompt with no `model`. All 58 ran on Opus and cost $80.44.

### subagent-context-guard

Reads a subagent's own transcript after each tool call. Past 250k tokens it tells the subagent to finish its step, save its state, and return with what is left. It repeats every further 100k tokens and never blocks.

Failure: two background helpers grew to 690k and 665k tokens inside a $133.55 session, and `session-age-guard` speaks only to the main session. In a simulation on 158 helpers from one week, handing off at 250k would cut at most 35% of helper context tokens. Its live effect is unmeasured.

### memory-index-gate

After a write to a `MEMORY.md`, flags a file over 24,000 bytes or an index line over 200 characters. Claude Code loads about the first 24.4 KB of that file. One index had grown to 31.4 KB, so 35 of its lines never reached a session, and no message said so.

### skill-router

An example, not a finished product. A skill's description is a retrieval hint, not a trigger. One skill whose description said "use whenever writing backend code" fired 0 times in 90 days. This hook matches file paths and injects `additionalContext` once per session per rule. It never blocks and costs zero tokens until a path matches.

Sample rules in the file:
- A `.md` file named like `prd`, `spec`, `brief`, or `pitch`: invoke a spec skill and cite real buyer evidence.
- A file under `~/.claude/hooks/`, `~/.claude/skills/*/SKILL.md`, or `settings.json`: name the predicate, the guardrail error, and the rollback.
- A `Write` that creates a new `.tsx/.jsx/.vue/.svelte/.html` file: state the evidence and the success metric before you build.

Replace these with your own skills. Each rule should name the false fire it accepts and a kill condition.

## Tests

```
bash tests/run-all.sh
```

This runs 140 cases: 27 for the secret scanner, 57 for the commit gate and `prove-tests`, and 56 for the other hooks. After you change `secret-scan`, add the line that motivated the change to `clean.txt` or `dirty.enc` (ROT13 plus line reversal; see `run.sh`, so the fake secrets do not trip push protection) before you change the regex.

## Design rules these hooks follow

- A predicate, not a classifier. Every hook here is a regex or a file check, so the regex itself is the ground truth for its behavior.
- Name the guardrail error. Each gate says whether it refuses false passes or false blocks and what each costs. The sleep guard accepts an occasional false block (one retry) to avoid a missed sleep (hours of wall clock).
- Say what to do instead. Every deny message names the working alternative, because a block with no alternative makes the model retry the same command.
- Measure the hook after it ships. The sleep, secret, commit, handoff and session-size hooks all changed after a count of their fires.

## License

MIT
