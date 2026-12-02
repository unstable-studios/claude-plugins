#!/bin/bash
# PreToolUse hook (Bash): ask before a command could commit or push on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
# A guardrail against mistakes, not a sandbox: when in doubt it asks, it never blocks.
#
# It doesn't model bash's control flow. It collects every directory a commit could run in
# and asks if any of them is on main or master:
# - Triggers: git commit, push, merge, cherry-pick, revert, am and pull, found by the old
#   pattern (`git [options] <subcommand>`) on the command with quotes, `$` and backslashes
#   removed, so quoting, `$'...'`, `sh -c '...'`, `eval "..."` and here-documents count too.
# - Base directories: the tool's working directory and every `cd`/`pushd` target anywhere in
#   the command, at any position or nesting, plus `env --chdir`/`env -C` and
#   `sudo -D`/`sudo --chdir` targets. A relative target is tried against every base so far.
# - Per git invocation (any word whose last path part is `git`, also inside quoted strings,
#   `$( )`, `<( )`, `>( )` and backticks): `-C` (repeated ones compose, from every base),
#   `--git-dir`, `--work-tree`, and GIT_DIR / GIT_WORK_TREE anywhere in the command
#   (`export GIT_DIR=...` too); without -C, the base directories.
# - `~` and `$HOME` are expanded. Any other `$`, backtick or glob in a target, `cd -`, `popd`,
#   a bare `pushd`, or a target that doesn't exist (an earlier command may create it): ask.
# It also asks when a push names main or master as its destination (`HEAD:main`,
# `feat:refs/heads/main`, `main`, `--all`, `--mirror`), and when a git switch or checkout
# names main, master or `-`. It stays silent only when every candidate is on another branch
# (or isn't a repo) and nothing names main. Mixed commands (`cd ../feat && git commit` from a
# main checkout) ask, by design.
# Not covered: git aliases (`git ci`), shell functions and scripts or programs that run git
# themselves (make, npm scripts).
# If the script crashes or times out, the command goes ahead (no `onFailure: "block"`).
# Needs jq and awk. Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail
LC_ALL=C

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# The command with backslash-newlines joined, then quotes, `$` and backslashes removed (awk and
# tr: bash 3.2's ${x//...} is slow on long strings).
norm=$(printf '%s' "$command" | awk 'BEGIN { RS = "\036" } { gsub(/\\\n/, ""); printf "%s", $0 }' | tr -d "'\"\\\\\$")
TRIGGERS='commit|push|merge|cherry-pick|revert|am|pull|subtree|submodule'
# Early exit: no line has `git` followed by a trigger word.
grep -qE "git.*($TRIGGERS)" <<<"$norm" || exit 0
# The strict pattern, counted for the fallback: `git [options] <trigger>`.
old_re='(^|[;&|(`{]|[[:space:]])([^[:space:];&|()`]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+('"$TRIGGERS"')([[:space:]);&|`<>]|$)'
old_matches=$(grep -oE "$old_re" <<<"$norm") || old_matches=""
old=0
if [[ -n "$old_matches" ]]; then old=$(printf '%s\n' "$old_matches" | wc -l | tr -d ' '); fi

DYN=$'\x01dynamic'   # a directory only the shell could work out
ASK_MAIN="" ASK_UNKNOWN="" ASK_REF="" ASK_SWITCH=""
# unknown <what>: ask, naming the first thing that couldn't be worked out.
unknown() { if [[ -z "$ASK_UNKNOWN" ]]; then ASK_UNKNOWN=$1; fi; }

