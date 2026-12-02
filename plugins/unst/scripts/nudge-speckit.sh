#!/bin/bash
# PreToolUse hook: tell Claude when a repo has no specs yet (spec-kit).
# Advisory only — always exits 0. The nudge goes to Claude as PreToolUse additionalContext
# (JSON on stdout; Claude never sees stderr from a hook that exits 0). Silent if specs exist or
# .specifyignore is present, and in CI (CI set), where nobody reads the nudge. Each nudge goes
# out once per session: a marker named after the hook input's session_id, under
# ${TMPDIR}/unst-nudge-speckit, stops repeats (no session_id: no marker, every time).
set -euo pipefail

[[ -z "${CI:-}" ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# nudge <kind> <text>: hand the text to Claude as context for this tool call, once per session
# and kind.
nudge() {
  if [[ "$session" =~ ^[A-Za-z0-9_-]+$ ]]; then
    local dir="${TMPDIR:-/tmp}"
    dir="${dir%/}/unst-nudge-speckit"
    [[ -e "$dir/$session.$1" ]] && return 0
    { mkdir -p "$dir" && : > "$dir/$session.$1"; } 2>/dev/null || true
  fi
  jq -n --arg c "$2" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $c}}'
}

input=$(cat)
session=$(echo "$input" | jq -r '.session_id // ""')
tool=$(echo "$input" | jq -r '.tool_name // ""')

# Only act on code-modifying tools
case "$tool" in
  Edit|Write) ;;
  *) exit 0 ;;
esac

# Get the file path being edited/written
file_path=$(echo "$input" | jq -r '.tool_input.file_path // .tool_input.path // ""')
[[ -n "$file_path" ]] || exit 0

# Find the git root for this file
dir=$(dirname "$file_path")
git_root=$(cd "$dir" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || exit 0

# Opt-out: .specifyignore at repo root silences the nudge
[[ -f "$git_root/.specifyignore" ]] && exit 0

specify_dir="$git_root/.specify"

# Features live in specs/<NNN-name>/ (.specify/memory only holds the constitution).
if [[ -d "$specify_dir" ]]; then
  if [[ -n "$(ls -A "$git_root/specs" 2>/dev/null)" ]]; then
    # Specs exist — no nudge needed
    exit 0
  fi

  # .specify/ exists but no specs written yet — nudge to write specs
  nudge specify "spec-kit: This repo has .specify/ but no specs under specs/; /speckit-specify drafts one. A .specifyignore file at the repo root turns this note off."
  exit 0
fi

# No .specify/ at all — nudge to try spec-kit
nudge init "spec-kit: This repo doesn't use spec-kit (no .specify/). \`specify init --here --integration claude\` sets it up; its commands are /speckit-<name>, e.g. /speckit-plan. A .specifyignore file at the repo root turns this note off."
exit 0
