#!/bin/bash
# PreToolUse hook (Bash): ask before committing or pushing on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
#
# It judges each `git commit` and `git push` in the command where it runs, not where the
# session is: a `cd`/`pushd` or `git -C`/`--work-tree`/`--git-dir` earlier in the command
# moves it, a `git checkout`/`git switch` to a branch earlier in the command sets its
# branch, and a push that names its branches (`git push origin feat/x`, `--delete feat/x`)
# is judged by those names. Wrappers (`env`, `sudo`, `command`, `timeout 60`, `if`, ...) are
# looked through. Heredoc bodies, quoted text (commit messages, PR bodies) and redirections
# are not commands. A directory named by a shell variable other than HOME is left to auto
# mode, as is a repo with no commits yet.
# bash 3.2 (macOS): no associative arrays, and no `set -u` (an empty "${a[@]}" is unbound).
# Never blocks on its own failure: any error exits 0 with no output.
set -o pipefail

input=$(cat 2>/dev/null) || exit 0
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
base=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || base=""
[[ -n "$base" && -d "$base" ]] || base=$PWD
# Cheap exit for the common case.
grep -qE 'git.*(commit|push)' <<<"$command" || exit 0

# 1. Join `\` line continuations. 2. Drop heredoc bodies (`<<EOF`, `<<-'EOF'`; not `<<<`
# here-strings or `$((1<<n))`). 3. Quoted spans, which may cross lines: kept without quotes
# when they hold no whitespace, so `cd "$HOME/x"` still resolves, else replaced by Q, so a
# message can't read as a command. 4. Drop redirections (`2>&1`, `>/tmp/x`, `&>log`).
# 5. One simple command per line: split on && || ; | & ( ) { } and newlines.
segments=$(printf '%s\n' "$command" | perl -0777 -pe '
  s/\\\n/ /g;
  my $out = ""; my $skip = "";
  for my $l (split /(?<=\n)/) {
    if ($skip ne "") { $skip = "" if $l =~ /^\t*\Q$skip\E[ \t]*\n?$/; next }
    $out .= $l;
    $skip = $1 if $l =~ /(?:^|[^<])<<-?[ \t]*["\x27]?([A-Za-z_][A-Za-z_0-9]*)/ && $l !~ /\$\(\([^)]*<<\Q$1\E/;
  }
  $_ = $out;
  s/"((?:[^"\\]|\\.)*)"|\x27([^\x27]*)\x27/my $s = defined $1 ? $1 : $2; $s =~ m{\s} ? "Q" : $s/ge;
  s/[0-9]*[<>]&[0-9-]+|&>>?\s*\S+|[0-9]*(?:>>?|<)\s*\S+//g;
  s/&&|\|\||[;|&(){}]/\n/g;
' 2>/dev/null) || exit 0

