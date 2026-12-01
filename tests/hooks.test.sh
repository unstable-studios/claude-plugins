#!/bin/bash
# Tests for the unst plugin's hook scripts and hooks/hooks.json. Needs bash, git and jq.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$HERE/../plugins/unst"
S="$PLUGIN/scripts"
PASS=0 FAIL=0
# Resolved (pwd -P), as post-edit-lint resolves the paths it checks.
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
check() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
contains() { case "$2" in *"$3"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); printf 'FAIL %s\n  want it to contain: %s\n  got: %s\n' "$1" "$3" "$2" ;; esac; }
# hook <script> <json> [env...]: run a hook with JSON on stdin, CI and CLAUDE_PROJECT_DIR
# unset unless given.
hook() { local s="$1" j="$2"; shift 2; OUT="$(printf '%s' "$j" | env -u CI -u CLAUDE_PROJECT_DIR "$@" bash "$S/$s" 2>&1)"; RC=$?; }
# in_dir <dir> <cmd...>: run a command in dir, in this shell, so OUT and RC stay set.
in_dir() { local d="$1"; shift; cd "$d" || exit 1; "$@"; cd "$HERE" || exit 1; }
repo() { git init -q -b "$2" "$1" && git -C "$1" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -q --allow-empty -m init; }

# ---- guard-main-branch ----
repo "$T/main" main
repo "$T/feat" feat/x
cmd() { jq -cn --arg c "$1" '{tool_input: {command: $c}}'; }
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'git commit -m x')"
check "guard: commit on main exits 0" "$RC" 0
check "guard: commit on main asks" "$(jq -r .hookSpecificOutput.permissionDecision <<<"$OUT")" ask
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'git -C . push origin HEAD')"
check "guard: git -C push on main asks" "$(jq -r .hookSpecificOutput.permissionDecision <<<"$OUT")" ask
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'echo hi && git push')"
check "guard: chained push on main asks" "$(jq -r .hookSpecificOutput.permissionDecision <<<"$OUT")" ask
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'git status')"
check "guard: git status on main is silent" "$RC:$OUT" "0:"
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git commit -m x')"
check "guard: commit on a branch is silent" "$RC:$OUT" "0:"
in_dir "$T" hook guard-main-branch.sh "$(cmd 'git commit -m x')"
check "guard: outside a repo is silent" "$RC:$OUT" "0:"
in_dir "$T/main" hook guard-main-branch.sh 'not json'
check "guard: bad input exits 0" "$RC" 0
# Each form targets the repo named by @R@ (its folder name @N@) from the other repo: it must
# ask when that repo is on main and stay silent when it's on a branch.
decision() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$OUT" 2>/dev/null || echo "invalid: $OUT"; }
forms=(
  'git -C @R@ commit -m x'
  '/usr/bin/git -C @R@ commit -m x'
  'git --no-pager -C @R@ commit -m x'
  'git -c user.name=t -p -C @R@ push origin HEAD'
  'git -C @T@ -C @N@ commit -m x'
  'git -C @T@ -C @N@/. -C ../@N@ push'
  'git --git-dir=@R@/.git --work-tree=@R@ commit -m x'
  'git --git-dir @R@/.git push'
  'GIT_DIR=@R@/.git git commit -m x'
  'env GIT_PAGER=cat git -C @R@ commit -m x'
  'cd @R@ && git commit -m x'
  'cd @T@; cd @N@; git push'
  'cd @R@; git --no-pager push 2>&1 | tail -n 5'
  '(cd @R@ && git commit -m x)'
  'bash -c "cd @R@ && git commit -m x"'
  'echo "$(git -C @R@ commit -m x)"'
  'x=`git -C @R@ push`'
  'cd @R@ && git add a && git commit -m "fix: x" && git push -u origin HEAD'
)
for f in "${forms[@]}"; do
  for pair in main:feat feat:main; do
    to=${pair%%:*} from=${pair#*:}
    c=${f//@R@/$T/$to}; c=${c//@N@/$to}; c=${c//@T@/$T}
    in_dir "$T/$from" hook guard-main-branch.sh "$(cmd "$c")"
    if [ "$to" = main ]; then check "guard: asks for main: $f" "$RC:$(decision)" "0:ask"
    else check "guard: silent for a branch: $f" "$RC:$OUT" "0:"; fi
  done
done
# The tool's cwd from the hook input wins over the hook's own directory.
in_dir "$T/feat" hook guard-main-branch.sh "$(jq -cn --arg d "$T/main" '{cwd: $d, tool_input: {command: "git commit -m x"}}')"
check "guard: uses the input's cwd" "$(decision)" ask
in_dir "$T/main" hook guard-main-branch.sh "$(jq -cn --arg d "$T/feat" '{cwd: $d, tool_input: {command: "git commit -m x"}}')"
check "guard: input cwd on a branch is silent" "$RC:$OUT" "0:"
# A subshell's cd doesn't move the commands after it.
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "(cd $T/main && git status); git commit -m x")"
check "guard: cd inside ( ) stays there" "$RC:$OUT" "0:"
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "(cd $T/feat && git status); git commit -m x")"
check "guard: back on main after ( )" "$(decision)" ask
# Words that only look like git commands: not read as commits (run from a branch, naming main).
for c in "echo \"git -C $T/main commit -m x\"" "git log --grep 'git -C $T/main commit'" "printf '%s' 'git -C $T/main push'" \
  "git status # then git -C $T/main commit" \
  "$(printf 'cat <<EOF\ngit -C %s/main commit -m x\nEOF' "$T")" "$(printf 'cat <<-"END"\n\tgit -C %s/main push\n\tEND\necho done' "$T")"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: not a commit: $c" "$RC:$OUT" "0:"
