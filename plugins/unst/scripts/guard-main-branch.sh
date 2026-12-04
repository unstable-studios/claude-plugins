#!/bin/bash
# PreToolUse hook (Bash): ask before a command could commit or push on main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
# A guardrail against mistakes, not a sandbox: when in doubt it asks, it never blocks.
#
# It doesn't model bash's control flow. It collects every directory a commit could run in
# and asks if any of them is on main or master. README.md, "guard-main-branch", lists the
# rules and what isn't covered. In short:
# - Triggers: git commit, push, merge, cherry-pick, revert, am, pull, subtree, submodule
#   foreach, and inline aliases (`-c alias.ci=commit ci`). `pull --ff-only` and pushes that
#   only delete other branches don't count.
# - Base directories: the tool's cwd and every cd/pushd, env --chdir/-C and sudo -D/--chdir
#   target anywhere in the command; relative ones tried against every base, resolved
#   logically like bash's cd, deduplicated by physical path. Per git invocation: its -C chain from every base, --git-dir,
#   --work-tree, GIT_DIR / GIT_WORK_TREE.
# - Commands are read in $( ), <( ), >( ), backticks, the argument of a shell's -c (sh -c,
#   bash -ce, su -c ...), env -S, after eval and watch, here-documents and here-strings fed to
#   a shell, and $( ) and backticks in unquoted here-documents.
# - It also asks for a push to main (refspec, glob, --all/--mirror, or an upstream that is
#   main), a switch to main followed by a commit, find -execdir, anything it can't resolve,
#   and text it can't read as a command that has a commit naming another directory.
# If the script crashes or times out, the command goes ahead (no `onFailure: "block"`).
# Needs jq and awk. Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail
LC_ALL=C

IFS= read -r -d '' input || true
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
start_dir=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$start_dir" ]] || start_dir=$PWD

# The command with backslash-newlines joined and `\n` turned into newlines (printf strings piped
# to a shell), then quotes, `$` and backslashes removed (awk and tr: bash 3.2's ${x//...} is
# slow on long strings).
norm=$(printf '%s' "$command" | awk 'BEGIN { RS = "\036" } { gsub(/\\\n/, ""); gsub(/\\n/, "\n"); printf "%s", $0 }' | tr -d "'\"\\\\\$")
TRIGGERS='commit|push|merge|cherry-pick|revert|am|pull|subtree|submodule'
# Early exit: no line has `git` followed by a trigger word.
grep -qE "git.*($TRIGGERS)" <<<"$norm" || exit 0
# The fallback count: each `git` followed, before the next `git` on its line, by a trigger word.
old=$(awk -v t="$TRIGGERS" '{ n = split($0, p, "git"); for (k = 2; k <= n; k++) if (p[k] ~ "(^|[^A-Za-z-])(" t ")([^A-Za-z-]|$)") c++ } END { print c + 0 }' <<<"$norm")
# The lines with one, for the names-a-directory check.
old_lines=$(grep -E "git.*($TRIGGERS)" <<<"$norm") || old_lines=""
# The strict pattern (`git [options] <trigger>`), for strings past the read limit.
old_re='(^|[;&|(`{<>]|[[:space:]])([^[:space:];&|()`]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+('"$TRIGGERS"')([[:space:]);&|`<>]|$)'

