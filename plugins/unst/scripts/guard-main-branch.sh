#!/bin/bash
# PreToolUse hook (Bash): ask before committing or pushing on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
#
# It checks the repo each git command targets, not just the hook's working directory:
# - git is any command word whose last path part is `git` (`git`, `/usr/bin/git`), after
#   NAME=value assignments, `env`, `command`, `exec`, `time`, `nohup` and `sudo`;
# - global options before the subcommand are skipped (`--no-pager`, `-c k=v`, ...);
#   `-C <dir>` (repeated ones compose), `--git-dir`, `--work-tree` and GIT_DIR /
#   GIT_WORK_TREE assignments pick the repo;
# - `cd`/`pushd` move the commands after them (`cd x && git commit`, `cd x; git push`);
#   a `( ... )` subshell keeps its `cd` to itself; `$( ... )`, backticks and
#   `bash -c '...'` (sh, zsh) are read as commands of their own.
# When the target can't be known without running something (a `$VAR` or `$(...)` in a path,
# `cd -`, `popd`), it asks. Not covered: git aliases (`git ci`), shell functions, eval, and
# scripts or programs that run git themselves (make, npm scripts, xargs, find -exec).
# Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# Nothing that could be a commit or push: done.
case "$command" in *git*) ;; *) exit 0 ;; esac
case "$command" in *commit*|*push*) ;; *) exit 0 ;; esac

DYN=$'\x01dynamic'   # stands for a directory only the shell could work out

# ---- tokenize <command> ----
# Fills TOK/TYP: words (w), separators (o: ";", "(", ")") and command substitutions (s, the
# inner text, scanned as a command of its own). Redirections and here-document bodies are
# dropped. A word that held a substitution keeps it as `$(...)`, so it reads as dynamic.
TOK=() TYP=()
tokenize() {
  local s="$1" n=${#1} i=0 c w="" inword=0 skipnext=0 hd="" hdstrip=0 rest line cmp
  TOK=() TYP=()
  emit_word() {
    if (( inword )); then
      if (( skipnext )); then skipnext=0; else TOK+=("$w"); TYP+=(w); fi
    fi
    w="" inword=0
  }
  emit_op() { emit_word; TOK+=("$1"); TYP+=(o); }
  # take_sub: at i is `$(` or a backtick; move i to its end and record the inner command.
  take_sub() {
    local depth=0 j inner
    if [[ "${s:i:1}" == '`' ]]; then
      j=$((i + 1)); while (( j < n )) && [[ "${s:j:1}" != '`' ]]; do [[ "${s:j:1}" == "\\" ]] && j=$((j + 1)); j=$((j + 1)); done
      inner=${s:i+1:j-i-1}
    else
      j=$((i + 1))
      while (( j < n )); do
        case "${s:j:1}" in
          "(") depth=$((depth + 1)) ;;
          ")") depth=$((depth - 1)); (( depth == 0 )) && break ;;
          "'") j=$((j + 1)); while (( j < n )) && [[ "${s:j:1}" != "'" ]]; do j=$((j + 1)); done ;;
          "\\") j=$((j + 1)) ;;
        esac
        j=$((j + 1))
      done
      inner=${s:i+2:j-i-2}
    fi
    TOK+=("$inner"); TYP+=(s)
    w+='$(sub)'; inword=1; i=$j
  }
  while (( i < n )); do
    c=${s:i:1}
    case "$c" in
      ' '|$'\t') emit_word ;;
      $'\n')
        emit_op ";"
        if [[ -n "$hd" ]]; then   # skip the here-document's body, up to its delimiter line
          i=$((i + 1))
          while (( i < n )); do
            rest=${s:i}; line=${rest%%$'\n'*}
            i=$((i + ${#line} + 1))
            cmp=$line; (( hdstrip )) && cmp=${cmp#"${cmp%%[!$'\t']*}"}
            [[ "$cmp" == "$hd" ]] && break
          done
          hd=""; continue
        fi ;;
      '#') if (( inword )); then w+=$c; else
             while (( i < n )) && [[ "${s:i:1}" != $'\n' ]]; do i=$((i + 1)); done; continue
           fi ;;
      "'") inword=1; i=$((i + 1))
           while (( i < n )) && [[ "${s:i:1}" != "'" ]]; do w+=${s:i:1}; i=$((i + 1)); done ;;
      '"')
        inword=1; i=$((i + 1))
        while (( i < n )) && [[ "${s:i:1}" != '"' ]]; do
          if [[ "${s:i:1}" == "\\" ]]; then
            case "${s:i+1:1}" in '"'|"\\"|'$'|'`') i=$((i + 1)) ;; $'\n') i=$((i + 2)); continue ;; esac
          elif [[ "${s:i:2}" == '$(' || "${s:i:1}" == '`' ]]; then
            take_sub; i=$((i + 1)); continue
          fi
          w+=${s:i:1}; i=$((i + 1))
        done ;;
      "\\") if [[ "${s:i+1:1}" == $'\n' ]]; then i=$((i + 2)); continue; fi
            inword=1; w+=${s:i+1:1}; i=$((i + 1)) ;;
      '$') if [[ "${s:i+1:1}" == "(" ]]; then take_sub; else inword=1; w+=$c; fi ;;
      '`') take_sub ;;
      '(' | ')') emit_op "$c" ;;
      ';' | '|' | '&')
        if [[ "$c" == "&" && "${s:i+1:1}" == ">" ]]; then   # &> file
          emit_word; skipnext=1; i=$((i + 1)); [[ "${s:i+1:1}" == ">" ]] && i=$((i + 1))
        else
          emit_op ";"
          [[ "${s:i+1:1}" == "$c" ]] && i=$((i + 1))               # && || ;;
          [[ "$c" == "|" && "${s:i+1:1}" == "&" ]] && i=$((i + 1))  # |&
        fi ;;
      '<' | '>')
        # A redirection: drop an fd number before it and its target word.
        if [[ "$w" =~ ^[0-9]+$ ]]; then w="" inword=0; fi
        emit_word
        if [[ "${s:i:3}" != "<<<" && "${s:i:2}" == "<<" ]]; then   # here-document
          i=$((i + 2)); hdstrip=0
          if [[ "${s:i:1}" == "-" ]]; then hdstrip=1; i=$((i + 1)); fi
          while [[ "${s:i:1}" == " " ]]; do i=$((i + 1)); done
          hd=""
          while (( i < n )); do
            case "${s:i:1}" in
              [[:space:]] | ';' | '&' | '|' | ')' | '<' | '>') break ;;
              "'" | '"' | "\\") ;;
              *) hd+=${s:i:1} ;;
            esac
            i=$((i + 1))
          done
          continue
        fi
        while [[ "${s:i+1:1}" == [\<\>\&\|] ]]; do i=$((i + 1)); done
        if [[ "${s:i:1}" == "&" && "${s:i+1:1}" == [0-9-] ]]; then        # 2>&1, >&-
          while [[ "${s:i+1:1}" == [0-9-] ]]; do i=$((i + 1)); done
        else
          skipnext=1
        fi ;;
      *) inword=1; w+=$c ;;
    esac
    i=$((i + 1))
  done
  emit_word
}