# ---- tokenize <command> ----
# Fills TOK/TYP: words (w), separators (o) and command or process substitutions (s, the inner
# text, read as a command of its own). Quotes and escapes are resolved as the shell does;
# redirections, here-document bodies and arithmetic are dropped. The scanning is in awk:
# bash 3.2 takes time proportional to the whole string for every ${s:i:1}. Tokens are written
# as <type><text> records ending in \036.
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
# segfirst: the command word of the current simple command (after assignments and wrappers).
function emit_word() {
  if (inword) {
    if (skipnext) skipnext = 0
    else {
      out("w", w); lastop = ""
      if (newseg && w !~ /^[A-Za-z_][A-Za-z0-9_]*=/ && w !~ /^(sudo|env|command|exec|nohup|time|-.*)$/) { segfirst = w; newseg = 0 }
    }
  }
  w = ""; inword = 0
}
function emit_op(o) { emit_word(); skipnext = 0; out("o", o); lastop = o; newseg = 1; segfirst = "" }
# i is just after "<<": set hd/hdstrip and move i past the delimiter word.
function read_delim(   c) {
  hdstrip = 0; hdq = 0; hdcmd = segfirst
  if (ch(i) == "-") { hdstrip = 1; i++ }
  while (ch(i) == " " || ch(i) == "\t") i++
  hd = ""
  while (i <= n) {
    c = ch(i)
    if (c ~ /[ \t\n;&|()<>]/) break
    if (c != "\047" && c != "\"" && c != "\\") hd = hd c; else hdq = 1
    i++
  }
}
# i is on the newline after a here-document command line: move i to the end of the
# delimiter line.
# The body of a here-document fed to a shell (bash, sh, zsh, dash) is a script: recorded as a
# command of its own. In an unquoted body, $( ) and backticks run: recorded too.
function skip_body(   j, line, cmp, bs) {
  i++; bs = i
  while (1) {
    j = find("\n", i)
    line = (j == 0) ? substr(s, i) : substr(s, i, j - i)
    cmp = line
    if (hdstrip) sub(/^\t+/, "", cmp)
    if (cmp == hd) { body_found(bs, i); i += length(line); break }
    if (j == 0) { body_found(bs, n + 1); i = n + 1; break }
    i = j + 1
  }
  hd = ""
}
function body_found(bs, be) {
  if (hdcmd ~ /(^|\/)(ba|z|da)?sh$/) out("s", substr(s, bs, be - bs))
  else if (!hdq) scan_subs(bs, be)
}
# scan_subs(p, e): record the $( ) and backtick substitutions between p and e.
function scan_subs(p, e,   a, b, ow, oin, oi) {
  while (p < e) {
    a = find("$", p); b = find("`", p)
    if (a >= e) a = 0
    if (b >= e) b = 0
    if (!a && !b) return
    if (a && (!b || a < b)) {
      if (ch(a + 1) != "(" || ch(a - 1) == "\\") { p = a + 1; continue }
      p = a
    } else {
      if (ch(b - 1) == "\\") { p = b + 1; continue }
      p = b
    }
    ow = w; oin = inword; oi = i; i = p
    take_sub()
    p = i + 1; i = oi; w = ow; inword = oin
  }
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
function take_sub(   start, depth, inner, ohd, ohs, ohq, ohc, c) {
  start = i
  if (substr(s, i, 3) == "$((") { i++; skip_parens(); w = w "$(sub)"; inword = 1; return }
  ohd = hd; ohs = hdstrip; ohq = hdq; ohc = hdcmd; hd = ""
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
  hd = ohd; hdstrip = ohs; hdq = ohq; hdcmd = ohc
}
BEGIN { RS = "\036" }
{ s = (NR > 1) ? s RS $0 : $0 }
END {
  n = length(s); i = 1; newseg = 1
  while (i <= n) {
    c = ch(i)
    if (c == " " || c == "\t") emit_word()
    else if (c == "\n") {
      # A newline ends the word before it, and the command unless the line ended in && || or |.
      emit_word()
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
  case "$p" in "" | *'$'* | *'`'* | *'*'* | *'?'* | *'['* | '~'*) printf '%s' "$DYN"; return ;; esac
  case "$p" in /*) ;; *)
    if [[ "$base" == "$DYN" ]]; then printf '%s' "$DYN"; return; fi
    p="${base%/}/$p" ;;
  esac
  canon "$p"
}
# canon <absolute path>: the physical path when it exists (cd -P), else . and .. removed by hand.
canon() {
  local p="$1" out="" part
  if [[ -d "$p" ]] && p2=$(cd -P "$p" 2>/dev/null && pwd -P); then printf '%s' "$p2"; return; fi
  local IFS=/
  for part in $p; do
    case "$part" in "" | .) ;; ..) out=${out%/*} ;; *) out="$out/$part" ;; esac
  done
  printf '%s' "${out:-/}"
}
# absolute <raw>: is the raw target absolute once ~ and $HOME are expanded?
absolute() { case "$1" in /* | "~" | \~/* | '$HOME'* | '${HOME}'*) return 0 ;; esac; return 1; }

# ---- pass 1: collect ----
# BASE_RAW: cd/pushd/env -C/sudo -D targets, in order. GD_RAW / WT_RAW: GIT_DIR /
# GIT_WORK_TREE values set apart from a git command. INV_*: one entry per git invocation,
# fields joined by \037.
US=$'\037'
BASE_RAW=() GD_RAW=() WT_RAW=()
INV_SUB=() INV_C=() INV_GD=() INV_WT=() INV_ARGS=()
QUEUE=("$command")
MAXQ=100
EXECDIR=0

# git_invocation <gd> <wt> <words after git...>: record its global options, subcommand and
# arguments. gd / wt carry GIT_DIR= / GIT_WORK_TREE= values from its own command line. An
# inline alias (`-c alias.ci=commit ci`) counts as a commit.
git_invocation() {
  local a c="" gd="$1" wt="$2" sub="" args="" aliases="|"
  shift 2
  while (( $# )); do
    a="$1"; shift
    case "$a" in
      -C) (( $# )) || return 0; c+="$1$US"; shift ;;
      --git-dir) (( $# )) || return 0; gd+="$1$US"; shift ;;
      --git-dir=*) gd+="${a#*=}$US" ;;
      --work-tree) (( $# )) || return 0; wt+="$1$US"; shift ;;
      --work-tree=*) wt+="${a#*=}$US" ;;
      -c)
        (( $# )) || return 0
        case "$1" in alias.*=*) a=${1#alias.}; aliases+="${a%%=*}|" ;; esac
        shift ;;
      --namespace | --config-env | --attr-source | --super-prefix | --list-cmds)
        if (( $# )); then shift; fi ;;
      --) break ;;
      -*) ;;
      *) sub="$a"; break ;;
    esac
  done
  [[ -n "$sub" ]] || return 0
  if [[ "$aliases" == *"|$sub|"* ]]; then sub="alias"; fi
  while (( $# )); do args+="$1$US"; shift; done
  INV_SUB+=("$sub"); INV_C+=("$c"); INV_GD+=("$gd"); INV_WT+=("$wt"); INV_ARGS+=("$args")
}

# collect_segment <words...>: one simple command's words.
collect_segment() {
  local -a w=("$@")
  local n=${#w[@]} k j a prev="" cmdw="" sgd="" swt="" hasgit=0 rest
  for a in "$@"; do case "$a" in git | */git) hasgit=1 ;; esac; done
  for (( k = 0; k < n; k++ )); do
    a=${w[k]}
    # The command word: after assignments and wrappers.
    if [[ -z "$cmdw" ]]; then
      case "$a" in [A-Za-z_]*=* | sudo | env | command | exec | nohup | time | -*) ;; *) cmdw=${a##*/} ;; esac
    fi
    # A string that's run as a script: the argument of -c (sh, bash, zsh, dash, su ...),
    # env -S, and everything after eval or watch.
    case "$prev" in
      -c | -[a-zA-Z]*c | --command | -S) QUEUE+=("$a") ;;
    esac
    prev=$a
    case "$a" in
      eval | watch)
        rest=""
        for (( j = k + 1; j < n; j++ )); do rest+="${w[j]} "; done
        QUEUE+=("$rest") ;;
      -execdir) EXECDIR=1 ;;
      cd | pushd)
        j=$((k + 1))
        while (( j < n )) && [[ "${w[j]}" == -[LPe@]* ]]; do j=$((j + 1)); done
        if (( j < n )) && [[ "${w[j]}" == "--" ]]; then j=$((j + 1)); fi
        if (( j >= n )); then
          if [[ "$a" == pushd ]]; then unknown "a bare pushd"; else BASE_RAW+=("$HOME"); fi
        else
          case "${w[j]}" in -* | +*) unknown "$a ${w[j]}" ;; *) BASE_RAW+=("${w[j]}") ;; esac
        fi ;;
      popd) unknown "popd" ;;
      GIT_DIR=*) if (( hasgit )); then sgd+="${a#GIT_DIR=}$US"; else GD_RAW+=("${a#GIT_DIR=}"); fi ;;
      GIT_WORK_TREE=*) if (( hasgit )); then swt+="${a#GIT_WORK_TREE=}$US"; else WT_RAW+=("${a#GIT_WORK_TREE=}"); fi ;;
      --chdir=*) BASE_RAW+=("${a#--chdir=}") ;;   # env --chdir=, sudo --chdir=
      env)
        for (( j = k + 1; j < n; j++ )); do
          case "${w[j]}" in
            -C | --chdir) if (( j + 1 < n )); then BASE_RAW+=("${w[j+1]}"); fi; j=$((j + 1)) ;;
            -C?*) BASE_RAW+=("${w[j]#-C}") ;;
            -S) j=$((j + 1)) ;;
            -* | *=*) ;;
            *) break ;;
          esac
        done ;;
      sudo)
        for (( j = k + 1; j < n; j++ )); do
          case "${w[j]}" in
            -D | --chdir) if (( j + 1 < n )); then BASE_RAW+=("${w[j+1]}"); fi; j=$((j + 1)) ;;
            -D?*) BASE_RAW+=("${w[j]#-D}") ;;
            -u | -g | -h | -p | -C | -U | -r | -t | -T) j=$((j + 1)) ;;
            -*) ;;
            *) break ;;
          esac
        done ;;
      git | */git)
        git_invocation "$sgd" "$swt" "${w[@]:k+1}"
        # git submodule foreach '<command>': the command runs in each submodule.
        if [[ "${INV_SUB[${#INV_SUB[@]}-1]:-}" == submodule ]]; then
          for (( j = k + 1; j < n; j++ )); do
            if [[ "${w[j]}" == foreach && $((j + 1)) -lt $n ]]; then QUEUE+=("${w[@]:j+1}"); break; fi
          done
        fi ;;
    esac
  done
}