DYN=$'\x01dynamic'   # a directory only the shell could work out
ASK_MAIN="" ASK_UNKNOWN="" ASK_REF="" ASK_SWITCH="" SWITCH_UNKNOWN=""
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
  if (inword && herestr) {
    herestr = 0
    if (segfirst ~ /(^|\/)(ba|z|da|k)?sh$/) out("s", w)
    w = ""; inword = 0; return
  }
  if (inword) {
    if (skipnext) skipnext = 0
    else {
      out("w", w); lastop = ""
      if (newseg && w !~ /^[A-Za-z_][A-Za-z0-9_]*=/ && w !~ /^(sudo|env|command|exec|nohup|time|-.*)$/) { segfirst = w; newseg = 0 }
    }
  }
  w = ""; inword = 0
}
function emit_op(o) { emit_word(); skipnext = 0; herestr = 0; out("o", o); lastop = o; newseg = 1; segfirst = "" }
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
  if (hdcmd ~ /(^|\/)(ba|z|da|k)?sh$/) out("s", substr(s, bs, be - bs))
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
  # The three ways to print the current branch are marked $(cur): a push to it is safe.
  if (inner ~ /^[ \t]*git[ \t]+(branch[ \t]+--show-current|rev-parse[ \t]+--abbrev-ref[ \t]+HEAD|symbolic-ref[ \t]+--short[ \t]+HEAD)[ \t]*$/) w = w "$(cur)"
  else w = w "$(sub)"
  inword = 1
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
        # A here-string to a shell is a script; to anything else it is dropped like a target.
        if (substr(s, i, 3) == "<<<") { i += 3; herestr = 1; continue }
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

