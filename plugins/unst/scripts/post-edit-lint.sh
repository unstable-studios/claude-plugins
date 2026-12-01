#!/bin/bash
# PostToolUse hook: run linters after Edit/Write on supported file types.
# Exits 0 always — linting is advisory, never blocks.
# Runs synchronously (not async), so a fixer has finished before Claude's next edit and can't
# rewrite the file under it; each fixer gets LINT_SECONDS (default 8, under the hook's
# 10-second timeout) and is killed after that. When a fixer changed the file, Claude is told
# (additionalContext), since the file on disk no longer matches its edit.
set -euo pipefail
LINT_SECONDS=${LINT_SECONDS:-8}

# limited <cmd...>: run cmd, killing it after LINT_SECONDS. No `timeout` on macOS by default.
limited() {
  "$@" &
  local pid=$!
  ( sleep "$LINT_SECONDS"; kill -TERM "$pid" 2>/dev/null; sleep 1; kill -KILL "$pid" 2>/dev/null ) >/dev/null 2>&1 &
  local dog=$!
  wait "$pid" 2>/dev/null || true
  kill "$dog" 2>/dev/null || true
  # Reap it with stderr closed: bash 3.2 otherwise prints "Terminated" into the hook's output.
  wait "$dog" 2>/dev/null || true
}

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
# The lint root is the one repo between the file and the folder (the folder itself included),
# and only when its origin is an org repo on GitHub (unstable-studios or mkhnsn). Skipped: no
# repo (a loose file), two or more (a repo nested in a repo, such as a submodule or a vendored
# clone), any other origin or none, and CI, where non-interactive sessions trust the folder
# without a dialog. The origin is what the repo's own config says: this keeps third-party clones
# out, not a checkout that was set up to pass as an org repo.
org_origin='^(https://github\.com/|ssh://git@github\.com/|git@github\.com:)(unstable-studios|mkhnsn)/[A-Za-z0-9._-]+(\.git)?/?$'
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
    if [[ ${#repos[@]} -eq 1 ]]; then
      # git's own repo search must stop at that repo: an invalid .git (an empty folder) would
      # make it walk up to an enclosing repo and report that one's origin. So the search can't
      # go above the repo's parent, inherited GIT_DIR / GIT_WORK_TREE / GIT_CONFIG_* are
      # dropped, and the repo git finds must be this one.
      clean_env=(-u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_NAMESPACE)
      for v in $(compgen -e); do
        case "$v" in GIT_CONFIG*) clean_env+=(-u "$v") ;; esac
      done
      repo_git() {
        env "${clean_env[@]}" GIT_CEILING_DIRECTORIES="$(dirname "${repos[0]}")" \
          git -c core.fsmonitor=false -C "${repos[0]}" "$@" 2>/dev/null
      }
      # At the work tree's top: inside a work tree with an empty prefix. (Comparing paths
      # would trip on case differences on a case-insensitive volume.)
      where=$(repo_git rev-parse --is-inside-work-tree --show-prefix) || where=""
      if [[ "$where" == "true" ]]; then
        origin=$(repo_git remote get-url origin) || origin=""
        [[ "$origin" =~ $org_origin ]] && lint_root="${repos[0]}"
      fi
    fi
  fi
fi

ext="${file##*.}"
before=$(cksum <"$file" 2>/dev/null) || before=""
fixer=""

case "$ext" in
  ts|tsx|js|jsx|mjs|cjs)
    # The lint root's own eslint only, run from the lint root; no npx fallback.
    if [[ -n "$lint_root" && -x "$lint_root/node_modules/.bin/eslint" ]]; then
      fixer="eslint --fix"
      limited bash -c 'cd "$1" && exec "$1/node_modules/.bin/eslint" --no-error-on-unmatched-pattern --fix "$2"' _ "$lint_root" "$file_real" >/dev/null 2>&1
    fi
    ;;
  py)
    if command -v ruff >/dev/null 2>&1; then
      fixer="ruff check --fix"
      limited ruff check --fix "$file" >/dev/null 2>&1
    fi
    ;;
  rs)
    if command -v rustfmt >/dev/null 2>&1; then
      fixer="rustfmt"
      limited rustfmt --edition 2021 "$file" >/dev/null 2>&1
    fi
    ;;
  go)
    if command -v gofmt >/dev/null 2>&1; then
      fixer="gofmt -w"
      limited gofmt -w "$file" >/dev/null 2>&1
    fi
    ;;
  sh|bash|zsh)
    if command -v shfmt >/dev/null 2>&1; then
      fixer="shfmt -w"
      limited shfmt -w "$file" >/dev/null 2>&1
    fi
    ;;
esac

after=$(cksum <"$file" 2>/dev/null) || after=""
if [[ -n "$fixer" && -n "$before" && "$after" != "$before" ]]; then
  jq -cn --arg c "post-edit-lint: $fixer changed $file after this edit, so the file on disk differs from the edit's result." \
    '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
fi
exit 0
