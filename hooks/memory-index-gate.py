#!/usr/bin/env python3
"""memory-index-gate: PostToolUse hook on Write|Edit (added 2026-11-16).

WHY: MEMORY.md grew to 31.4 KB against the 24.4 KB load limit, so 35 index lines never
reached a session and nothing said so. After any write to a MEMORY.md, exit 2 if the file
is over 24,000 bytes or any index line is over 200 characters.
ROLLBACK: remove the PostToolUse entry for memory-index-gate.py from ~/.claude/settings.json.
"""
import json, os, sys

p = json.load(sys.stdin)
path = (p.get("tool_input") or {}).get("file_path", "")
if os.path.basename(path) != "MEMORY.md" or not os.path.exists(path):
    sys.exit(0)
raw = open(path, encoding="utf-8").read()
size = len(raw.encode("utf-8"))
long_lines = [i + 1 for i, l in enumerate(raw.splitlines()) if len(l) > 200]
problems = []
if size > 24000:
    problems.append(f"{path} is {size} bytes; the load limit is about 24,400, so lines past it "
                    "never load. Shorten or merge index entries (detail goes in the topic file).")
if long_lines:
    problems.append(f"Index lines over 200 characters: {long_lines[:10]}. Keep each to one short hook.")
if problems:
    print("memory-index-gate:\n  " + "\n  ".join(problems), file=sys.stderr)
    sys.exit(2)
