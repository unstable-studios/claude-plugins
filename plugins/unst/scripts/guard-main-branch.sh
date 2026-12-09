#!/bin/bash
# PreToolUse hook (Bash): ask before committing or pushing on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
#
# It judges each `git commit` and `git push` in the command where it runs, not where the
# session is: a `cd` or `git -C` earlier in the command moves it, a `git checkout -b` or
# `git switch` earlier in the command sets its branch, and a push that names its branches
# (`git push origin feat/x`, `--delete feat/x`) is judged by those names. Heredoc bodies and
# quoted text (commit messages, PR bodies) are not commands. A directory it can't resolve
# (a shell variable other than HOME) is left to auto mode, as is a repo with no commits yet.
# Never blocks on its own failure: any error exits 0 with no output.
set -uo pipefail

input=$(cat 2>/dev/null) || exit 0
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
base=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || base=""
[[ -n "$base" && -d "$base" ]] || base=$PWD
# Cheap exit for the common case.
grep -qE 'git.*(commit|push)' <<<"$command" || exit 0

# Drop heredoc bodies; then quoted spans: kept (without quotes) when they hold no space,
# so `cd "$HOME/x"` still resolves, otherwise replaced by Q, so a message can't match.
text=$(awk '
  skip != "" { if ($0 ~ "^[ \t]*" skip "[ \t]*$") skip = ""; next }
  { print
    if (match($0, /<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z_0-9]*/)) {
      d = substr($0, RSTART, RLENGTH); gsub(/^<<-?[ \t]*["\047]?/, "", d); skip = d } }
' <<<"$command" | perl -pe 's/"([^"]*)"|\x27([^\x27]*)\x27/my $s = defined $1 ? $1 : $2; $s =~ m{\s} ? "Q" : $s/ge') || exit 0

# One simple command per line: split on && || ; | ( ) { } and newlines.
segments=$(perl -pe 's/&&|\|\||[;|(){}]/\n/g' <<<"$text") || exit 0

resolve() { # resolve <dir> <path>: absolute path, or empty when it can't be known
  local p="$2"
  p=${p/#\~/$HOME}; p=${p//\$\{HOME\}/$HOME}; p=${p//\$HOME/$HOME}
  [[ "$p" == *'$'* || "$p" == *'`'* || -z "$p" ]] && return 0
  [[ "$p" == /* ]] || p="$1/$p"
  (cd "$p" 2>/dev/null && pwd -P) || true
}
is_main() { [[ "$1" == main || "$1" == master ]]; }

dir=$base
sw_dir="" sw_branch=""   # the last checkout/switch earlier in this command (bash 3.2: no maps)
hit=""
while IFS= read -r seg; do
  read -ra w <<<"$seg" || continue
  # Leading keywords and assignments: for/while bodies, `!`, `VAR=x cmd`.
  while ((${#w[@]})) && [[ "${w[0]}" =~ ^(do|then|else|elif|!|time|[A-Za-z_][A-Za-z_0-9]*=.*)$ ]]; do w=("${w[@]:1}"); done
  ((${#w[@]})) || continue
  case "${w[0]}" in
    cd) [[ -n "$dir" ]] && dir=$(resolve "$dir" "${w[1]:-$HOME}"); continue ;;
    git) ;;
    *) continue ;;
  esac
  # git's own options before the subcommand.
  gdir=$dir i=1
  while ((i < ${#w[@]})); do
    case "${w[i]}" in
      -C) [[ -n "$gdir" ]] && gdir=$(resolve "$gdir" "${w[i+1]:-}"); i=$((i+2)) ;;
      -c) i=$((i+2)) ;;
      -*) i=$((i+1)) ;;
      *) break ;;
    esac
  done
  sub=${w[i]:-}; args=("${w[@]:i+1}")
  [[ -n "$gdir" ]] || continue
  case "$sub" in
    checkout|switch)
      for a in "${args[@]}"; do
        case "$a" in --) break ;; -*) ;; *) sw_dir=$gdir sw_branch=$a; break ;; esac
      done ;;
    commit|push)
      git -C "$gdir" rev-parse -q --verify HEAD >/dev/null 2>&1 || continue
      if [[ "$sw_dir" == "$gdir" ]]; then current=$sw_branch; else current=$(git -C "$gdir" branch --show-current 2>/dev/null); fi
      if [[ "$sub" == commit ]]; then
        is_main "$current" && { hit=$current; break; }
        continue
      fi
      # push: remote, then refspecs; --delete names branches; -o/--repo take a value.
      pos=() delete="" all=""
      for ((j = 0; j < ${#args[@]}; j++)); do
        case "${args[j]}" in
          -d|--delete) delete=1 ;;
          --all|--mirror|--branches) all=1 ;;
          -o|--push-option|--repo|--receive-pack|--exec) j=$((j+1)) ;;
          -*) ;;
          *) pos+=("${args[j]}") ;;
        esac
      done
      refs=("${pos[@]:1}")
      if [[ -n "$all" ]]; then hit=$current; break; fi
      if ((${#refs[@]} == 0)); then
        [[ -z "$delete" ]] && is_main "$current" && { hit=$current; break; }
        continue
      fi
      for r in "${refs[@]}"; do
        r=${r#+}; dst=${r##*:}; [[ "$r" == *:* ]] || dst=$r
        [[ "$dst" == HEAD ]] && dst=$current
        dst=${dst#refs/heads/}
        is_main "$dst" && { hit=$dst; break 2; }
      done ;;
  esac
done <<<"$segments"

if [[ -n "$hit" ]]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"On %s. Commit on a branch instead (<type>/<short-description>), or confirm."}}\n' "$hit"
fi
exit 0