# resolve <base> <path> [P]: an absolute path, or $DYN when only the shell could expand it.
# Logical by default (. and .. removed by hand, as bash's cd -L does); with P, the physical path
# when it exists (as git -C and --git-dir see it).
resolve() {
  local base="$1" p="$2" mode="${3:-L}"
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
  p=$(lexical "$p")
  if [[ "$mode" == P ]]; then physical "$p"; else printf '%s' "$p"; fi
}
# lexical <absolute path>: . and .. removed by hand.
lexical() {
  local p="$1" out="" part
  local IFS=/
  for part in $p; do
    case "$part" in "" | .) ;; ..) out=${out%/*} ;; *) out="$out/$part" ;; esac
  done
  printf '%s' "${out:-/}"
}
# physical <path>: the path with symlinks resolved when it exists, else as given.
physical() {
  local q
  if [[ -d "$1" ]] && q=$(cd -P "$1" 2>/dev/null && pwd -P); then printf '%s' "$q"; else printf '%s' "$1"; fi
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
  local n=${#w[@]} k j a prev="" cmdw="" sgd="" swt="" hasgit=0 rest shellseen=0 envseen=0 before
  for a in "$@"; do case "$a" in git | */git) hasgit=1 ;; esac; done
  for (( k = 0; k < n; k++ )); do
    a=${w[k]}
    # The command word: after assignments and wrappers.
    if [[ -z "$cmdw" ]]; then
      case "$a" in [A-Za-z_]*=* | sudo | env | command | exec | nohup | time | -*) ;; *) cmdw=${a##*/} ;; esac
    fi
    # A string that's run as a script: the argument of a shell's -c (sh, bash, zsh, dash, ksh,
    # su; also -ce, -lc ...), env -S, and everything after eval or watch. Another program's -c
    # (grep -c) isn't.
    case "$prev" in
      -[a-zA-Z]*c[a-zA-Z]* | -c | --command) if (( shellseen )); then QUEUE+=("$a"); fi ;;
      -S | --split-string) if (( envseen )); then QUEUE+=("$a"); fi ;;
    esac
    case "${a##*/}" in sh | bash | zsh | dash | ksh | su) shellseen=1 ;; env) envseen=1 ;; esac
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
      popd) ;;   # back to a directory already among the bases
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
        before=${#INV_SUB[@]}
        git_invocation "$sgd" "$swt" "${w[@]:k+1}"
        # git submodule foreach '<command>': the command runs in each submodule.
        if (( ${#INV_SUB[@]} > before )) && [[ "${INV_SUB[before]}" == submodule ]]; then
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
# Each base is kept as bash would see it (logical) and deduplicated by its physical path.
BASES=() BASESET="$US"
add_base() {
  local key
  key=$(physical "$1")
  if [[ "$BASESET" != *"$US$key$US"* ]]; then BASES+=("$1"); BASESET+="$key$US"; fi
}
add_base "$(lexical "$start_dir")"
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
# Results are cached per directory and options: a command with many invocations runs git once
# per place.
KS=$'\035' DIR_OK="$KS" DIR_NO="$KS" UP_DONE="$KS"
check_dir() {
  local d="$1" branch key; shift
  key="$d $*"
  if [[ "$DIR_OK" == *"$KS$key$KS"* ]]; then return 0; fi
  if [[ "$DIR_NO" == *"$KS$key$KS"* ]]; then return 1; fi
  if ! branch=$(cd "$d" 2>/dev/null && env -u GIT_DIR -u GIT_WORK_TREE git "$@" symbolic-ref --short -q HEAD 2>/dev/null); then
    DIR_NO+="$key$KS"; return 1
  fi
  DIR_OK+="$key$KS"
  case "$branch" in main | master) ASK_MAIN="$branch" ;; esac
  return 0
}
# check_upstream <dir>: for a push with no refspec, where would it go?
check_upstream() {
  local up
  if [[ "$UP_DONE" == *"$KS$1$KS"* ]]; then return 0; fi
  UP_DONE+="$1$KS"
  up=$(cd "$1" 2>/dev/null && env -u GIT_DIR -u GIT_WORK_TREE git rev-parse --symbolic-full-name '@{push}' 2>/dev/null) || return 0
  case "$up" in */main | */master) ASK_REF="push to ${up#refs/remotes/}" ;; esac
}

# check_gitdir <raw value> <bases...>: GIT_DIR or --git-dir, against every base when relative.
# A git dir or work tree that isn't there (an earlier command may make it) asks.
check_gitdir() {
  local raw="$1" b g any=0; shift
  for b in "$@"; do
    g=$(resolve "$b" "$raw" P)
    if [[ "$g" == "$DYN" ]]; then unknown "git dir $raw"; return 0; fi
    if [[ -d "$g" ]]; then
      if check_dir "$b" --git-dir="$g"; then any=1; fi
    fi
    if absolute "$raw"; then break; fi
  done
  if (( ! any )); then unknown "git dir $raw (not a repo yet)"; fi
}

# push_kind <args joined by US>: prints "main" when the push names main/master (or --all,
# --mirror, a glob), "unknown:<ref>" for a destination with $, "delete" when it only deletes
# (--delete/-d, or every refspec is :ref), "none" when it has no refspec, else "other".
push_kind() {
  local a pos=0 dst del=0 refs=0 colon=0 skip=0
  local -a pa=()
  IFS="$US" read -r -a pa <<<"$1" || true
  for a in ${pa[@]+"${pa[@]}"}; do
    if (( skip )); then skip=0; continue; fi
    case "$a" in
      --all | --mirror) echo main; return ;;
      --delete | -d) del=1 ;;
      -o | --push-option | --repo | --receive-pack | --exec) skip=1 ;;   # they take a value
      -*) ;;
      *)
        pos=$((pos + 1))
        (( pos == 1 )) && continue   # the remote
        refs=$((refs + 1))
        case "$a" in :*) colon=$((colon + 1)) ;; esac
        dst=${a##*:}; dst=${dst#+}; dst=${dst#refs/}; dst=${dst#heads/}
        case "$dst" in
          main | master) echo main; return ;;
          '$(cur)') ;;   # $(git branch --show-current) and the like: the current branch
          *'$'* | *'`'*) echo "unknown:$a"; return ;;
          *'*'*) echo main; return ;;
        esac ;;
    esac
  done
  if (( refs && (del || colon == refs) )); then echo delete
  elif (( refs == 0 )); then echo none
  else echo other; fi
}

