#!/bin/bash
# PostToolUse hook: run linters after Edit/Write on supported file types.
# Exits 0 always — linting is advisory, never blocks.
# Runs synchronously (not async), so a fixer has finished before Claude's next edit and can't
# rewrite the file under it. Each fixer runs in its own process group (through perl's setpgrp,
# on macOS and Linux). LINT_SECONDS after the hook started (1-7, default 7) the whole group
# gets TERM, and KILL a second later, so a wrapper that spawns the real fixer can't leave it
# running, and the hook ends within about 8-9 s, under its 10-second timeout. If the hook
# itself is stopped, it kills the group on the way out. Claude is told (additionalContext)
# when a fixer changed the file, since the file on disk no longer matches its edit, or when a
# fixer was stopped.
set -euo pipefail
SECONDS=0   # bash would start from an exported SECONDS
LINT_SECONDS=${LINT_SECONDS:-7}
case "$LINT_SECONDS" in "" | *[!0-9]*) LINT_SECONDS=7 ;; esac
LINT_SECONDS=$((10#$LINT_SECONDS))
if (( LINT_SECONDS < 1 )); then LINT_SECONDS=1; fi
if (( LINT_SECONDS > 7 )); then LINT_SECONDS=7; fi

FIXER="" DOG="" MARK="" KILLED=0
cleanup() {
  if [[ -n "$FIXER" ]]; then kill -KILL -- "$FIXER" 2>/dev/null || true; fi
  if [[ -n "$DOG" ]]; then kill -TERM "$DOG" 2>/dev/null || true; fi
  if [[ -n "$MARK" ]]; then rm -f "$MARK"; fi
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# limited <cmd...>: run cmd in its own process group, killing the group LINT_SECONDS after the
# hook started (there's no `timeout` on macOS). Sets KILLED=1 when the fixer was stopped. When
# the budget is already spent, the fixer doesn't run and nothing is said.
limited() {
  local pid rc=0 budget=$(( LINT_SECONDS - SECONDS ))
  KILLED=0
  if (( budget <= 0 )); then return 0; fi
  MARK=$(mktemp "${TMPDIR:-/tmp}/post-edit-lint.XXXXXX") || MARK=""
  if command -v perl >/dev/null 2>&1; then
    perl -e 'setpgrp(0, 0); exec { $ARGV[0] } @ARGV or exit 127' -- "$@" &
    pid=$!; FIXER="-$pid"   # its own group: kill -- -pid reaches every process in it
  else
    "$@" &
    pid=$!; FIXER="$pid"
  fi
  # The watchdog kills its own sleep when it's told to stop. It must not stop at the first
  # failed command (set -e is inherited), and it marks a stop only when TERM reached a live
  # fixer, so one that finished at the deadline isn't reported as stopped.
  (
    set +eu
    s=""
    trap 'kill "$s" 2>/dev/null; exit 0' TERM
    sleep "$budget" & s=$!; wait "$s"
    if kill -TERM -- "$FIXER" 2>/dev/null || kill -TERM "$pid" 2>/dev/null; then
      if [[ -n "$MARK" ]]; then echo stopped > "$MARK"; fi
    fi
    sleep 1 & s=$!; wait "$s"
    kill -KILL -- "$FIXER" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  DOG=$!
  wait "$pid" 2>/dev/null || rc=$?
  # Whatever the fixer left behind in its group goes too.
  kill -KILL -- "$FIXER" 2>/dev/null || true
  kill -TERM "$DOG" 2>/dev/null || true
  # Reap it with stderr closed: bash 3.2 otherwise prints "Terminated" into the hook's output.
  wait "$DOG" 2>/dev/null || true
  # Stopped: the watchdog's TERM reached it and it died of a signal.
  if [[ -n "$MARK" && -s "$MARK" ]] && (( rc > 128 )); then KILLED=1; fi
  if [[ -n "$MARK" ]]; then rm -f "$MARK"; fi
  FIXER="" DOG="" MARK=""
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
msg=""
if [[ -n "$fixer" && "$KILLED" == 1 ]]; then
  msg="post-edit-lint: $fixer was stopped $LINT_SECONDS s after the hook started; $file was not linted."
elif [[ -n "$fixer" && -n "$before" && "$after" != "$before" ]]; then
  msg="post-edit-lint: $fixer changed $file after this edit, so the file on disk differs from the edit's result."
fi
if [[ -n "$msg" ]]; then
  jq -cn --arg c "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
fi
exit 0
