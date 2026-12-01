#!/bin/bash
# PreToolUse hook (Bash): ask before committing or pushing on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
# A guardrail against mistakes, not a sandbox: when in doubt it asks, it never blocks.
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
# It asks without knowing the branch when the target needs the shell to work out (a `$VAR`
# or `$(...)` in a path, `cd -`, `popd`), when a later command's directory doesn't exist yet
# (an earlier command may create it), and when `git ... commit|push` sits behind a command it
# doesn't know (`xargs git commit`, `timeout 5 git push`). When the old pattern
# (`git [-C dir] commit|push` anywhere in the text) matches but no git commit or push was
# parsed, it falls back to the old check: the branch of the tool's working directory.
# Not covered: git aliases (`git ci`), shell functions, eval, and scripts or programs that run
# git themselves (make, npm scripts).
# Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail
LC_ALL=C   # byte-wise string handling: much faster on long commands, and paths are bytes

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# Nothing that could be a commit or push, even with quotes or backslashes removed: done.
norm=${command//[\'\"\\]/}
case "$norm" in *git*) ;; *) exit 0 ;; esac
case "$norm" in *commit*|*push*) ;; *) exit 0 ;; esac

DYN=$'\x01dynamic'   # stands for a directory only the shell could work out

# ---- tokenize <command> ----
# Fills TOK/TYP: words (w), separators (o: ";", "(", ")") and command substitutions (s, the
# inner text, scanned as a command of its own). Redirections and here-document bodies are
# dropped. A word that held a substitution keeps `$(sub)` in it, so it reads as dynamic.
TOK=() TYP=()
tokenize() {
  local s="$1" n=${#1} i=0 c w="" inword=0 skipnext=0 hd="" hdstrip=0 rest part
  TOK=() TYP=()
  emit_word() {
    if (( inword )); then
      if (( skipnext )); then skipnext=0; else TOK+=("$w"); TYP+=(w); fi
    fi
    w="" inword=0
  }
  emit_op() { emit_word; TOK+=("$1"); TYP+=(o); }
  # read_delim: i is just after `<<`; sets hd/hdstrip and moves i past the delimiter word.
  read_delim() {
    hdstrip=0
    if [[ "${s:i:1}" == "-" ]]; then hdstrip=1; i=$((i + 1)); fi
    while [[ "${s:i:1}" == [[:blank:]] ]]; do i=$((i + 1)); done
    hd=""
    while (( i < n )); do
      case "${s:i:1}" in
        [[:space:]] | ';' | '&' | '|' | '(' | ')' | '<' | '>') break ;;
        "'" | '"' | "\\") ;;
        *) hd+=${s:i:1} ;;
      esac
      i=$((i + 1))
    done
  }
  # skip_body: i is on the newline after a here-document's command line; move i to the end
  # of its delimiter line.
  skip_body() {
    local line cmp
    rest=${s:i+1}; i=$((i + 1))
    while :; do
      line=${rest%%$'\n'*}
      cmp=$line
      if (( hdstrip )); then cmp=${cmp#"${cmp%%[!$'\t']*}"}; fi
      if [[ "$cmp" == "$hd" ]]; then i=$((i + ${#line})); break; fi
      if [[ "$rest" != *$'\n'* ]]; then i=$n; break; fi
      i=$((i + ${#line} + 1)); rest=${rest#*$'\n'}
    done
    hd=""
  }
  # take_sub: i is on `$(` or a backtick; move i to its closing `)` or backtick and record
  # the inner command. Quotes and here-documents inside are skipped whole.
  take_sub() {
    local start=$i depth=0 inner ohd=$hd ohdstrip=$hdstrip
    hd=""
    if [[ "${s:i:1}" == '`' ]]; then
      i=$((i + 1))
      while (( i < n )) && [[ "${s:i:1}" != '`' ]]; do
        [[ "${s:i:1}" == "\\" ]] && i=$((i + 1))
        i=$((i + 1))
      done
      inner=${s:start+1:i-start-1}
    else
      i=$((i + 1))
      while (( i < n )); do
        case "${s:i:1}" in
          "(") depth=$((depth + 1)) ;;
          ")") depth=$((depth - 1)); if (( depth == 0 )); then break; fi ;;
          "'") rest=${s:i+1}; part=${rest%%\'*}; i=$((i + 1 + ${#part})) ;;
          '"')
            i=$((i + 1))
            while (( i < n )) && [[ "${s:i:1}" != '"' ]]; do
              if [[ "${s:i:1}" == "\\" ]]; then i=$((i + 2)); continue; fi
              rest=${s:i}; part=${rest%%[\"\\]*}; i=$((i + ${#part}))
            done ;;
          "\\") i=$((i + 1)) ;;
          "<") if [[ "${s:i:3}" != "<<<" && "${s:i:2}" == "<<" ]]; then i=$((i + 2)); read_delim; continue; fi ;;
          $'\n') if [[ -n "$hd" ]]; then skip_body; fi ;;
        esac
        i=$((i + 1))
      done
      inner=${s:start+2:i-start-2}
    fi
    TOK+=("$inner"); TYP+=(s)
    w+='$(sub)'; inword=1
    hd=$ohd hdstrip=$ohdstrip
  }
  while (( i < n )); do
    c=${s:i:1}
    case "$c" in
      ' ' | $'\t') emit_word ;;
      $'\n') emit_op ";"; if [[ -n "$hd" ]]; then skip_body; fi ;;
      '#')
        if (( inword )); then w+=$c
        else rest=${s:i}; part=${rest%%$'\n'*}; i=$((i + ${#part})); continue; fi ;;
      "'") inword=1; rest=${s:i+1}; part=${rest%%\'*}; w+=$part; i=$((i + 1 + ${#part})) ;;
      '"')
        inword=1; i=$((i + 1))
        while (( i < n )); do
          case "${s:i:1}" in
            '"') break ;;
            "\\")
              case "${s:i+1:1}" in
                '"' | "\\" | '$' | '`') w+=${s:i+1:1}; i=$((i + 2)) ;;
                $'\n') i=$((i + 2)) ;;
                *) w+="\\"; i=$((i + 1)) ;;
              esac ;;
            '$') if [[ "${s:i+1:1}" == "(" ]]; then take_sub; else w+='$'; fi; i=$((i + 1)) ;;
            '`') take_sub; i=$((i + 1)) ;;
            *) rest=${s:i}; part=${rest%%[\"\\\$\`]*}; w+=$part; i=$((i + ${#part})) ;;
          esac
        done ;;
      "\\")
        if [[ "${s:i+1:1}" == $'\n' ]]; then i=$((i + 2)); continue; fi
        inword=1; w+=${s:i+1:1}; i=$((i + 1)) ;;
      '$') if [[ "${s:i+1:1}" == "(" ]]; then take_sub; else inword=1; w+=$c; fi ;;
      '`') take_sub ;;
      '(' | ')') emit_op "$c" ;;
      ';' | '|' | '&')
        if [[ "$c" == "&" && "${s:i+1:1}" == ">" ]]; then   # &> file
          emit_word; skipnext=1; i=$((i + 1))
          if [[ "${s:i+1:1}" == ">" ]]; then i=$((i + 1)); fi
        else
          emit_op ";"
          if [[ "${s:i+1:1}" == "$c" ]]; then i=$((i + 1)); fi              # && || ;;
          if [[ "$c" == "|" && "${s:i+1:1}" == "&" ]]; then i=$((i + 1)); fi # |&
        fi ;;
      '<' | '>')
        # A redirection: drop an fd number before it and its target word.
        if [[ "$w" =~ ^[0-9]+$ ]]; then w="" inword=0; fi
        emit_word
        if [[ "${s:i:3}" != "<<<" && "${s:i:2}" == "<<" ]]; then   # here-document
          i=$((i + 2)); read_delim; continue
        fi
        while [[ "${s:i+1:1}" == [\<\>\&\|] ]]; do i=$((i + 1)); done
        if [[ "${s:i:1}" == "&" && "${s:i+1:1}" == [0-9-] ]]; then        # 2>&1, >&-
          while [[ "${s:i+1:1}" == [0-9-] ]]; do i=$((i + 1)); done
        else
          skipnext=1
        fi ;;
      *)
        inword=1
        rest=${s:i}; part=${rest%%[[:space:]\'\"\\\$\`\;\|\&\(\)\<\>]*}
        w+=$part; i=$((i + ${#part} - 1)) ;;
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

ASK_MAIN="" ASK_UNKNOWN="" FOUND=""
SEGS=0     # simple commands seen so far, across the whole command
ENVS=()
QUEUE_DIR=() QUEUE_CMD=()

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
        if [[ "$1" == *'$'* ]]; then dir=$DYN; fi
        opts+=("$a=$1"); shift ;;
      --git-dir=* | --work-tree=*)
        if [[ "$a" == *'$'* ]]; then dir=$DYN; fi
        opts+=("$a") ;;
      -c | --namespace | --config-env | --attr-source | --super-prefix | --list-cmds)
        if (( $# )); then shift; fi ;;
      --) break ;;
      -*) ;;   # -p, -P, --no-pager, --paginate, --bare, --no-replace-objects, --opt=value
      *) sub="$a"; break ;;
    esac
  done
  case "$sub" in commit | push) ;; *) return 0 ;; esac
  FOUND=1
  if [[ "$dir" == "$DYN" ]]; then ASK_UNKNOWN=1; return 0; fi
  if [[ ! -d "$dir" ]]; then
    # git fails on a directory that doesn't exist, unless an earlier command made it.
    if (( SEGS > 1 || q > 0 )); then ASK_UNKNOWN=1; fi
    return 0
  fi
  local branch
  branch=$(cd "$dir" 2>/dev/null && env ${ENVS[@]+"${ENVS[@]}"} git ${opts[@]+"${opts[@]}"} branch --show-current 2>/dev/null) || return 0
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
  return 0
}