# resolve <base> <path>: an absolute path, or $DYN when only the shell could expand it.
resolve() {
  local base="$1" p="$2"
  case "$p" in
    "~") p=$HOME ;;
    \~/*) p=$HOME/${p#\~/} ;;
    '$HOME' | '${HOME}') p=$HOME ;;
    '$HOME/'*) p=$HOME/${p#\$HOME/} ;;
    '${HOME}/'*) p=$HOME/${p#\$\{HOME\}/} ;;
  esac
  case "$p" in *'$'* | *'*'* | *'?'* | *'['* | '~'*) printf '%s' "$DYN"; return ;; esac
  case "$p" in /*) printf '%s' "$p"; return ;; esac
  if [[ "$base" == "$DYN" ]]; then printf '%s' "$DYN"; return; fi
  printf '%s' "${base%/}/$p"
}

ASK_MAIN="" ASK_UNKNOWN=""
QUEUE_DIR=() QUEUE_CMD=()
ENVS=()

# check_git <dir> <args after git...>
check_git() {
  local dir="$1"; shift
  local -a opts=()
  local a sub=""
  while (( $# )); do
    a="$1"; shift
    case "$a" in
      -C)
        (( $# )) || return 0
        dir=$(resolve "$dir" "$1"); shift ;;
      --git-dir | --work-tree)
        (( $# )) || return 0
        [[ "$1" == *'$'* ]] && dir=$DYN
        opts+=("$a=$1"); shift ;;
      --git-dir=* | --work-tree=*)
        [[ "$a" == *'$'* ]] && dir=$DYN
        opts+=("$a") ;;
      -c | --namespace | --config-env | --attr-source | --super-prefix | --list-cmds)
        (( $# )) && shift ;;
      --) break ;;
      -*) ;;   # -p, -P, --no-pager, --paginate, --bare, --no-replace-objects, --opt=value
      *) sub="$a"; break ;;
    esac
  done
  case "$sub" in commit | push) ;; *) return 0 ;; esac
  if [[ "$dir" == "$DYN" ]]; then ASK_UNKNOWN=1; return 0; fi
  [[ -d "$dir" ]] || return 0   # git would fail on its own
  local branch
  branch=$(cd "$dir" 2>/dev/null && env ${ENVS[@]+"${ENVS[@]}"} git ${opts[@]+"${opts[@]}"} branch --show-current 2>/dev/null) || return 0
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
  return 0
}

# run_segment <dir> <words...>: one simple command. Sets SEG_DIR to the directory after it.
run_segment() {
  local cur="$1" w; shift
  ENVS=()
  while (( $# )); do   # keywords, assignments and wrappers before the command word
    w="$1"
    case "$w" in
      '{' | '}' | '!' | if | then | else | elif | do | while | until | command | exec | time | nohup | builtin) shift ;;
      GIT_DIR=* | GIT_WORK_TREE=*)
        [[ "$w" == *'$'* ]] && cur=$DYN
        ENVS+=("$w"); shift ;;
      [A-Za-z_]*=*) shift ;;
      env) shift; while (( $# )) && [[ "$1" == -* ]]; do shift; done ;;
      sudo)
        shift
        while (( $# )) && [[ "$1" == -* ]]; do
          case "$1" in -u | -g | -h | -p | -C | -D) shift ;; esac
          (( $# )) && shift
        done ;;
      *) break ;;
    esac
  done
  SEG_DIR=$cur
  (( $# )) || return 0
  w="$1"; shift
  case "$w" in
    cd | pushd)
      while (( $# )) && [[ "$1" == -[LPe@]* ]]; do shift; done
      if (( $# )) && [[ "$1" == "--" ]]; then shift; fi
      if (( $# == 0 )); then SEG_DIR=$HOME
      elif [[ "$1" == -* || "$1" == +* ]]; then SEG_DIR=$DYN
      else SEG_DIR=$(resolve "$cur" "$1"); fi ;;
    popd) SEG_DIR=$DYN ;;
    bash | sh | zsh | */bash | */sh | */zsh)
      while (( $# )); do
        if [[ "$1" == -*c* && "$1" != --* ]]; then
          shift
          if (( $# )); then QUEUE_DIR+=("$cur"); QUEUE_CMD+=("$1"); fi
          break
        fi
        shift
      done ;;
    git | */git) check_git "$cur" "$@" ;;
  esac
  return 0
}

# scan <dir> <command>: run each simple command in order, tracking cd and subshells.
scan() {
  local dir="$1" i n
  local -a stack=() seg=()
  tokenize "$2"
  n=${#TOK[@]}
  for (( i = 0; i <= n; i++ )); do
    if (( i < n )); then
      case "${TYP[i]}" in
        w) seg+=("${TOK[i]}"); continue ;;
        s) QUEUE_DIR+=("$dir"); QUEUE_CMD+=("${TOK[i]}"); continue ;;
      esac
    fi
    if (( ${#seg[@]} )); then run_segment "$dir" "${seg[@]}"; dir=$SEG_DIR; seg=(); fi
    (( i < n )) || break
    case "${TOK[i]}" in
      "(") stack+=("$dir") ;;
      ")") if (( ${#stack[@]} )); then dir=${stack[${#stack[@]}-1]}; unset "stack[${#stack[@]}-1]"; fi ;;
    esac
  done
}

QUEUE_DIR=("$start_dir") QUEUE_CMD=("$command")
q=0
while (( q < ${#QUEUE_CMD[@]} && q < 50 )); do
  scan "${QUEUE_DIR[q]}" "${QUEUE_CMD[q]}"
  q=$((q + 1))
done

if [[ -n "$ASK_MAIN" ]]; then
  reason="On $ASK_MAIN. Commit on a branch instead (<type>/<short-description>), or confirm."
elif [[ -n "$ASK_UNKNOWN" ]]; then
  reason="Can't tell which repo this git commit or push targets. Confirm it isn't on main or master."
else
  exit 0
fi
jq -cn --arg r "$reason" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
exit 0