# collect <command>: tokenize and collect each simple command.
collect() {
  local i n
  local -a seg=()
  tokenize "$1"
  n=${#TOK[@]}
  for (( i = 0; i <= n; i++ )); do
    if (( i < n )); then
      case "${TYP[i]}" in
        w) seg+=("${TOK[i]}"); continue ;;
        s) QUEUE+=("${TOK[i]}"); continue ;;
      esac
    fi
    if (( ${#seg[@]} )); then collect_segment "${seg[@]}"; seg=(); fi
  done
}

q=0
while (( q < ${#QUEUE[@]} && q < MAXQ )); do
  collect "${QUEUE[q]}"
  q=$((q + 1))
done
# More strings than it reads: ask if any unread one has a commit or push in it.
for (( ; q < ${#QUEUE[@]}; q++ )); do
  if printf '%s' "${QUEUE[q]}" | tr -d "'\"\\\\\$" | grep -qE "$old_re"; then unknown "more nested commands than it reads"; break; fi
done

# ---- pass 2: resolve and check ----
# BASES: the start directory, then each base target tried against every base so far, as
# physical paths without duplicates. A target that resolves to no existing directory asks (an
# earlier command may create it).
BASES=() BASESET="$US"
add_base() { if [[ "$BASESET" != *"$US$1$US"* ]]; then BASES+=("$1"); BASESET+="$1$US"; fi; }
add_base "$(canon "$start_dir")"
for raw in ${BASE_RAW[@]+"${BASE_RAW[@]}"}; do
  found=0 dyn=0
  nb=${#BASES[@]}
  for (( bi = 0; bi < nb; bi++ )); do
    d=$(resolve "${BASES[bi]}" "$raw")
    if [[ "$d" == "$DYN" ]]; then dyn=1
    elif [[ -d "$d" ]]; then found=1; add_base "$d"; fi
    if absolute "$raw"; then break; fi
  done
  if (( dyn )); then unknown "cd $raw"; elif (( ! found )); then unknown "cd $raw (not there yet)"; fi
done

# check_dir <dir> [git options...]: note the branch of the repo git finds there.
check_dir() {
  local d="$1" branch; shift
  branch=$(cd "$d" 2>/dev/null && env -u GIT_DIR -u GIT_WORK_TREE git "$@" symbolic-ref --short -q HEAD 2>/dev/null) || return 1
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
  return 0
}
# check_upstream <dir>: for a push with no refspec, where would it go?
check_upstream() {
  local up
  up=$(cd "$1" 2>/dev/null && env -u GIT_DIR -u GIT_WORK_TREE git rev-parse --symbolic-full-name '@{push}' 2>/dev/null) || return 0
  case "$up" in */main | */master) ASK_REF="push to ${up#refs/remotes/}" ;; esac
}

# check_gitdir <raw value> <bases...>: GIT_DIR or --git-dir, against every base when relative.
# A git dir or work tree that isn't there (an earlier command may make it) asks.
check_gitdir() {
  local raw="$1" b g any=0; shift
  for b in "$@"; do
    g=$(resolve "$b" "$raw")
    if [[ "$g" == "$DYN" ]]; then unknown "git dir $raw"; return 0; fi
    if [[ -d "$g" ]]; then
      if check_dir "$b" --git-dir="$g"; then any=1; fi
    fi
    if absolute "$raw"; then break; fi
  done
  if (( ! any )); then unknown "git dir $raw (not a repo yet)"; fi
}

# push_kind <args joined by US>: prints "main" when the push names main/master (or --all,
# --mirror, a glob), "unknown:<ref>" for a destination with $, "delete" for a deletion of other
# branches only, "none" when it has no refspec, else "other".
push_kind() {
  local a pos=0 dst del=0 refs=0
  local -a pa=()
  IFS="$US" read -r -a pa <<<"$1" || true
  for a in ${pa[@]+"${pa[@]}"}; do
    case "$a" in
      --all | --mirror) echo main; return ;;
      --delete | -d) del=1 ;;
      -o | --push-option | --repo | --receive-pack | --exec) ;;
      -*) ;;
      *)
        pos=$((pos + 1))
        (( pos == 1 )) && continue   # the remote
        refs=$((refs + 1))
        case "$a" in :*) del=1 ;; esac
        dst=${a##*:}; dst=${dst#+}; dst=${dst#refs/}; dst=${dst#heads/}
        case "$dst" in
          main | master) echo main; return ;;
          *'$'* | *'`'*) echo "unknown:$a"; return ;;
          *'*'*) echo main; return ;;
        esac ;;
    esac
  done
  if (( del && refs )); then echo delete
  elif (( refs == 0 )); then echo none
  else echo other; fi
}