done
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'git log --grep commit')"
check "guard: git log --grep commit on main is silent" "$RC:$OUT" "0:"
# Quoted text that mentions a commit matches the old pattern once quotes are removed: the old
# check runs, so it asks on main and stays silent on a branch.
for c in 'echo "git commit -m x"' "printf '%s' 'git push'"; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: quoted text on main asks: $c" "$(decision)" ask
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: quoted text on a branch is silent: $c" "$RC:$OUT" "0:"
done
# The old pattern matches but no commit was parsed: falls back to the working directory.
for c in 'git status # then git commit' "$(printf 'cat <<EOF\ngit commit -m x\nEOF')"; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: old pattern on main still asks: $c" "$(decision)" ask
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: old pattern on a branch is silent: $c" "$RC:$OUT" "0:"
done
# Quoting or escaping the words doesn't get past the guard.
for c in 'g""it commit -m x' "'git' commit -m x" 'git co\mmit -m x' 'g\it "push"'; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: quoted words still ask: $c" "$(decision)" ask
done
# git commit or push behind a command it doesn't know asks, even from a branch.
for c in 'xargs git commit -m x' 'timeout 5 git push' "find . -name x -exec git -C $T/feat commit \\;"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: unknown wrapper asks: $c" "$(decision)" ask
done
# A directory an earlier command may create asks; one that's missing with nothing before it doesn't.
for c in "mkdir -p $T/new && git -C $T/new commit -m x" "git clone -q $T/main $T/new2 && cd $T/new2 && git push"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: a directory made earlier asks: $c" "$(decision)" ask
done
# Nesting deeper than it reads asks.
deep='git -C . commit -m x'; for _ in $(seq 1 55); do deep="echo \$($deep)"; done
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$deep")"
check "guard: nesting past the cap asks" "$(decision)" ask
# A long command (a commit message in a here-document) stays well within the hook's timeout.
body=$(for i in $(seq 1 200); do echo "- line $i: commit and push the git change, \"quoted\" (with parens) and \$vars"; done)
# A ~300 KB here-document stays fast too.
big=$(awk 'BEGIN { for (i = 0; i < 4000; i++) printf "- line %d: commit and push the git change, (parens) and $vars here\n", i }')
long3=$(printf 'git commit -F - <<'"'"'EOF'"'"'\n%s\nEOF' "$big")
start=$(date +%s)
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$long3")"
secs=$(( $(date +%s) - start ))
check "guard: ${#long3}-character here-document on a branch is silent" "$RC:$OUT" "0:"
if [ "$secs" -le 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL guard: ${#long3}-character command took ${secs}s"; fi
# Two forms: -F with a here-document, and the -m "$(cat <<'EOF' ... EOF)" form Claude uses.
long1=$(printf 'git commit -F - <<'"'"'EOF'"'"'\n%s\nEOF\ngh pr create --body "%s"' "$body" "$body")
long2=$(printf 'git commit -m "$(cat <<'"'"'EOF'"'"'\n%s\nEOF\n)" && git push -u origin HEAD' "$body")
for long in "$long1" "$long2"; do
  start=$(date +%s)
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$long")"
  check "guard: long command on a branch is silent (${long:0:20})" "$RC:$OUT" "0:"
  secs=$(( $(date +%s) - start ))
  if [ "$secs" -le 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL guard: long command took ${secs}s (${long:0:20})"; fi
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$long")"
  check "guard: long command on main asks (${long:0:20})" "$(decision)" ask
done
# A cd that runs in a subshell (background job, pipeline stage) doesn't move the commit.
for c in "cd $T/feat & git commit -m x" "cd $T/feat | git commit -m x" "cd $T/feat && git status & git commit -m x"; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: subshell cd doesn't carry: $c" "$(decision)" ask
done
# A cd that may not have run leaves the directory unknown.
for c in "test -n \"\$CI\" && cd $T/feat; git commit -m x" "cd $T/main || cd $T/feat; git commit -m x" \
  "test -d x && cd $T/feat || git push"; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: conditional cd asks: $c" "$(decision)" ask
done
# Only a plain cd in the list counts: before || (even || exit) it's unknown.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "cd $T/feat || exit 1; git commit -m x")"
check "guard: cd || exit asks" "$(decision)" ask
# A newline after && or | continues the list (round 2, finding 1).
for c in "$(printf 'test -n "$CI" &&\ncd ../feat\ngit commit')" "$(printf 'echo x |\ncd ../feat\ngit commit')"; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: cd after a continued line asks: $c" "$(decision)" ask
done
# A cd inside if/case/loops, a { } group or a function body (findings 2 and 3).
for c in 'if [ -n "$X" ]; then cd ../feat; fi; git commit' 'case x in x) cd ../feat ;; esac; git commit' \
  'for d in ../feat; do cd "$d"; done; git commit' 'while false; do cd ../feat; done; git commit' \
  '{ cd ../feat; } & git commit' '{ cd ../feat; } | cat; git commit' 'f() { cd ../feat; }; git commit'; do
  in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: cd in a control structure asks: $c" "$(decision)" ask
done
# Occurrences don't cancel out (finding 4): a here-document fed to bash plus a parsed push.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$(printf "bash <<'EOF'\ngit commit -m x\nEOF\n(cd ../feat && git push)")")"
check "guard: here-document script plus a parsed push asks on main" "$(decision)" ask
# "((" without a matching "))" is two subshells, not arithmetic.
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "((cd $T/feat) && git -C $T/main push)")"
check "guard: (( ) ) subshells are read" "$(decision)" ask
# More old-pattern matches than parsed commits: the old check runs too.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "git -C $T/feat commit -m x # and git commit")"
check "guard: an unparsed match on main asks" "$(decision)" ask
# Process substitution and arithmetic.
for c in "tee >(git -C $T/main commit -m x) </dev/null" "diff <(git -C $T/main push) x" \
  "(( n = 1 << 2 )); git -C $T/main commit -m x" "echo \$(( 1 << 2 )); git -C $T/main push"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: reads past substitutions and arithmetic: $c" "$(decision)" ask
done
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "(( n = 1 << 2 )); git -C $T/feat commit -m x")"
check "guard: arithmetic then a branch commit is silent" "$RC:$OUT" "0:"
# ~ in --git-dir, --work-tree and GIT_DIR=, and ANSI-C quoting.
for c in 'git --git-dir ~/main/.git --work-tree ~/main commit -m x' 'git --git-dir=~/main/.git push' \
  'GIT_DIR=~/main/.git git commit -m x' "\$'git' -C $T/main commit -m x" "git -C $T/main \$'commit' -m x"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")" HOME="$T"
  check "guard: expands and asks: $c" "$(decision)" ask
done
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'GIT_DIR=~/feat/.git git commit -m x')" HOME="$T"
check "guard: GIT_DIR=~ on a branch is silent" "$RC:$OUT" "0:"
# A git dir an earlier command may create asks.
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "git clone -q $T/main $T/m && GIT_DIR=$T/m/.git git commit -m x")"
check "guard: a git dir made earlier asks" "$(decision)" ask
# After a here-document, commands are read again.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "$(printf 'cat > f <<EOF\nx\nEOF\ngit commit -m x')")"
check "guard: commit after a here-document asks" "$(decision)" ask
# A target only the shell could work out asks.
for c in 'git -C "$REPO" commit -m x' 'cd "$(mktemp -d)" && git commit -m x' 'cd - && git push' 'git -C ~nobody/x commit'; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")"
  check "guard: unknown target asks: $c" "$(decision)" ask
