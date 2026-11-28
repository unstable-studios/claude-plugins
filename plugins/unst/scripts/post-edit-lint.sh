#!/bin/bash
# PostToolUse hook: run linters after Edit/Write on supported file types.
# Exits 0 always — linting is advisory, never blocks.
set -euo pipefail

input=$(cat)
tool=$(echo "$input" | jq -r '.tool_name // ""')
file=$(echo "$input" | jq -r '.tool_input.file_path // ""')

# Only act on Edit and Write
[[ "$tool" == "Edit" || "$tool" == "Write" ]] || exit 0
[[ -n "$file" && -f "$file" ]] || exit 0

# Project-local linters (node_modules/.bin) run only for a file inside the session's project
# (CLAUDE_PROJECT_DIR), and only the project's own copy, from its root. A hook runs without a
# permission prompt, so editing a file in some other checkout mustn't run that checkout's code.
# The check is on resolved paths, not git: a planted .git file or core.worktree can make git
# report the session's root for a file elsewhere. A symlinked file is never trusted.
session_root=""
if [[ -n "${CLAUDE_PROJECT_DIR:-}" && ! -L "$file" ]]; then
  session_root=$(cd "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P) || session_root=""
  file_dir=$(cd "$(dirname "$file")" 2>/dev/null && pwd -P) || file_dir=""
  file_real="$file_dir/$(basename "$file")"
  [[ -n "$session_root" && -n "$file_dir" && "$file_real" == "$session_root/"* ]] || session_root=""
  # Skip files in a repo nested in the project (a submodule, a vendored or fixture clone):
  # ESLint looks up eslint.config.* from the file's directory, and that config is JS.
  d="$file_dir"
  while [[ -n "$session_root" && "$d" != "$session_root" && "$d" == "$session_root/"* ]]; do
    [[ -e "$d/.git" ]] && session_root=""
    d=$(dirname "$d")
  done
fi

ext="${file##*.}"

case "$ext" in
  ts|tsx|js|jsx|mjs|cjs)
    # The session project's own eslint only; no npx fallback.
    if [[ -n "$session_root" && -x "$session_root/node_modules/.bin/eslint" ]]; then
      (cd "$session_root" && "$session_root/node_modules/.bin/eslint" --no-error-on-unmatched-pattern --fix "$file_real") 2>/dev/null || true
    fi
    ;;
  py)
    if command -v ruff >/dev/null 2>&1; then
      ruff check --fix "$file" 2>/dev/null || true
    fi
    ;;
  rs)
    if command -v rustfmt >/dev/null 2>&1; then
      rustfmt --edition 2021 "$file" 2>/dev/null || true
    fi
    ;;
  go)
    if command -v gofmt >/dev/null 2>&1; then
      gofmt -w "$file" 2>/dev/null || true
    fi
    ;;
  sh|bash|zsh)
    if command -v shfmt >/dev/null 2>&1; then
      shfmt -w "$file" 2>/dev/null || true
    fi
    ;;
esac

exit 0
