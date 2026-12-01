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
# - `cd`/`pushd` move the commands after them as bash would: `cd x && git commit`,
#   `cd x; git push`. A `cd` in a pipeline stage or a background job (`cd x | ...`,
#   `cd x & ...`) or in a `( ... )` subshell doesn't carry over; a `cd` that may or may not
#   have run (`test ... && cd x; git push`, `cd a || cd b; git push`) leaves the directory
#   unknown. `$( )`, `<( )`, `>( )`, backticks and `bash -c '...'` (sh, zsh) are read as
#   commands of their own.
# It asks without knowing the branch when the target needs the shell to work out (a `$VAR`,
# `$(...)` or glob in a path, `cd -`, `popd`, a conditional `cd`), when the target directory
# or git dir doesn't exist yet and an earlier command may create it, and when
# `git ... commit|push` sits behind a command it doesn't know (`xargs git commit`).
# When the old pattern (`git [options] commit|push` in the raw text) matches more often than
# commits and pushes were parsed, it also runs the old check: the branch of the tool's
# working directory.
# Not covered: git aliases (`git ci`), shell functions, eval, `export GIT_DIR`, and scripts or
# programs that run git themselves (make, npm scripts).
# If the script crashes or times out, the command goes ahead (no `onFailure: "block"`).
# Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail
LC_ALL=C   # byte-wise string handling: much faster on long commands, and paths are bytes
TAB=$'\t'
# Spans for `span`: bash 3.2's ${x%%pattern*} is quadratic on long strings, its regex isn't.
RE_SQ="^[^']*"                      # up to a single quote
RE_DQ='^[^"\\$`]*'                 # up to ", \, $ or a backtick
RE_DQSKIP='^[^"\\]*'               # up to " or \
RE_WORD='^[^[:space:]'"'"'"\\$`;|&()<>]*'   # up to anything that ends a plain word
RE_LINE=$'^[^\n]*'                  # up to a newline
# span <text> <regex>: sets part to the text's longest prefix matching the regex.
span() { if [[ $1 =~ $2 ]]; then part=${BASH_REMATCH[0]}; else part=""; fi; }

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# Nothing that could be a commit or push, even with quotes, `$` and backslashes removed: done.
norm=${command//[\'\"\\\$]/}
case "$norm" in *git*) ;; *) exit 0 ;; esac
case "$norm" in *commit*|*push*) ;; *) exit 0 ;; esac

DYN=$'\x01dynamic'   # stands for a directory only the shell could work out