done
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git -C "$HOME/nowhere-at-all" status')"
check "guard: unknown target but no commit is silent" "$RC:$OUT" "0:"
# A missing directory: git itself fails, nothing to ask.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd "git -C $T/missing commit -m x")"
check "guard: missing directory is silent" "$RC:$OUT" "0:"

# ---- nudge-speckit ----
# nudge_ctx: the additionalContext of the one PreToolUse JSON object in OUT (stdout and
# stderr), or "invalid" when OUT is anything else (Claude Code reads stdout as JSON only when
# it is a single object).
nudge_ctx() { jq -ser 'if length == 1 and (.[0] | type) == "object" then .[0] else error("not one object") end | select(.hookSpecificOutput.hookEventName == "PreToolUse") | .hookSpecificOutput.additionalContext | strings' <<<"$OUT" 2>/dev/null || echo invalid; }
OUT='{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"a"}}'
check "nudge_ctx: reads one object" "$(nudge_ctx)" a
OUT="$OUT"$'\n'"$OUT"
check "nudge_ctx: two objects are invalid" "$(nudge_ctx)" invalid
OUT='note'$'\n''{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"a"}}'
check "nudge_ctx: text before the object is invalid" "$(nudge_ctx)" invalid
edit() { jq -cn --arg t "${2:-Edit}" --arg f "$1" '{tool_name: $t, tool_input: {file_path: $f}}'; }
repo "$T/nospec" main
hook nudge-speckit.sh "$(edit "$T/nospec/a.ts")"
check "speckit: no .specify exits 0" "$RC" 0
contains "speckit: no .specify suggests spec-kit in additionalContext" "$(nudge_ctx)" "specify init --here"
contains "speckit: says how to turn the note off" "$(nudge_ctx)" "A .specifyignore file at the repo root turns this note off."
hook nudge-speckit.sh "$(edit "$T/nospec/a.ts")" CI=true
check "speckit: silent when CI is set" "$RC:$OUT" "0:"
mkdir -p "$T/nospec/.specify"
hook nudge-speckit.sh "$(edit "$T/nospec/a.ts")"
contains "speckit: .specify without specs nudges /speckit-specify in additionalContext" "$(nudge_ctx)" "/speckit-specify drafts one"
mkdir -p "$T/nospec/specs/001-x" && touch "$T/nospec/specs/001-x/spec.md"
hook nudge-speckit.sh "$(edit "$T/nospec/a.ts")"
check "speckit: specs present is silent" "$RC:$OUT" "0:"
repo "$T/ignored" main && touch "$T/ignored/.specifyignore"
hook nudge-speckit.sh "$(edit "$T/ignored/a.ts")"
check "speckit: .specifyignore is silent" "$RC:$OUT" "0:"
hook nudge-speckit.sh "$(edit "$T/nospec/a.ts" Read)"
check "speckit: other tools are ignored" "$RC:$OUT" "0:"
hook nudge-speckit.sh "$(edit "$T/not-a-repo/a.ts")"
check "speckit: outside a repo is silent" "$RC:$OUT" "0:"

