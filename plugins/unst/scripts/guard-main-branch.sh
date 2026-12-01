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
# - a `cd`/`pushd` that is a plain command in the list, after the start, `;`, a newline or
#   `(` and before `;`, a newline, `&&` or `)`, moves the commands after it:
#   `cd x && git commit`, `cd x; git push`. Any other cd (after && or ||, before || or &, in
#   a pipeline, inside if/while/until/for/select/case, a { } group or a function) leaves the
#   directory unknown from then on. A `( ... )` subshell keeps its `cd` to itself.
#   `$( )`, `<( )`, `>( )`, backticks and `bash -c '...'` (sh, zsh) are read as commands of
#   their own.
# It asks without knowing the branch when the target needs the shell to work out (a `$VAR`,
# `$(...)` or glob in a path, `cd -`, `popd`, a cd as above), when the target directory
# or git dir doesn't exist yet and an earlier command may create it, and when
# `git ... commit|push` sits behind a command it doesn't know (`xargs git commit`).
# When the old pattern (`git [options] commit|push`, on the text with quotes removed) matches
# more often than commits and pushes were parsed, it also runs the old check: the branch of
# the tool's working directory.
# Not covered: git aliases (`git ci`), shell functions, eval, `export GIT_DIR`, and scripts or
# programs that run git themselves (make, npm scripts).
# If the script crashes or times out, the command goes ahead (no `onFailure: "block"`).
# Needs jq and awk. Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail
LC_ALL=C   # byte-wise string matching; paths are bytes

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# Nothing that could be a commit or push, even with quotes, `$` and backslashes removed: done.
# (tr, not ${command//[...]/}: bash 3.2 takes ~30 s for that on a 15,000-character command.)
norm=$(printf '%s' "$command" | tr -d "'\"\\\\\$")
case "$norm" in *git*) ;; *) exit 0 ;; esac
case "$norm" in *commit*|*push*) ;; *) exit 0 ;; esac

DYN=$'\x01dynamic'   # stands for a directory only the shell could work out

