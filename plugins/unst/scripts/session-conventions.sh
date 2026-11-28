#!/bin/bash
# SessionStart and SubagentStart hook: add the studio conventions (skills/conventions/SKILL.md,
# without its frontmatter) to the context as hookSpecificOutput.additionalContext. SessionStart
# reaches the main conversation only; subagents get the text through SubagentStart.
# Claude Code caps additionalContext at 10,000 characters; tests/hooks.test.sh checks the
# file stays under it. Never blocks a session: any failure exits 0 with no output.
set -uo pipefail

root="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
file="$root/skills/conventions/SKILL.md"
[[ -f "$file" ]] || exit 0

# Everything after the closing --- of the frontmatter.
body=$(awk 'f >= 2 { print; next } /^---$/ { f++ }' "$file")
[[ -n "$body" ]] || exit 0

input=$(cat 2>/dev/null) || input=""

if command -v jq >/dev/null 2>&1; then
  # The event this hook answers, from its input; SessionStart when the input doesn't say.
  event=$(jq -r '.hook_event_name // empty' <<<"$input" 2>/dev/null) || event=""
  case "$event" in
    SessionStart|SubagentStart) ;;
    *) event=SessionStart ;;
  esac
  jq -n --arg event "$event" --arg ctx "$body" \
    '{hookSpecificOutput: {hookEventName: $event, additionalContext: $ctx}}'
else
  # Without jq (the README lists it as required), SessionStart still adds plain stdout to the
  # context; SubagentStart doesn't, so subagents go without.
  printf '%s\n' "$body"
fi
exit 0