# ---- nudge-echo-libs ----
P="$T/app"
mkdir -p "$P/src" "$P/node_modules/@unstable-studios/ui" "$P/node_modules/@unstable-studios/auth"
echo '# ui' > "$P/node_modules/@unstable-studios/ui/README.md"
printf "import { Button } from '@unstable-studios/ui'\nimport x from '@unstable-studios/auth'\n" > "$P/src/a.tsx"
hook nudge-echo-libs.sh "$(edit "$P/src/a.tsx")"
check "echo-libs: exits 0" "$RC" 0
contains "echo-libs: lists the README that exists in additionalContext" "$(nudge_ctx)" "→ $P/node_modules/@unstable-studios/ui/README.md"
contains "echo-libs: additionalContext carries the reminder" "$(nudge_ctx)" "echo-libs: This file imports @unstable-studios packages. Their docs are in these READMEs:"
case "$OUT" in *auth/README.md*) FAIL=$((FAIL+1)); echo "FAIL echo-libs: listed a missing README" ;; *) PASS=$((PASS+1)) ;; esac
hook nudge-echo-libs.sh "$(edit "$P/src/a.tsx")" CI=1
check "echo-libs: silent when CI is set" "$RC:$OUT" "0:"
echo 'const a = 1' > "$P/src/b.ts"
hook nudge-echo-libs.sh "$(edit "$P/src/b.ts")"
check "echo-libs: no imports is silent" "$RC:$OUT" "0:"
hook nudge-echo-libs.sh "$(edit "$P/README.md")"
check "echo-libs: non-source files are ignored" "$RC:$OUT" "0:"
hook nudge-echo-libs.sh "$(edit "$P/src/new.ts")"
check "echo-libs: a file not yet created is ignored" "$RC:$OUT" "0:"

