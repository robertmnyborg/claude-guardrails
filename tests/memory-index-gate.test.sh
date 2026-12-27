#!/bin/bash
H="$(cd "$(dirname "$0")/.." && pwd)/hooks/memory-index-gate.py"; T=$(mktemp -d)
run() { printf '{"tool_input":{"file_path":"%s"}}' "$1" | python3 "$H" >/dev/null 2>&1; echo $?; }
want() { [ "$2" = "$3" ] && echo "ok  $1" || echo "FAIL $1 (exit $2, want $3)"; }
echo '- [A](a.md) short' > "$T/MEMORY.md";                   want "small index passes" "$(run "$T/MEMORY.md")" 0
python3 -c "print('- ' + 'x'*220)" > "$T/MEMORY.md";         want "long line blocks" "$(run "$T/MEMORY.md")" 2
python3 -c "print('- short line\n' * 2000)" > "$T/MEMORY.md"; want "oversized index blocks" "$(run "$T/MEMORY.md")" 2
python3 -c "print('x'*30000)" > "$T/notes.md";              want "other files pass" "$(run "$T/notes.md")" 0
rm -rf "$T"