# ---- tokenize <command> ----
# Fills TOK/TYP: words (w), separators (o: ";", "&&", "||", "|", "&", "(", ")") and command
# or process substitutions (s, the inner text, scanned as a command of its own).
# Redirections, here-document bodies and arithmetic are dropped. A word that held a
# substitution keeps `$(sub)` in it, so it reads as dynamic.
# The scanning is in awk: bash 3.2 takes time proportional to the whole string for every
# ${s:i:1}, which made long commands (a commit message in a here-document) take seconds.
# Tokens are written as <type><text> records ending in \036.
TOK_AWK='
function out(t, x) { printf "%s%s\036", t, x }
function ch(k) { return substr(s, k, 1) }
# find(c, from): the position of the next c at or after from, or 0. Searches growing windows,
# so it never copies more than about four times the distance to the match.
function find(c, from,   w, j) {
  for (w = 256; ; w *= 4) {
    j = index(substr(s, from, w), c)
    if (j) return from + j - 1
    if (from + w > n) return 0
  }
}
function emit_word() {
  if (inword) { if (skipnext) skipnext = 0; else { out("w", w); lastop = "" } }
  w = ""; inword = 0
}
function emit_op(o) { emit_word(); skipnext = 0; out("o", o); lastop = o }
# i is just after "<<": set hd/hdstrip and move i past the delimiter word.
function read_delim(   c) {
  hdstrip = 0
  if (ch(i) == "-") { hdstrip = 1; i++ }
  while (ch(i) == " " || ch(i) == "\t") i++
  hd = ""
  while (i <= n) {
    c = ch(i)
    if (c ~ /[ \t\n;&|()<>]/) break
    if (c != "\047" && c != "\"" && c != "\\") hd = hd c
    i++
  }
}
# i is on the newline after a here-document command line: move i to the end of the
# delimiter line.
function skip_body(   j, line, cmp) {
  i++
  while (1) {
    j = find("\n", i)
    line = (j == 0) ? substr(s, i) : substr(s, i, j - i)
    cmp = line
    if (hdstrip) sub(/^\t+/, "", cmp)
    if (cmp == hd) { i += length(line); break }
    if (j == 0) { i = n + 1; break }
    i = j + 1
  }
  hd = ""
}
# i is on a single quote: move i to the closing one.
function skip_squote(   j) {
  j = find("\047", i + 1)
  if (j == 0) i = n; else i = j
}
# i is on a "(": move i to its matching ")".
function skip_parens(   depth, c) {
  depth = 0
  while (i <= n) {
    c = ch(i)
    if (c == "(") depth++
    else if (c == ")") { if (--depth == 0) return }
    else if (c == "\047") skip_squote()
    else if (c == "\\") i++
    i++
  }
}
# i is on "$(", "<(", ">(" or a backtick: move i to its end and record the inner command.
# "$((...))" is arithmetic: skipped, not recorded.
function take_sub(   start, depth, inner, ohd, ohs, c) {
  start = i
  if (substr(s, i, 3) == "$((") { i++; skip_parens(); w = w "$(sub)"; inword = 1; return }
  ohd = hd; ohs = hdstrip; hd = ""
  if (ch(i) == "`") {
    i++
    while (i <= n && ch(i) != "`") { if (ch(i) == "\\") i++; i++ }
    inner = substr(s, start + 1, i - start - 1)
  } else {
    i++; depth = 0
    while (i <= n) {
      c = ch(i)
      if (c == "(") depth++
      else if (c == ")") { if (--depth == 0) break }
      else if (c == "\047") skip_squote()
      else if (c == "\"") { i++; while (i <= n && ch(i) != "\"") { if (ch(i) == "\\") i++; i++ } }
      else if (c == "\\") i++
      else if (c == "<" && substr(s, i, 2) == "<<" && substr(s, i, 3) != "<<<") { i += 2; read_delim(); continue }
      else if (c == "\n" && hd != "") skip_body()
      i++
    }
    inner = substr(s, start + 2, i - start - 2)
  }
  out("s", inner)
  w = w "$(sub)"; inword = 1
  hd = ohd; hdstrip = ohs
}
BEGIN { RS = "\036" }
{ s = (NR > 1) ? s RS $0 : $0 }
END {
  n = length(s); i = 1
  while (i <= n) {
    c = ch(i)
    if (c == " " || c == "\t") emit_word()
    else if (c == "\n") {
      # After && || or | a newline continues the list; elsewhere it ends a command.
      if (lastop != "&&" && lastop != "||" && lastop != "|") emit_op(";")
      if (hd != "") skip_body()
    }
    else if (c == "#" && !inword) {
      j = find("\n", i)
      if (j == 0) i = n + 1; else i = j
      continue
    }
    else if (c == "\047") {
      inword = 1; j = i; skip_squote()
      w = w substr(s, j + 1, i - j - 1)
    }
    else if (c == "\"") {
      inword = 1; i++
      while (i <= n) {
        c = ch(i)
        if (c == "\"") break
        if (c == "\\") {
          d = ch(i + 1)
          if (d == "\"" || d == "\\" || d == "$" || d == "`") { w = w d; i += 2 }
          else if (d == "\n") i += 2
          else { w = w "\\"; i++ }
          continue
        }
        if ((c == "$" && ch(i + 1) == "(") || c == "`") { take_sub(); i++; continue }
        if (match(substr(s, i, 4096), /^[^"\\$`]+/)) { w = w substr(s, i, RLENGTH); i += RLENGTH; continue }
        w = w c; i++
      }
    }
    else if (c == "\\") {
      if (ch(i + 1) == "\n") { i += 2; continue }
      inword = 1; w = w ch(i + 1); i++
    }
    else if (c == "$") {
      if (ch(i + 1) == "(") take_sub()
      else if (ch(i + 1) == "\047") {   # $'"'"'...'"'"': a backslash keeps the next char
        inword = 1; i += 2
        while (i <= n && ch(i) != "\047") { if (ch(i) == "\\") i++; w = w ch(i); i++ }
      }
      else { inword = 1; w = w c }
    }
    else if (c == "`") take_sub()
    else if (c == "(") {
      # (( arithmetic )) ends in "))"; "((cd x) ...)" is two subshells.
      if (ch(i + 1) == "(") { j = i; skip_parens(); if (ch(i - 1) == ")") { i++; continue }; i = j }
      emit_op("(")
    }
    else if (c == ")") emit_op(")")
    else if (c == ";" || c == "|" || c == "&") {
      d = ch(i + 1)
      if (c == "&" && d == ">") { emit_word(); skipnext = 1; i++; if (ch(i + 1) == ">") i++ }
      else if (c != ";" && d == c) { emit_op(c c); i++ }
      else if (c == "|" && d == "&") { emit_op("|"); i++ }
      else if (c == ";") { emit_op(";"); if (d == ";") i++ }
      else emit_op(c)
    }
    else if (c == "<" || c == ">") {
      if (ch(i + 1) == "(") take_sub()
      else {
        # A redirection: drop an fd number before it and its target word.
        if (w ~ /^[0-9]+$/) { w = ""; inword = 0 }
        emit_word()
        if (substr(s, i, 2) == "<<" && substr(s, i, 3) != "<<<") { i += 2; read_delim(); continue }
        while (ch(i + 1) ~ /^[<>&|]$/) i++
        if (ch(i) == "&" && ch(i + 1) ~ /^[0-9-]$/) { while (ch(i + 1) ~ /^[0-9-]$/) i++ }
        else skipnext = 1
      }
    }
    else {
      inword = 1
      if (match(substr(s, i, 4096), /^[^ \t\n\047"\\$`;|&()<>#]+/)) { w = w substr(s, i, RLENGTH); i += RLENGTH - 1 }
      else w = w c
    }
    i++
  }
  emit_word()
}'
TOK=() TYP=()
tokenize() {
  local t
  TOK=() TYP=()
  while IFS= read -r -d $'\036' t; do
    TYP+=("${t:0:1}"); TOK+=("${t:1}")
  done < <(printf '%s' "$1" | LC_ALL=C awk "$TOK_AWK")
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
CTL=0      # depth in if/while/until/for/select/case/{ } in the current scan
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
# (the same directory unless it's a cd), SEG_CD when it's a cd, pushd or popd, and SEG_CTL to
# how deep it sits in if/while/until/for/select/case/{ } (CTL counts those).
run_segment() {
  local cur="$1" w a seen; shift
  SEGS=$((SEGS + 1))
  ENVS=()
  SEG_DIR=$cur SEG_CD=0
  while (( $# )); do   # keywords, assignments and wrappers before the command word
    w="$1"
    case "$w" in
      if | while | until | '{') CTL=$((CTL + 1)); shift ;;
      'fi' | 'done' | 'esac' | '}') if (( CTL > 0 )); then CTL=$((CTL - 1)); fi; shift ;;
      for | select | case) CTL=$((CTL + 1)); return 0 ;;   # the rest is a word list or pattern
      '!' | then | else | elif | do | command | exec | time | nohup | builtin) shift ;;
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
  SEG_CTL=$CTL
  (( $# )) || return 0
  w="$1"; shift
  case "$w" in
    cd | pushd)
      SEG_CD=1
      while (( $# )) && [[ "$1" == -[LPe@]* ]]; do shift; done
      if (( $# )) && [[ "$1" == "--" ]]; then shift; fi
      if (( $# == 0 )); then SEG_DIR=$HOME
      elif [[ "$1" == -* || "$1" == +* ]]; then SEG_DIR=$DYN
      else SEG_DIR=$(resolve "$cur" "$1"); fi ;;
    popd) SEG_CD=1; SEG_DIR=$DYN ;;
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
# A cd counts only when it's a plain command in the list, not inside if/while/until/for/
# select/case/{ } or a function, after the start, `;`, a newline or `(`, and before `;`, a
# newline, `&&` or `)`: `cd x; git commit`, `cd x && git commit`. Any other cd (after && or
# ||, before || or &, in a pipeline, in a control structure) leaves the directory unknown from
# then on. A list sent to the background with & leaves the directory as it was. `( ... )`
# keeps its cd to itself.
scan() {
  local dir="$1" i n k op before="" listbase="$1"
  local -a stack=() seg=()
  CTL=0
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
      if (( SEG_CD )); then
        if (( SEG_CTL == 0 )) && [[ "$before" == "" || "$before" == ";" || "$before" == "(" ]] &&
          [[ "$op" == ";" || "$op" == "&&" || "$op" == ")" ]]; then
          dir=$SEG_DIR
        else
          dir=$DYN
        fi
      fi
      seg=()
    fi
    (( i < n )) || break
    case "$op" in
      "&") if [[ "$dir" != "$DYN" ]]; then dir=$listbase; fi ;;
      "(") stack+=("$dir" "$listbase"); listbase=$dir ;;
      ")")
        if (( ${#stack[@]} >= 2 )); then
          k=$(( ${#stack[@]} - 2 ))
          dir=${stack[k]} listbase=${stack[k+1]}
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

# The old pattern (on the text with quotes, `$` and backslashes removed, and allowing a `)`
# after the subcommand) matches more commits and pushes than were parsed: also run the old
# check, the branch of the tool's working directory. Quoted text that mentions a commit
# therefore asks on main.
old=$(grep -oE '(^|[;&|(`]|[[:space:]])([^[:space:];&|()`]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+(commit|push)([[:space:])]|$)' <<<"$norm" | wc -l | tr -d ' ') || old=0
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
