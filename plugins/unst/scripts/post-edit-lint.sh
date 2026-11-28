#!/bin/bash
# PostToolUse hook: run linters after Edit/Write on supported file types.
# Exits 0 always — linting is advisory, never blocks.
set -euo pipefail

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
tool=$(echo "$input" | jq -r '.tool_name // ""')
file=$(echo "$input" | jq -r '.tool_input.file_path // ""')

# Only act on Edit and Write
[[ "$tool" == "Edit" || "$tool" == "Write" ]] || exit 0
[[ -n "$file" && -f "$file" ]] || exit 0

# Project-local eslint (node_modules/.bin, and its eslint.config.*, which is JS) runs without a
# permission prompt, so it runs only for a file inside the session's folder (CLAUDE_PROJECT_DIR),
# checked on resolved paths, not git: a planted .git file or core.worktree can make git report
# the folder for a file elsewhere. A symlinked file is never trusted, and a file whose resolved
# path leaves the folder is skipped (sweep worktrees under ~/.cache/sweep, for one).
# The lint root is the one repo between the file and the folder (the folder itself included):
# the folder when there's none (a project without git), that repo when there's one (a session
# started in ~/src), and nothing when there are two or more (a repo nested in a repo, such as a
# submodule or a vendored clone). Skipped in CI: non-interactive sessions trust the folder
# without a dialog.
lint_root=""
if [[ -z "${CI:-}" && -n "${CLAUDE_PROJECT_DIR:-}" && ! -L "$file" ]]; then
  trusted=$(cd "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P) || trusted=""
  file_dir=$(cd "$(dirname "$file")" 2>/dev/null && pwd -P) || file_dir=""
  file_real="$file_dir/$(basename "$file")"
  if [[ -n "$trusted" && -n "$file_dir" && "$file_real" == "$trusted/"* ]]; then
    repos=()
    d="$file_dir"
    while [[ "$d" == "$trusted" || "$d" == "$trusted/"* ]]; do
      [[ -e "$d/.git" ]] && repos+=("$d")
      [[ "$d" == "$trusted" ]] && break
      d=$(dirname "$d")
    done
    case ${#repos[@]} in
      0) lint_root="$trusted" ;;
      1) lint_root="${repos[0]}" ;;
    esac
  fi
fi

ext="${file##*.}"

case "$ext" in
  ts|tsx|js|jsx|mjs|cjs)
    # The lint root's own eslint only, run from the lint root; no npx fallback.
    if [[ -n "$lint_root" && -x "$lint_root/node_modules/.bin/eslint" ]]; then
      (cd "$lint_root" && "$lint_root/node_modules/.bin/eslint" --no-error-on-unmatched-pattern --fix "$file_real") 2>/dev/null || true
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