# ---- post-edit-lint ----
echo 'x' > "$T/f.unknownext"
hook post-edit-lint.sh "$(edit "$T/f.unknownext")"
check "lint: unknown type exits 0" "$RC" 0
hook post-edit-lint.sh "$(edit "$T/missing.ts")"
check "lint: missing file exits 0" "$RC" 0
mkdir -p "$T/lint/node_modules/.bin" && git init -q "$T/lint"
# Only repos whose origin is an org repo on GitHub are linted.
git -C "$T/lint" remote add origin git@github.com:unstable-studios/lint.git
printf '#!/bin/sh\necho "$@" > "%s/eslint-args"\npwd -P > "%s/eslint-cwd"\nexit 1\n' "$T" "$T" > "$T/lint/node_modules/.bin/eslint"
chmod +x "$T/lint/node_modules/.bin/eslint"
echo 'const a = 1' > "$T/lint/a.ts"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts" Write)" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a failing eslint still exits 0" "$RC" 0
contains "lint: runs the session project's eslint with --fix" "$(cat "$T/eslint-args" 2>/dev/null)" "--fix $T/lint/a.ts"
check "lint: runs it from the project's root" "$(cat "$T/eslint-cwd" 2>/dev/null)" "$T/lint"
rm -f "$T/eslint-args"
mkdir -p "$T/lint/src" && echo 'const b = 1' > "$T/lint/src/b.ts"
hook post-edit-lint.sh "$(edit "$T/lint/src/b.ts")" CLAUDE_PROJECT_DIR="$T/lint/src/.."
check "lint: project dir given another way still matches" "$(cat "$T/eslint-args" 2>/dev/null)" "--no-error-on-unmatched-pattern --fix $T/lint/src/b.ts"
rm -f "$T/eslint-args"
# Another checkout with a planted eslint: never run, whatever the session's project is.
mkdir -p "$T/other/node_modules/.bin" && git init -q "$T/other"
printf '#!/bin/sh\ntouch "%s/planted-ran"\n' "$T" > "$T/other/node_modules/.bin/eslint"
chmod +x "$T/other/node_modules/.bin/eslint"
echo 'const c = 1' > "$T/other/c.ts"
hook post-edit-lint.sh "$(edit "$T/other/c.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: another repo's eslint doesn't run" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
hook post-edit-lint.sh "$(edit "$T/other/c.ts")"
check "lint: no CLAUDE_PROJECT_DIR, no project eslint" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts")"
check "lint: no CLAUDE_PROJECT_DIR skips the project's eslint too" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
# A symlinked file, or a symlinked directory, inside the project that points outside it.
ln -s "$T/other/c.ts" "$T/lint/link.ts"
hook post-edit-lint.sh "$(edit "$T/lint/link.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a symlinked file in the project is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
ln -s "$T/other" "$T/lint/linkdir"
hook post-edit-lint.sh "$(edit "$T/lint/linkdir/c.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a file under a symlinked directory is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
# A repo elsewhere whose core.worktree names the session's root: git would report that root.
git init -q "$T/evil" && git -C "$T/evil" config core.worktree "$T/lint"
echo 'const e = 1' > "$T/evil/e.ts"
hook post-edit-lint.sh "$(edit "$T/evil/e.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a repo whose core.worktree is the project is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
# A repo nested in the project, with its own eslint.config.js (JS ESLint would load).
git init -q "$T/lint/vendor/sub" && echo 'export default []' > "$T/lint/vendor/sub/eslint.config.js"
mkdir -p "$T/lint/vendor/sub/src" && echo 'const v = 1' > "$T/lint/vendor/sub/src/v.ts"
hook post-edit-lint.sh "$(edit "$T/lint/vendor/sub/src/v.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a file in a nested repo is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
echo 'const w = 1' > "$T/lint/vendor/w.ts"
hook post-edit-lint.sh "$(edit "$T/lint/vendor/w.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a file in a plain subdirectory still lints" "$(cat "$T/eslint-args" 2>/dev/null)" "--no-error-on-unmatched-pattern --fix $T/lint/vendor/w.ts"
rm -f "$T/eslint-args"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint" CI=true
check "lint: CI set skips the project's eslint" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
# A session started in a folder of repos (~/src): each repo lints with its own eslint.
# stub <dir> <tag>: an eslint that records its tag, arguments and working directory.
stub_eslint() { mkdir -p "$1/node_modules/.bin"; printf '#!/bin/sh\necho "%s $*" > "%s/eslint-args"\npwd -P > "%s/eslint-cwd"\n' "$2" "$T" "$T" > "$1/node_modules/.bin/eslint"; chmod +x "$1/node_modules/.bin/eslint"; }
mkdir -p "$T/src" && git init -q "$T/src/app" && stub_eslint "$T/src" folder && stub_eslint "$T/src/app" app
git -C "$T/src/app" remote add origin https://github.com/mkhnsn/app.git
mkdir -p "$T/src/app/lib" && echo 'const s = 1' > "$T/src/app/lib/s.ts"
hook post-edit-lint.sh "$(edit "$T/src/app/lib/s.ts")" CLAUDE_PROJECT_DIR="$T/src"
check "lint: a repo under the folder lints with its own eslint" "$(cat "$T/eslint-args" 2>/dev/null)" "app --no-error-on-unmatched-pattern --fix $T/src/app/lib/s.ts"
check "lint: and runs it from that repo's root" "$(cat "$T/eslint-cwd" 2>/dev/null)" "$T/src/app"
rm -f "$T/eslint-args"
echo 'const f = 1' > "$T/src/loose.ts"
hook post-edit-lint.sh "$(edit "$T/src/loose.ts")" CLAUDE_PROJECT_DIR="$T/src"
check "lint: a loose file outside any repo is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
rm -f "$T/eslint-args"
git init -q "$T/src/app/vendor/dep" && stub_eslint "$T/src/app/vendor/dep" dep && echo 'const n = 1' > "$T/src/app/vendor/dep/n.ts"
hook post-edit-lint.sh "$(edit "$T/src/app/vendor/dep/n.ts")" CLAUDE_PROJECT_DIR="$T/src"
check "lint: a repo nested in a repo under the folder is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
# Origins: other owners, other hosts and no origin are skipped; each org form lints.
git init -q "$T/src/third" && stub_eslint "$T/src/third" third && echo 'const t = 1' > "$T/src/third/t.ts"
for o in https://github.com/someone-else/third.git git@github.com:unstable-studios-fork/third.git https://gitlab.com/unstable-studios/third.git https://github.com.evil.example/unstable-studios/third.git; do
  git -C "$T/src/third" remote remove origin 2>/dev/null; git -C "$T/src/third" remote add origin "$o"
  hook post-edit-lint.sh "$(edit "$T/src/third/t.ts")" CLAUDE_PROJECT_DIR="$T/src"
  check "lint: origin $o is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