resolve() { # resolve <dir> <path>: absolute path, or empty when it can't be known. A literal
  # path that doesn't exist yet (`mkdir -p x && cd x`) resolves to its nearest existing parent.
  local p="$2"
  p=${p/#\~/$HOME}; p=${p//\$\{HOME\}/$HOME}; p=${p//\$HOME/$HOME}
  [[ "$p" == *'$'* || "$p" == *'`'* || -z "$p" ]] && return 0
  [[ "$p" == /* ]] || p="$1/$p"
  while [[ ! -d "$p" && "$p" == */* ]]; do p=${p%/*}; done
  (cd "${p:-/}" 2>/dev/null && pwd -P) || true
}
is_main() { [[ "$1" == main || "$1" == master ]]; }
g() { git -C "$gdir" ${gitdir:+--git-dir="$gitdir"} "$@" 2>/dev/null; }

dir=$base prev=$base
sw_dir="" sw_branch=""   # the last checkout/switch earlier in this command (bash 3.2: no maps)
hit=""
while IFS= read -r seg; do
  read -ra w <<<"$seg" || continue
  # Look through keywords, assignments and wrappers to the command itself.
  while ((${#w[@]})); do
    case "${w[0]}" in
      do|then|else|elif|if|while|until|!|time|command|builtin|exec|nohup|sudo|env|nice|xargs) w=("${w[@]:1}") ;;
      timeout) w=("${w[@]:2}") ;;
      -*|[A-Za-z_]*=*) w=("${w[@]:1}") ;;   # options of a wrapper, VAR=x
      *) break ;;
    esac
  done
  ((${#w[@]})) || continue
  case "${w[0]}" in
    cd|pushd) prev=$dir; [[ -n "$dir" ]] && dir=$(resolve "$dir" "${w[1]:-$HOME}"); continue ;;
    popd) dir=$prev; continue ;;
    git|*/git) ;;
    *) continue ;;
  esac
  # git's own options before the subcommand.
  gdir=$dir gitdir="" i=1
  while ((i < ${#w[@]})); do
    case "${w[i]}" in
      -C|--work-tree) [[ -n "$gdir" ]] && gdir=$(resolve "$gdir" "${w[i+1]}"); i=$((i+2)) ;;
      --work-tree=*) [[ -n "$gdir" ]] && gdir=$(resolve "$gdir" "${w[i]#*=}"); i=$((i+1)) ;;
      --git-dir) gitdir=$(resolve "$gdir" "${w[i+1]}"); [[ -n "$gitdir" ]] || gdir=""; i=$((i+2)) ;;
      --git-dir=*) gitdir=$(resolve "$gdir" "${w[i]#*=}"); [[ -n "$gitdir" ]] || gdir=""; i=$((i+1)) ;;
      -c|--namespace|--exec-path|--super-prefix|--config-env) i=$((i+2)) ;;
      -*) i=$((i+1)) ;;
      *) break ;;
    esac
  done
  sub=${w[i]}; args=("${w[@]:i+1}")
  [[ -n "$gdir" ]] || continue
  case "$sub" in
    checkout|switch)
      # A branch only: the value of -b/-B/-c/-C/--orphan, the branch -t makes from a remote
      # one, or a word naming main/master or a local or remote branch, with no `--` paths.
      new="" track="" word="" paths=""
      for ((j = 0; j < ${#args[@]}; j++)); do
        a=${args[j]}
        case "$a" in
          -b|-B|-c|-C|--orphan) new=${args[j+1]}; j=$((j+1)) ;;
          -t|--track) track=1 ;;
          -d|--detach) new="(detached)" ;;
          --) paths=1; break ;;
          -*) ;;
          *) [[ -z "$word" ]] && word=$a ;;
        esac
      done
      if [[ -n "$new" ]]; then sw_dir=$gdir sw_branch=$new
      elif [[ -n "$track" && -n "$word" ]]; then sw_dir=$gdir sw_branch=${word#*/}
      elif [[ -n "$word" && -z "$paths" ]] &&
        { is_main "$word" || g show-ref -q --verify "refs/heads/$word" || g for-each-ref --format=x "refs/remotes/*/$word" | grep -q x; }; then
        sw_dir=$gdir sw_branch=$word
      fi ;;
    commit|push)
      g rev-parse -q --verify HEAD >/dev/null || continue
      if [[ "$sw_dir" == "$gdir" ]]; then current=$sw_branch; else current=$(g branch --show-current); fi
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
      if [[ -n "$all" ]]; then hit=main; break; fi
      if ((${#pos[@]} < 2)); then
        [[ -z "$delete" ]] && is_main "$current" && { hit=$current; break; }
        continue
      fi
      for r in "${pos[@]:1}"; do
        r=${r#+}; dst=${r##*:}
        [[ "$dst" == HEAD || "$dst" == @ ]] && dst=$current
        dst=${dst#refs/heads/}
        is_main "$dst" && { hit=$dst; break 2; }
      done ;;
  esac
done <<<"$segments"

if [[ -n "$hit" ]]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"On %s. Commit on a branch instead (<type>/<short-description>), or confirm."}}\n' "$hit"
fi
exit 0
