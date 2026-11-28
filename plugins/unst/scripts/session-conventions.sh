#!/bin/bash
# SessionStart hook: add the studio conventions (skills/conventions/SKILL.md, without its
# frontmatter) to the session's context as hookSpecificOutput.additionalContext.
# Claude Code caps additionalContext at 10,000 characters; tests/session-conventions.test.sh
# keeps the file under that. Never blocks a session: any failure exits 0 with no output.
set -uo pipefail

root="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
file="$root/skills/conventions/SKILL.md"
[[ -f "$file" ]] || exit 0

# Everything after the closing --- of the frontmatter.
body=$(awk 'f >= 2 { print; next } /^---$/ { f++ }' "$file")
[[ -n "$body" ]] || exit 0

if command -v jq >/dev/null 2>&1; then
  jq -n --arg ctx "$body" \
    '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $ctx}}'
else
  # Without jq, plain stdout from a SessionStart hook is added to the context as well.
  printf '%s\n' "$body"
fi
exit 0