done
git -C "$T/src/third" remote remove origin
hook post-edit-lint.sh "$(edit "$T/src/third/t.ts")" CLAUDE_PROJECT_DIR="$T/src"
check "lint: a repo with no origin is skipped" "$RC:$(cat "$T/eslint-args" 2>/dev/null)" "0:"
for o in https://github.com/unstable-studios/third ssh://git@github.com/mkhnsn/third.git git@github.com:unstable-studios/third.git; do
  git -C "$T/src/third" remote remove origin 2>/dev/null; git -C "$T/src/third" remote add origin "$o"
  hook post-edit-lint.sh "$(edit "$T/src/third/t.ts")" CLAUDE_PROJECT_DIR="$T/src"
  check "lint: origin $o lints" "$(cat "$T/eslint-args" 2>/dev/null)" "third --no-error-on-unmatched-pattern --fix $T/src/third/t.ts"
  rm -f "$T/eslint-args"
done
check "lint: no planted eslint ran in any case" "$([ -e "$T/planted-ran" ] && echo ran)" ""

# ---- hooks that need jq exit 0 quietly without it ----
mkdir -p "$T/nojq"
for s in nudge-speckit.sh nudge-echo-libs.sh post-edit-lint.sh guard-main-branch.sh; do
  OUT="$(printf '%s' "$(edit "$T/lint/a.ts")" | env -u CI PATH="$T/nojq" "$BASH" "$S/$s" 2>&1)"; RC=$?
  check "no jq: $s exits 0 quietly" "$RC:$OUT" "0:"