parsed=0 real=0
for (( k = 0; k < ${#INV_SUB[@]}; k++ )); do
  sub=${INV_SUB[k]}
  IFS="$US" read -r -a iargs <<<"${INV_ARGS[k]}" || true
  case "$sub" in
    switch | checkout)
      # The branch it ends up on: the value of -b/-B/-c/-C/--orphan, else with -t/--track the
      # start point minus its remote, else the first name; none for a path checkout (--).
      nb="" pos="" want=0 track=0 paths=0
      for a in ${iargs[@]+"${iargs[@]}"}; do
        if (( want )); then nb=$a; want=0; continue; fi
        case "$a" in
          --) paths=1; break ;;
          -b | -B | -c | -C | --orphan) want=1 ;;
          -t | --track | --track=*) track=1 ;;
          -) [[ -n "$pos" ]] || pos=$a ;;
          -*) ;;
          *) [[ -n "$pos" ]] || pos=$a ;;
        esac
      done
      target=""
      if [[ -n "$nb" ]]; then target=$nb
      elif (( paths )); then target=""
      elif (( track )) && [[ -n "$pos" ]]; then target=${pos#*/}
      else target=$pos; fi
      case "$target" in
        main | master | -) ASK_SWITCH="git $sub ${iargs[*]:-}" ;;
        # $(gh repo view ...), $BRANCH, @{-1}: could be main; asks only if it then commits.
        @\{-*) [[ -n "$SWITCH_UNKNOWN" ]] || SWITCH_UNKNOWN="git $sub ${iargs[*]:-}" ;;
        *'$'* | *'`'*)
          # feat/$NAME can't be main: only a target whose literal text fits in main/master can.
          lit=$(sed -E 's/\$\((sub|cur)\)//g; s/\$\{[^}]*\}//g; s/\$[A-Za-z_][A-Za-z0-9_]*//g; s/\$[0-9@*#?$!-]//g' <<<"$target")
          # A brace left over (${B:-${D}}) means the parse failed: still unknown.
          if [[ "$lit" != *[!mainster\$\`]* || "$lit" == *[{}]* ]]; then
            [[ -n "$SWITCH_UNKNOWN" ]] || SWITCH_UNKNOWN="git $sub ${iargs[*]:-}"
          fi ;;
      esac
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
      esac
      # $(git branch --show-current) runs where the shell is, not in the repo -C or a git dir
      # points to: there it isn't the pushed repo's branch.
      if [[ "${INV_ARGS[k]}" == *'$(cur)'* ]] && [[ -n "${INV_C[k]}${INV_GD[k]}" || ${#GD_RAW[@]} -gt 0 ]]; then
        unknown "push destination \$(git ...) for another repo"
      fi ;;
  esac
  real=1
  # Directories this invocation could run in: its -C chain from every base, or the bases.
  dirs=()
  if [[ -n "${INV_C[k]}" ]]; then
    IFS="$US" read -r -a cs <<<"${INV_C[k]}" || true
    for b in "${BASES[@]}"; do
      d=$b
      for c in "${cs[@]}"; do d=$(resolve "$d" "$c" P); [[ "$d" == "$DYN" ]] && break; done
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
        d=$(resolve "$b" "$w" P)
        if [[ "$d" == "$DYN" ]]; then unknown "work tree $w"; elif [[ -d "$d" ]]; then check_dir "$d" || true; fi
      done
    done
  fi
done

# Nothing that can make a commit or move main (only switches, fast-forward pulls, deletions of
# other branches): done.
if (( ! real && old <= parsed )) && [[ -z "$ASK_UNKNOWN" ]]; then exit 0; fi
if (( real )) && [[ -n "$SWITCH_UNKNOWN" ]]; then unknown "the branch $SWITCH_UNKNOWN switches to"; fi

# GIT_DIR / GIT_WORK_TREE set apart from a git command apply to every invocation.
for g in ${GD_RAW[@]+"${GD_RAW[@]}"}; do check_gitdir "$g" "${BASES[@]}"; done
for w in ${WT_RAW[@]+"${WT_RAW[@]}"}; do
  for b in "${BASES[@]}"; do
    d=$(resolve "$b" "$w" P)
    if [[ "$d" == "$DYN" ]]; then unknown "work tree $w"; elif [[ -d "$d" ]]; then check_dir "$d" || true; fi
  done
done

# More pattern matches than parsed invocations (a script the parser can't see into, a comment):
# check the base directories, and ask when that text names another directory.
if (( old > parsed )); then
  for d in "${BASES[@]}"; do check_dir "$d" || true; done
  if grep -qE -- '-C|--git-dir|--work-tree|--chdir' <<<"$old_lines" ||
    grep -qE '(^|[[:space:];&|(`<>])(cd|pushd|env|sudo)[[:space:]]|GIT_DIR|GIT_WORK_TREE' <<<"$norm"; then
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