# ---- tokenize <command> ----
# Fills TOK/TYP: words (w), separators (o: ";", "&&", "||", "|", "&", "(", ")") and command
# or process substitutions (s, the inner text, scanned as a command of its own).
# Redirections, here-document bodies and arithmetic are dropped. A word that held a
# substitution keeps `$(sub)` in it, so it reads as dynamic.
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
  emit_op() { emit_word; skipnext=0; TOK+=("$1"); TYP+=(o); }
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
      span "$rest" "$RE_LINE"; line=$part
      cmp=$line
      if (( hdstrip )); then cmp=${cmp#"${cmp%%[!$TAB]*}"}; fi
      if [[ "$cmp" == "$hd" ]]; then i=$((i + ${#line})); break; fi
      if (( ${#line} == ${#rest} )); then i=$n; break; fi
      i=$((i + ${#line} + 1)); rest=${rest:${#line}+1}
    done
    hd=""
  }
  # skip_parens: i is on a `(`; move i to its matching `)`, skipping quoted text.
  skip_parens() {
    local depth=0
    while (( i < n )); do
      case "${s:i:1}" in
        "(") depth=$((depth + 1)) ;;
        ")") depth=$((depth - 1)); if (( depth == 0 )); then return 0; fi ;;
        "'") span "${s:i+1}" "$RE_SQ"; i=$((i + 1 + ${#part})) ;;
        "\\") i=$((i + 1)) ;;
      esac
      i=$((i + 1))
    done
  }
  # take_sub: i is on `$(`, `<(`, `>(` or a backtick; move i to its closing `)` or backtick
  # and record the inner command. Quotes and here-documents inside are skipped whole.
  # `$((...))` is arithmetic: skipped, not recorded.
  take_sub() {
    local start=$i depth=0 inner ohd=$hd ohdstrip=$hdstrip
    if [[ "${s:i:3}" == '$((' ]]; then
      i=$((i + 1)); skip_parens
      w+='$(sub)'; inword=1
      return 0
    fi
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
          "'") span "${s:i+1}" "$RE_SQ"; i=$((i + 1 + ${#part})) ;;
          '"')
            i=$((i + 1))
            while (( i < n )) && [[ "${s:i:1}" != '"' ]]; do
              if [[ "${s:i:1}" == "\\" ]]; then i=$((i + 2)); continue; fi
              span "${s:i}" "$RE_DQSKIP"; i=$((i + ${#part}))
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
      ' ' | "$TAB") emit_word ;;
      $'\n') emit_op ";"; if [[ -n "$hd" ]]; then skip_body; fi ;;
      '#')
        if (( inword )); then w+=$c
        else span "${s:i}" "$RE_LINE"; i=$((i + ${#part})); continue; fi ;;
      "'") inword=1; span "${s:i+1}" "$RE_SQ"; w+=$part; i=$((i + 1 + ${#part})) ;;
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
            *) span "${s:i}" "$RE_DQ"; w+=$part; i=$((i + ${#part})) ;;
          esac
        done ;;
      "\\")
        if [[ "${s:i+1:1}" == $'\n' ]]; then i=$((i + 2)); continue; fi
        inword=1; w+=${s:i+1:1}; i=$((i + 1)) ;;
      '$')
        if [[ "${s:i+1:1}" == "(" ]]; then take_sub
        elif [[ "${s:i+1:1}" == "'" ]]; then   # $'...': a backslash keeps the next char
          inword=1; i=$((i + 2))
          while (( i < n )) && [[ "${s:i:1}" != "'" ]]; do
            if [[ "${s:i:1}" == "\\" ]]; then i=$((i + 1)); fi
            w+=${s:i:1}; i=$((i + 1))
          done
        else inword=1; w+=$c; fi ;;
      '`') take_sub ;;
      '(')
        if [[ "${s:i+1:1}" == "(" ]]; then skip_parens   # (( arithmetic ))
        else emit_op "("; fi ;;
      ')') emit_op ")" ;;
      ';' | '|' | '&')
        if [[ "$c" == "&" && "${s:i+1:1}" == ">" ]]; then   # &> file
          emit_word; skipnext=1; i=$((i + 1))
          if [[ "${s:i+1:1}" == ">" ]]; then i=$((i + 1)); fi
        elif [[ "$c" != ";" && "${s:i+1:1}" == "$c" ]]; then   # && ||
          emit_op "$c$c"; i=$((i + 1))
        elif [[ "$c" == "|" && "${s:i+1:1}" == "&" ]]; then    # |&
          emit_op "|"; i=$((i + 1))
        elif [[ "$c" == ";" ]]; then
          emit_op ";"; if [[ "${s:i+1:1}" == ";" ]]; then i=$((i + 1)); fi
        else
          emit_op "$c"
        fi ;;
      '<' | '>')
        if [[ "${s:i+1:1}" == "(" ]]; then   # process substitution <( ) >( )
          take_sub
        else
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
          fi
        fi ;;
      *)
        inword=1
        span "${s:i}" "$RE_WORD"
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

ASK_MAIN="" ASK_UNKNOWN=""
PARSED=0   # git commits and pushes the parser found
SEGS=0     # simple commands seen so far, across the whole command
ENVS=()    # GIT_DIR=, GIT_WORK_TREE= before the current command, as written
QUEUE_DIR=() QUEUE_CMD=()

# check_git <dir> <args after git...>
check_git() {
  local dir="$1"; shift
  local -a raw=() opts=() envs=()
  local a v sub="" pending=0
  while (( $# )); do
    a="$1"; shift
    case "$a" in
      -C)
        (( $# )) || return 0
        dir=$(resolve "$dir" "$1"); shift ;;
      --git-dir | --work-tree)
        (( $# )) || return 0
        raw+=("$a=$1"); shift ;;
      --git-dir=* | --work-tree=*) raw+=("$a") ;;
      -c | --namespace | --config-env | --attr-source | --super-prefix | --list-cmds)
        if (( $# )); then shift; fi ;;
      --) break ;;
      -*) ;;   # -p, -P, --no-pager, --paginate, --bare, --no-replace-objects, --opt=value
      *) sub="$a"; break ;;
    esac
  done
  case "$sub" in commit | push) ;; *) return 0 ;; esac
  PARSED=$((PARSED + 1))
  if [[ "$dir" == "$DYN" ]]; then ASK_UNKNOWN=1; return 0; fi
  if [[ ! -d "$dir" ]]; then
    # git fails on a directory that doesn't exist, unless an earlier command made it.
    if (( SEGS > 1 || q > 0 )); then ASK_UNKNOWN=1; fi
    return 0
  fi
  # --git-dir, --work-tree and the variables are relative to the final -C directory.
  for a in ${raw[@]+"${raw[@]}"}; do
    v=$(resolve "$dir" "${a#*=}")
    if [[ "$v" == "$DYN" ]]; then ASK_UNKNOWN=1; return 0; fi
    opts+=("${a%%=*}=$v"); pending=1
  done
  for a in ${ENVS[@]+"${ENVS[@]}"}; do
    v=$(resolve "$dir" "${a#*=}")
    if [[ "$v" == "$DYN" ]]; then ASK_UNKNOWN=1; return 0; fi
    envs+=("${a%%=*}=$v"); pending=1
  done
  local branch
  if ! branch=$(cd "$dir" 2>/dev/null && env ${envs[@]+"${envs[@]}"} git ${opts[@]+"${opts[@]}"} branch --show-current 2>/dev/null); then
    # A git dir or work tree that isn't there yet may come from an earlier command.
    if (( pending )); then ASK_UNKNOWN=1; fi
    return 0
  fi
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
  return 0
}

# run_segment <dir> <words...>: one simple command. Sets SEG_DIR to the directory after it
# (the same directory unless it's a cd).
run_segment() {
  local cur="$1" w a seen; shift
  SEGS=$((SEGS + 1))
  ENVS=()
  while (( $# )); do   # keywords, assignments and wrappers before the command word
    w="$1"
    case "$w" in
      '{' | '}' | '!' | if | then | else | elif | do | while | until | command | exec | time | nohup | builtin) shift ;;
      GIT_DIR=* | GIT_WORK_TREE=*) ENVS+=("$w"); shift ;;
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
      # Another command with `git ... commit|push` in its arguments (xargs, timeout, find
      # -exec): it may run it, somewhere this can't tell.
      seen=""
      for a in "$@"; do
        case "$a" in
          git | */git) seen=1 ;;
          commit | push) if [[ -n "$seen" ]]; then ASK_UNKNOWN=1; PARSED=$((PARSED + 1)); break; fi ;;
        esac
      done ;;
  esac
  return 0
}

# scan <dir> <command>: run each simple command in order, tracking where bash would be.
# Within an and-or list (commands joined by && and ||), `cd x && ...` moves the commands after
# it; a cd after && or || may not have run, so once the list ends (or at a later ||) the
# directory is unknown. Pipeline stages and background jobs run in subshells: their cd
# doesn't carry over, and a list sent to the background with & leaves the directory as it was.
scan() {
  local dir="$1" i n k op before="" listbase="$1" dirty=0
  local -a stack=() seg=()
  tokenize "$2"
  n=${#TOK[@]}
  for (( i = 0; i <= n; i++ )); do
    if (( i < n )); then
      case "${TYP[i]}" in
        w) seg+=("${TOK[i]}"); continue ;;
        s) QUEUE_DIR+=("$dir"); QUEUE_CMD+=("${TOK[i]}"); continue ;;
      esac
      op=${TOK[i]}
    else
      op=";"
    fi
    if (( ${#seg[@]} )); then
      run_segment "$dir" "${seg[@]}"
      if [[ "$SEG_DIR" != "$dir" && "$before" != "|" && "$op" != "|" && "$op" != "&" ]]; then
        case "$before" in
          "||") dir=$DYN ;;                 # ran only if what came before failed
          "&&") dir=$SEG_DIR; dirty=1 ;;    # ran only if what came before succeeded
          *) dir=$SEG_DIR ;;
        esac
      fi
      seg=()
    fi
    (( i < n )) || break
    case "$op" in
      "||") if (( dirty )); then dir=$DYN; fi ;;
      "&") dir=$listbase; dirty=0 ;;
      ";") if (( dirty )); then dir=$DYN; fi; dirty=0 ;;
      "(") stack+=("$dir" "$listbase" "$dirty"); listbase=$dir; dirty=0 ;;
      ")")
        if (( ${#stack[@]} >= 3 )); then
          k=$(( ${#stack[@]} - 3 ))
          dir=${stack[k]} listbase=${stack[k+1]} dirty=${stack[k+2]}
          if (( k > 0 )); then stack=("${stack[@]:0:k}"); else stack=(); fi
        fi ;;
    esac
    case "$op" in ";" | "&") listbase=$dir ;; esac
    before=$op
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

# The old pattern (raw text, as before) matches more commits and pushes than were parsed:
# also run the old check, the branch of the tool's working directory.
old=$(grep -oE '(^|[;&|(`]|[[:space:]])([^[:space:];&|()`]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+(commit|push)([[:space:]]|$)' <<<"$command" | wc -l | tr -d ' ') || old=0
if (( old > PARSED )); then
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