parsed=0 real=0
for (( k = 0; k < ${#INV_SUB[@]}; k++ )); do
  sub=${INV_SUB[k]}
  IFS="$US" read -r -a iargs <<<"${INV_ARGS[k]}" || true
  case "$sub" in
    switch | checkout)
      # Only a switch to an existing branch counts: not a new branch (-b/-B/-c/-C/--orphan,
      # whose start point may be main) and not a path checkout (--).
      newb=0
      for a in ${iargs[@]+"${iargs[@]}"}; do
        case "$a" in -b | -B | -c | -C | --orphan | --) newb=1 ;; esac
      done
      if (( ! newb )); then
        for a in ${iargs[@]+"${iargs[@]}"}; do
          case "$a" in
            main | master | -) ASK_SWITCH="git $sub $a"; break ;;
            -*) ;;
            *) break ;;
          esac
        done
      fi
      continue ;;
    submodule) [[ " ${iargs[*]:-} " == *" foreach "* ]] || continue ;;
    alias) ;;
    *) [[ "|$TRIGGERS|" == *"|$sub|"* ]] || continue ;;
  esac
  parsed=$((parsed + 1))
  pk=""
  case "$sub" in
    pull) [[ " ${iargs[*]:-} " == *" --ff-only "* ]] && continue ;;   # can't make a commit
    push)
      pk=$(push_kind "${INV_ARGS[k]}")
      case "$pk" in
        main) ASK_REF="git push ${iargs[*]:-}" ;;
        unknown:*) unknown "push destination ${pk#unknown:}" ;;
        delete) continue ;;   # deletes other branches only
      esac ;;
  esac
  real=1
  # Directories this invocation could run in: its -C chain from every base, or the bases.
  dirs=()
  if [[ -n "${INV_C[k]}" ]]; then
    IFS="$US" read -r -a cs <<<"${INV_C[k]}" || true
    for b in "${BASES[@]}"; do
      d=$b
      for c in "${cs[@]}"; do d=$(resolve "$d" "$c"); [[ "$d" == "$DYN" ]] && break; done
      if [[ "$d" == "$DYN" ]]; then unknown "git -C ${cs[*]}"; elif [[ -d "$d" ]]; then dirs+=("$d"); fi
    done
    if (( ${#dirs[@]} == 0 )) && [[ -z "$ASK_UNKNOWN" ]]; then unknown "git -C ${cs[*]} (not there yet)"; fi
  else
    dirs=("${BASES[@]}")
  fi
  if [[ -n "${INV_GD[k]}" ]]; then
    # The git dir decides the branch; -C or the bases only place a relative one.
    IFS="$US" read -r -a gs <<<"${INV_GD[k]}" || true
    for g in "${gs[@]}"; do check_gitdir "$g" ${dirs[@]+"${dirs[@]}"}; done
    continue
  fi
  for d in ${dirs[@]+"${dirs[@]}"}; do
    check_dir "$d" || true
    if [[ "$pk" == none ]]; then check_upstream "$d"; fi
  done
  if [[ -n "${INV_WT[k]}" ]]; then
    IFS="$US" read -r -a ws <<<"${INV_WT[k]}" || true
    for w in "${ws[@]}"; do
      for b in ${dirs[@]+"${dirs[@]}"}; do
        d=$(resolve "$b" "$w")
        if [[ "$d" == "$DYN" ]]; then unknown "work tree $w"; elif [[ -d "$d" ]]; then check_dir "$d" || true; fi
      done
    done
  fi
done

# Nothing that can make a commit or move main (only switches, fast-forward pulls, deletions of
# other branches): done.
if (( ! real && old <= parsed )) && [[ -z "$ASK_UNKNOWN" ]]; then exit 0; fi

# GIT_DIR / GIT_WORK_TREE set apart from a git command apply to every invocation.
for g in ${GD_RAW[@]+"${GD_RAW[@]}"}; do check_gitdir "$g" "${BASES[@]}"; done
for w in ${WT_RAW[@]+"${WT_RAW[@]}"}; do
  for b in "${BASES[@]}"; do
    d=$(resolve "$b" "$w")
    if [[ "$d" == "$DYN" ]]; then unknown "work tree $w"; elif [[ -d "$d" ]]; then check_dir "$d" || true; fi
  done
done

# More pattern matches than parsed invocations (a script the parser can't see into, a comment):
# check the base directories, and ask when that text names another directory.
if (( old > parsed )); then
  for d in "${BASES[@]}"; do check_dir "$d" || true; done
  if grep -qE -- '-C|--git-dir|--work-tree' <<<"$old_matches" ||
    grep -qE '(^|[[:space:];&|(`])(cd|pushd)[[:space:]]|GIT_DIR|GIT_WORK_TREE' <<<"$norm"; then
    unknown "a git command it can't read that names another directory"
  fi
fi
if (( EXECDIR )); then unknown "find -execdir runs it in each found directory"; fi

if [[ -n "$ASK_REF" ]]; then
  reason="This command pushes to main or master ($ASK_REF). Confirm, or push to a feature branch."
elif [[ -n "$ASK_MAIN" ]]; then
  reason="A directory this command could commit or push in is on $ASK_MAIN. Commit on a branch instead (<type>/<short-description>), or confirm."
elif [[ -n "$ASK_SWITCH" ]]; then
  reason="This command switches to main or master ($ASK_SWITCH) and then commits, merges or pushes. Confirm it isn't writing to main."
elif [[ -n "$ASK_UNKNOWN" ]]; then
  reason="Can't tell which repo or branch this git commit or push targets: $ASK_UNKNOWN. Confirm it isn't on main or master."
else
  exit 0
fi
jq -cn --arg r "$reason" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
exit 0