# run_segment <dir> <words...>: one simple command. Sets SEG_DIR to the directory after it.
run_segment() {
  local cur="$1" w a seen; shift
  SEGS=$((SEGS + 1))
  ENVS=()
  while (( $# )); do   # keywords, assignments and wrappers before the command word
    w="$1"
    case "$w" in
      '{' | '}' | '!' | if | then | else | elif | do | while | until | command | exec | time | nohup | builtin) shift ;;
      GIT_DIR=* | GIT_WORK_TREE=*)
        if [[ "$w" == *'$'* ]]; then cur=$DYN; fi
        ENVS+=("$w"); shift ;;
      [A-Za-z_]*=*) shift ;;
      env) shift; while (( $# )) && [[ "$1" == -* ]]; do shift; done ;;
      sudo)
        shift
        while (( $# )) && [[ "$1" == -* ]]; do
          case "$1" in -u | -g | -h | -p | -C | -D) shift ;; esac
          if (( $# )); then shift; fi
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
    *)
      # Another command with `git ... commit|push` in its arguments (xargs, timeout, watch):
      # it may run it, somewhere this can't tell.
      seen=""
      for a in "$@"; do
        case "$a" in
          git | */git) seen=1 ;;
          commit | push) if [[ -n "$seen" ]]; then ASK_UNKNOWN=1 FOUND=1; break; fi ;;
        esac
      done ;;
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
MAXQ=50
q=0
while (( q < ${#QUEUE_CMD[@]} && q < MAXQ )); do
  scan "${QUEUE_DIR[q]}" "${QUEUE_CMD[q]}"
  q=$((q + 1))
done
if (( ${#QUEUE_CMD[@]} > MAXQ )); then ASK_UNKNOWN=1; fi   # more nesting than it reads

# The old pattern (on the raw text, as before) matched but nothing was parsed as a commit or
# push: check the tool's working directory, as the old guard did.
if [[ -z "$FOUND" ]] && printf '%s\n' "$command" | grep -qE '(^|[;&|(`]|[[:space:]])([^[:space:];&|()`]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+(commit|push)([[:space:]]|$)'; then
  branch=$(cd "$start_dir" 2>/dev/null && git branch --show-current 2>/dev/null) || branch=""
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
fi

if [[ -n "$ASK_MAIN" ]]; then
  reason="On $ASK_MAIN. Commit on a branch instead (<type>/<short-description>), or confirm."
elif [[ -n "$ASK_UNKNOWN" ]]; then
  reason="Can't tell which repo or branch this git commit or push targets. Confirm it isn't on main or master."
else
  exit 0
fi
jq -cn --arg r "$reason" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
exit 0