done

# ---- session-conventions ----
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN" bash "$S/session-conventions.sh" </dev/null)"; RC=$?
check "conventions: exits 0" "$RC" 0
check "conventions: SessionStart output" "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" SessionStart
ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$OUT")"
for h in "## Writing" "## Working" "## Git and PRs" "unst:reviewer" "/unst:pr" "needs-action" "needs-input"; do contains "conventions: has $h" "$ctx" "$h"; done
case "$ctx" in *"user-invocable"*|---*) FAIL=$((FAIL+1)); echo "FAIL conventions: frontmatter leaked into the context" ;; *) PASS=$((PASS+1)) ;; esac
# Claude Code caps additionalContext at 10,000 characters.
n="$(printf '%s' "$ctx" | wc -m | tr -d ' ')"
if [ "$n" -lt 10000 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL conventions: $n characters, cap is 10,000"; fi
OUT="$(CLAUDE_PLUGIN_ROOT="$T/nowhere" bash "$S/session-conventions.sh" </dev/null)"; RC=$?
check "conventions: missing file is silent" "$RC:$OUT" "0:"
OUT="$(env -u CLAUDE_PLUGIN_ROOT bash "$S/session-conventions.sh" </dev/null | jq -r .hookSpecificOutput.hookEventName)"
check "conventions: finds the plugin root without CLAUDE_PLUGIN_ROOT" "$OUT" SessionStart
for ev in SessionStart SubagentStart; do
  OUT="$(jq -cn --arg e "$ev" '{hook_event_name: $e, agent_type: "unst:reviewer"}' | CLAUDE_PLUGIN_ROOT="$PLUGIN" bash "$S/session-conventions.sh")"
  check "conventions: answers $ev as $ev" "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" "$ev"
  contains "conventions: $ev carries the conventions" "$(jq -r .hookSpecificOutput.additionalContext <<<"$OUT")" "## Git and PRs"
done
OUT="$(echo '{"hook_event_name": "PreToolUse"}' | CLAUDE_PLUGIN_ROOT="$PLUGIN" bash "$S/session-conventions.sh" | jq -r .hookSpecificOutput.hookEventName)"
check "conventions: another event name falls back to SessionStart" "$OUT" SessionStart
for ev in SessionStart SubagentStart; do
  check "hooks.json: $ev runs session-conventions" \
    "$(jq -r --arg e "$ev" '.hooks[$e][].hooks[].args[]' "$PLUGIN/hooks/hooks.json")" '${CLAUDE_PLUGIN_ROOT}/scripts/session-conventions.sh'
done

# ---- hooks.json and .mcp.json point at scripts that exist ----
for p in $(jq -r '.hooks[][].hooks[] | (.args // [])[], .command' "$PLUGIN/hooks/hooks.json" | grep CLAUDE_PLUGIN_ROOT); do
  f="${p//\$\{CLAUDE_PLUGIN_ROOT\}/$PLUGIN}"
  if [ -x "$f" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL hooks.json: $p is not an executable file"; fi
done
h="$(jq -r '.mcpServers.cloudflare.headersHelper' "$PLUGIN/.mcp.json" | tr -d '"')"
f="${h//\$\{CLAUDE_PLUGIN_ROOT\}/$PLUGIN}"
if [ -x "$f" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL .mcp.json: $h is not an executable file"; fi

echo "hooks: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
