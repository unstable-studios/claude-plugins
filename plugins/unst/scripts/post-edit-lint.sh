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

# Project root, for project-local linters (node_modules/.bin). A hook runs without a
# permission prompt, so a project's own binaries run only for files in the session's project
# (CLAUDE_PROJECT_DIR): editing a file in some other checkout mustn't run that checkout's code.
project_root=$(cd "$(dirname "$file")" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || project_root=""
if [[ -n "$project_root" ]]; then
  project_root=$(cd "$project_root" 2>/dev/null && pwd -P) || project_root=""
  session_root=""
  [[ -n "${CLAUDE_PROJECT_DIR:-}" ]] && session_root=$(cd "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P) || true
  [[ -n "$session_root" && "$project_root" == "$session_root" ]] || project_root=""
fi

ext="${file##*.}"

case "$ext" in
  ts|tsx|js|jsx|mjs|cjs)
    if [[ -n "$project_root" ]]; then
      # The project's own eslint only; no npx fallback.
      if [[ -x "$project_root/node_modules/.bin/eslint" ]]; then
        "$project_root/node_modules/.bin/eslint" --no-error-on-unmatched-pattern --fix "$file" 2>/dev/null || true
      fi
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
