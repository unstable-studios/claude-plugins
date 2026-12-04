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
decision() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$OUT" 2>/dev/null || echo "invalid: $OUT"; }
# guard_asks <from> <label> <command> / guard_silent: run from $T/<from>.
guard_asks() { in_dir "$T/$1" hook guard-main-branch.sh "$(cmd "$3")"; check "guard asks: $2" "$RC:$(decision)" "0:ask"; }
guard_silent() { in_dir "$T/$1" hook guard-main-branch.sh "$(cmd "$3")"; check "guard silent: $2" "$RC:$OUT" "0:"; }
guard_asks main "commit on main" 'git commit -m x'
guard_asks main "git -C . push on main" 'git -C . push origin HEAD'
guard_asks main "chained push on main" 'echo hi && git push'
guard_silent main "git status on main" 'git status'
# A trigger word after git on the same line counts for the fallback, so on main this asks;
# on a branch it's silent.
guard_asks main "git log --grep commit on main (fallback)" 'git log --grep commit'
guard_silent feat "git log --grep commit on a branch" 'git log --grep commit'
guard_silent feat "commit on a branch" 'git commit -m x'
guard_silent feat "push of the branch to its own remote branch" 'git push -u origin HEAD'
guard_silent feat "push naming the branch" 'git push origin feat/x'
guard_silent feat "push HEAD:feat/x" 'git push origin HEAD:feat/x'
in_dir "$T" hook guard-main-branch.sh "$(cmd 'git commit -m x')"
check "guard: outside a repo is silent" "$RC:$OUT" "0:"
in_dir "$T/main" hook guard-main-branch.sh 'not json'
check "guard: bad input exits 0" "$RC" 0

# Forms that name the target repo directly (-C, --git-dir, GIT_DIR=): from the other checkout,
# ask when the target is main, silent when it's a branch.
direct=(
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
  'echo "$(git -C @R@ commit -m x)"'
  'x=`git -C @R@ push`'
  'tee >(git -C @R@ commit -m x) </dev/null'
  '(( n = 1 << 2 )); git -C @R@ commit -m x'
  'echo $(( 1 << 2 )); git -C @R@ push'
  'find . -name x -exec git -C @R@ commit \;'
)
# Forms that move into the target with cd: the start directory is a candidate too, so they ask
# from a main checkout whatever the target, and from a branch checkout when the target is main.
viacd=(
  'cd @R@ && git commit -m x'
  'cd @T@; cd @N@; git push'
  'cd @R@; git --no-pager push 2>&1 | tail -n 5'
  '(cd @R@ && git commit -m x)'
  'bash -c "cd @R@ && git commit -m x"'
  'cd @R@ && git add a && git commit -m "fix: x" && git push -u origin HEAD'
  'pushd @R@ && git commit -m x'
)
sub() { local c=${1//@R@/$T/$2}; c=${c//@N@/$2}; printf '%s' "${c//@T@/$T}"; }
for f in "${direct[@]}"; do
  guard_asks feat "direct, main target: $f" "$(sub "$f" main)"
  guard_silent main "direct, branch target: $f" "$(sub "$f" feat)"
done
for f in "${viacd[@]}"; do
  guard_asks feat "cd, main target: $f" "$(sub "$f" main)"
  guard_asks main "cd from a main checkout: $f" "$(sub "$f" feat)"
  guard_silent feat "cd between branches: $f" "$(sub "$f" feat)"
done
# The tool's cwd from the hook input wins over the hook's own directory.
in_dir "$T/feat" hook guard-main-branch.sh "$(jq -cn --arg d "$T/main" '{cwd: $d, tool_input: {command: "git commit -m x"}}')"
check "guard: uses the input's cwd" "$(decision)" ask
in_dir "$T/main" hook guard-main-branch.sh "$(jq -cn --arg d "$T/feat" '{cwd: $d, tool_input: {command: "git commit -m x"}}')"
check "guard: input cwd on a branch is silent" "$RC:$OUT" "0:"

# Every cd target counts, wherever it is: no control flow is modeled (#21's review repros).
for c in "(cd $T/main && git status); git commit -m x" "cd $T/main & git commit -m x" "cd $T/main | git commit -m x" \
  "test -n \"\$CI\" && cd $T/main; git commit -m x" "cd $T/feat || cd $T/main; git commit -m x" \
  "cd $T/main || exit 1; git commit -m x" \
  "$(printf 'test -n "$CI" &&\ncd ../main\ngit commit')" "$(printf 'echo x |\ncd ../main\ngit commit')" \
  "$(printf 'true &&\nls\ncd ../main\ngit commit')" \
  'if [ -n "$X" ]; then cd ../main; fi; git commit' 'case x in x) cd ../main ;; esac; git commit' \
  '(case x in x) cd ../main ;; esac); git commit' 'for d in x; do cd ../main; done; git commit' \
  '{ cd ../main; } & git commit' '{ cd ../main; } | cat; git commit' 'f() { cd ../main; }; git commit' \
  "((cd $T/feat) && git -C $T/main push)"; do
  guard_asks feat "a cd or -C to main anywhere: $c" "$c"
done
guard_asks main "a here-document script plus a parsed push" "$(printf "bash <<'EOF'\ngit commit -m x\nEOF\n(cd ../feat && git push)")"
guard_asks feat "a bare pushd" 'pushd && git commit -m x'

# #24: pushes that name main, a switch to main, export GIT_DIR, env/sudo directories, other
# commit-making subcommands, and scripts in strings.
for c in 'git push origin HEAD:main' 'git push origin feat/x:main' 'git push origin +HEAD:refs/heads/main' \
  'git push origin main' 'git push origin master' 'git push --all origin' 'git push --mirror origin' \
  'git switch main && git merge --ff-only feat/x && git push' 'git checkout main; git commit -m x' \
  "export GIT_DIR=$T/main/.git; git commit -m x" "GIT_DIR=$T/main/.git; export GIT_DIR; git commit -m x" \
  "sudo -D $T/main git commit -m x" "sudo --chdir=$T/main git commit -m x" \
  "env --chdir=$T/main git commit -m x" "env -C $T/main git commit -m x" \
  "xargs -I{} sh -c 'cd $T/main && git commit -m x'" "find . -exec sh -c 'git -C $T/main push' \\;" \
  "eval \"cd $T/main; git commit -m x\"" "watch \"git -C $T/main push\"" "su -c \"git -C $T/main commit\"" \
  "dash -c 'git -C $T/main commit -m x'"; do
  guard_asks feat "#24: $c" "$c"
done
for s in merge cherry-pick revert am pull; do
  guard_asks main "git $s on main" "git $s x"
  guard_silent feat "git $s on a branch" "git $s x"
done
guard_silent feat "xargs git commit on a branch" 'xargs git commit -m x'
guard_asks main "xargs git commit on main" 'xargs git commit -m x'
# A flat command with many substitutions and a push stays silent on a branch.
flat='git push'; for _ in $(seq 1 120); do flat="echo \$(true); $flat"; done
guard_silent feat "120 flat substitutions and a push" "$flat"
# Nesting past what it reads, with a commit inside: asks.
deep='git -C . commit -m x'; for _ in $(seq 1 105); do deep="echo \$($deep)"; done
guard_asks feat "nesting past the cap with a commit in it" "$deep"

# Text it can't read as a command (a comment, a here-document body, a quoted string) that has
# a commit naming another directory asks; without one, only the base directories count.
for c in "git status # then git -C $T/main commit" \
  "$(printf 'cat <<EOF\ngit -C %s/main commit -m x\nEOF' "$T")" "$(printf 'cat <<-"END"\n\tgit -C %s/main push\n\tEND\necho done' "$T")" \
  "echo \"git -C $T/main commit -m x\"" "printf '%s' 'git -C $T/main push'" \
  "$(printf 'cat <<EOF\ngit -C %s/main push>/dev/null\nEOF' "$T")" "echo 'cd $T/main && git commit' > notes.txt"; do
  guard_asks feat "unread text naming another directory: $c" "$c"
done
# Commit messages that mention git don't ask on a branch.
guard_silent feat "a message mentioning a push to main" 'git commit -m "never git push origin main"'
guard_silent feat "a message mentioning cd" 'git commit -m "cd into app" && git push -u origin HEAD'
# A here-document fed to a shell is a script; $( ) and backticks run in an unquoted body.
guard_asks feat "a here-document fed to bash" "$(printf "bash <<'EOF'\ngit -C %s/main commit -am x\nEOF" "$T")"
guard_asks feat "a here-document fed to sh -s" "$(printf "sh -s <<EOF\ncd %s/main && git push\nEOF" "$T")"
guard_asks feat "\$( ) in an unquoted here-document" "$(printf 'cat <<EOF\n$(git -C %s/main push)\nEOF' "$T")"
guard_asks feat "backticks in an unquoted here-document" "$(printf 'cat <<EOF\n`git -C %s/main push`\nEOF' "$T")"
guard_silent feat "\$( ) in a quoted here-document" "$(printf "cat <<'EOF'\n\$(git push)\nEOF\ngit commit -m x")"
# Backslash-newlines and option values with spaces.
guard_asks main "g\\ newline it push" "$(printf 'g\\\nit push')"
guard_asks feat "git -C main \\ newline commit" "$(printf 'git -C %s/main \\\n  commit -m x' "$T")"
mkdir -p "$T/my repo" && repo "$T/my repo/r" main
guard_asks feat "-C with a space in the path" "git -C \"$T/my repo/r\" commit -m x"
guard_asks main "-c with a space in the value" 'git -c "user.name=A B" commit -m x'
# switch/checkout: a new branch from main, or a path checkout, isn't a switch to main.
guard_silent feat "checkout -b from main" 'git checkout -b y main && git commit -m x'
guard_silent feat "switch -c from main" 'git switch -c y main && git commit -m x'
guard_silent feat "checkout of a file from main" 'git checkout main -- a.txt && git commit -m x'
# The post-merge cleanup is silent.
guard_silent feat "post-merge cleanup" 'git checkout main && git pull --ff-only && git branch -d feat/x && git push origin --delete feat/x'
guard_silent feat "push deleting a branch with :ref" 'git push origin :feat/old'
guard_asks feat "push deleting main" 'git push origin --delete main'
guard_asks feat "git switch main then pull (not --ff-only)" 'git switch main && git pull'
# More push destinations: heads/main, globs, $-destinations, and a push with no refspec whose
# upstream is main.
guard_asks feat "push HEAD:heads/main" 'git push origin HEAD:heads/main'
guard_asks feat "push a glob" "git push origin 'refs/heads/*:refs/heads/*'"
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git push origin HEAD:$BRANCH')"
check "guard asks: push to a \$ destination, naming it" "$(decision):$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$OUT" | grep -c 'HEAD:\$BRANCH')" "ask:1"
repo "$T/up" feat/u
git -C "$T/up" remote add origin "$T/main" && git -C "$T/up" update-ref refs/remotes/origin/main HEAD
git -C "$T/up" config branch.feat/u.remote origin && git -C "$T/up" config branch.feat/u.merge refs/heads/main
git -C "$T/up" config push.default upstream
guard_asks up "git push whose upstream is main" 'git push'
guard_silent up "git push origin HEAD from that branch" 'git push origin HEAD'
# subtree, submodule foreach, find -execdir and inline aliases.
guard_asks main "git subtree push" 'git subtree push --prefix x origin feat/x'
guard_silent feat "git subtree push on a branch" 'git subtree push --prefix x origin feat/x'
guard_asks main "git submodule foreach commit" "git submodule foreach 'git commit -am x'"
guard_asks feat "find -execdir git commit" 'find . -name x -execdir git commit -m x \;'
guard_asks main "an inline alias for commit" 'git -c alias.ci=commit ci -m x'
guard_silent feat "an inline alias on a branch" 'git -c alias.ci=commit ci -m x'
# -C through a symlink.
ln -s "$T/main" "$T/link"
guard_asks feat "-C through a symlink to main" "git -C $T/link commit -m x"
# The ask names what it couldn't work out.
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git -C "$REPO" commit -m x')"
check "guard: the reason names the target" "$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$OUT" | grep -c 'REPO')" 1
# Round 2 repros.
# No crash when a git word has no subcommand (the hook would fail open).
guard_asks main "command -v git, then commit" 'command -v git >/dev/null && git commit -am x'
guard_asks main "which git, then commit" 'which git && git commit -am x'
guard_asks main "git -C as the last word" 'git commit -m x; git -C'
# -b/-B/-c/-C/--orphan main and --track origin/main end on main.
guard_asks feat "checkout -B main origin/main, then commit" 'git checkout -B main origin/main && git commit -am x'
guard_asks feat "switch -C main, then commit" 'git switch -C main && git commit -am x'
guard_asks feat "checkout --track origin/main, then commit" 'git checkout --track origin/main && git commit -am x'
# One :ref doesn't make the whole push a deletion.
guard_asks main "push :old plus HEAD from main" 'git push origin :feat/old HEAD'
# Here-strings and printf strings fed to a shell.
guard_asks feat "bash <<< with -C main" "bash <<<'git -C $T/main commit -am x'"
guard_asks feat "bash <<< with cd main" "bash <<<\"cd $T/main && git commit -am x\""
guard_asks feat "printf piped to bash" "printf 'cd $T/main\\ngit commit -am x\\n' | bash"
# The fallback counts the loose pattern; shell -c with more letters; env and sudo name places.
guard_asks main "a here-document piped to bash with a spaced -c value" "$(printf "cat <<'EOF' | bash\ngit -c \"user.name=Claude Bot\" commit -am x\nEOF")"
guard_asks feat "bash -ce with env -C main" "bash -ce 'env -C $T/main git commit -am x'"
# The post-merge cleanup from main, a pushd/popd round trip, and a push to the current branch.
guard_silent main "post-merge cleanup from main" 'git checkout main && git pull --ff-only && git branch -d feat/x && git push origin --delete feat/x'
guard_silent feat "pushd and popd between branches" "pushd $T/feat && git commit -m x && popd"
guard_silent feat "push to \$(git branch --show-current)" 'git push origin "$(git branch --show-current)"'
# Round 3 repros: a switch to a branch it can't read, and a $( ) push destination other than the
# current branch.
guard_asks feat "switch to \$(gh ...), merge and push" 'git switch "$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)" && git merge --no-ff feat/x && git push'
guard_asks feat "checkout \$BRANCH, then commit" 'git checkout "$BRANCH" && git commit -am x'
guard_asks feat "checkout backtick target, then commit" 'git checkout `cat b` && git commit -am x'
guard_asks feat "checkout @{-1}, then commit" 'git checkout @{-1} && git commit -am x'
guard_silent feat "switch to \$BRANCH without a commit" 'git switch "$BRANCH"'
guard_asks feat "push to HEAD:\$(rev-parse origin/HEAD | cut)" 'git push origin "HEAD:$(git rev-parse --abbrev-ref origin/HEAD | cut -d/ -f2)"'
guard_asks feat "push to feature-\$(git branch --show-current)" 'git push origin "HEAD:x-$(git branch --show-current)"'
guard_silent feat "push to HEAD:\$(git rev-parse --abbrev-ref HEAD)" 'git push origin "HEAD:$(git rev-parse --abbrev-ref HEAD)"'
guard_silent feat "push to \`git symbolic-ref --short HEAD\`" 'git push origin `git symbolic-ref --short HEAD`'
guard_silent feat "push -u origin \$(git branch --show-current)" 'git push -u origin $(git branch --show-current)'
# Round 4: $(git branch --show-current) runs in the shell's directory, not the -C repo's; a new
# branch with literal text around a variable can't be main.
guard_asks main "-C feat push HEAD:\$(git branch --show-current) from main" "git -C $T/feat push origin HEAD:\$(git branch --show-current)"
guard_asks main "--git-dir feat push \$(git branch --show-current) from main" "git --git-dir=$T/feat/.git push origin \$(git branch --show-current)"
guard_asks main "GIT_DIR=feat push \$(git branch --show-current) from main" "GIT_DIR=$T/feat/.git git push origin \$(git branch --show-current)"
guard_silent feat "checkout -b feat/\$NAME, then commit" 'git checkout -b "feat/$NAME" && git commit -am x'
guard_silent feat "switch -c fix/\$(date), commit and push" 'git switch -c "fix/$(date +%s)" && git commit -am x && git push -u origin HEAD'
guard_asks feat "checkout ma\$X, then commit" 'git checkout "ma$X" && git commit -am x'
guard_asks feat "checkout \$1, then commit" 'git checkout "$1" && git commit -am x'
guard_asks feat "bash -c checkout \$1, then commit" "bash -c 'git checkout \"\$1\" && git commit -am x' _ main"
guard_asks feat "checkout \$@, then commit" 'git checkout "$@" && git commit -am x'
guard_asks feat "checkout nested \${B:-\${D}}, then commit" 'git checkout "${B:-${D}}" && git commit -am x'
# Many invocations in one command: git runs once per place.
repo "$T/mono20" feat/m
many=""
for p in $(seq 1 20); do mkdir -p "$T/mono20/packages/p$p"; many+="git -C packages/p$p commit -m x && git -C packages/p$p push origin HEAD && "; done
start=$(date +%s)
guard_silent mono20 "20 packages x commit and push" "${many}true"
secs=$(( $(date +%s) - start ))
if [ "$secs" -le 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL guard: 20 packages x commit and push took ${secs}s"; fi
# A typed-out monorepo loop: candidates are deduplicated, so it stays fast.
repo "$T/mono" feat/m
loop=""
for p in a b c d e f g h i; do mkdir -p "$T/mono/packages/$p"; loop+="cd packages/$p && npm test && cd ../.. && "; done
start=$(date +%s)
guard_silent mono "a monorepo loop on a branch" "${loop}git commit -m x"
secs=$(( $(date +%s) - start ))
if [ "$secs" -le 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL guard: the monorepo loop took ${secs}s"; fi
for c in 'echo "git commit -m x"' "printf '%s' 'git push'" 'git status # then git commit' "$(printf 'cat <<EOF\ngit commit -m x\nEOF')"; do
  guard_asks main "mentions on main: $c" "$c"
  guard_silent feat "mentions on a branch: $c" "$c"
done
guard_asks main "an unparsed match next to a parsed one" "git -C $T/feat commit -m x # and git commit"
guard_asks main "a commit after a here-document" "$(printf 'cat > f <<EOF\nx\nEOF\ngit commit -m x')"
# Quoting or escaping doesn't get past it.
for c in 'g""it commit -m x' "'git' commit -m x" 'git co\mmit -m x' 'g\it "push"' "\$'git' commit -m x"; do
  guard_asks main "quoted words: $c" "$c"
done
# ~ and $HOME are expanded; other $, globs, cd -, popd and missing directories ask.
for c in 'git --git-dir ~/main/.git --work-tree ~/main commit -m x' 'git --git-dir=~/main/.git push' \
  'GIT_DIR=~/main/.git git commit -m x' 'git -C $HOME/main push' "\$'git' -C $T/main commit -m x" "git -C $T/main \$'commit' -m x"; do
  in_dir "$T/feat" hook guard-main-branch.sh "$(cmd "$c")" HOME="$T"
  check "guard asks: expands: $c" "$(decision)" ask
done
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'GIT_DIR=~/feat/.git git commit -m x')" HOME="$T"
check "guard silent: GIT_DIR=~ on a branch" "$RC:$OUT" "0:"
for c in 'git -C "$REPO" commit -m x' 'cd "$(mktemp -d)" && git commit -m x' 'cd - && git push' \
  'git -C ~nobody/x commit' "git -C $T/missing commit -m x" "mkdir -p $T/new && git -C $T/new commit -m x" \
  "git clone -q $T/main $T/new2 && cd $T/new2 && git push" "git clone -q $T/main $T/m && GIT_DIR=$T/m/.git git commit -m x"; do
  guard_asks feat "unknown target: $c" "$c"
done
guard_silent feat "unknown target but no commit" 'git -C "$HOME/nowhere-at-all" status'

# Long commands stay fast: a ~275 KB here-document, a 200-line -F here-document plus a PR body,
# and Claude's -m "$(cat <<'EOF' ... EOF)" form.
body=$(for i in $(seq 1 200); do echo "- line $i: commit and push the git change, \"quoted\" (with parens) and \$vars"; done)
big=$(awk 'BEGIN { for (i = 0; i < 4000; i++) printf "- line %d: commit and push the git change, (parens) and $vars here\n", i }')
long3=$(printf 'git commit -F - <<'"'"'EOF'"'"'\n%s\nEOF' "$big")
long1=$(printf 'git commit -F - <<'"'"'EOF'"'"'\n%s\nEOF\ngh pr create --body "%s"' "$body" "$body")
long2=$(printf 'git commit -m "$(cat <<'"'"'EOF'"'"'\n%s\nEOF\n)" && git push -u origin HEAD' "$body")
# The JSON is built from stdin: Linux caps one argument at 128 KB, so `jq --arg` can't take it.
for long in "$long3" "$long1" "$long2"; do
  json=$(printf '%s' "$long" | jq -Rsc '{tool_input: {command: .}}')
  check "guard: ${#long}-character command JSON built" "$(jq -r '.tool_input.command | length' <<<"$json")" "${#long}"
  start=$(date +%s)
  in_dir "$T/feat" hook guard-main-branch.sh "$json"
  secs=$(( $(date +%s) - start ))
  check "guard silent: ${#long}-character command on a branch" "$RC:$OUT" "0:"
  if [ "$secs" -le 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL guard: ${#long}-character command took ${secs}s"; fi
  in_dir "$T/main" hook guard-main-branch.sh "$json"
  check "guard asks: ${#long}-character command on main" "$(decision)" ask
done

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
# Once per session and agent: the same session_id nudges once, a new one nudges again, and a
# subagent (same session_id, its own agent_id) gets its own.
sedit() { jq -cn --arg f "$1" --arg s "$2" --arg a "${3:-}" '{session_id: $s, tool_name: "Edit", tool_input: {file_path: $f}} + (if $a == "" then {} else {agent_id: $a} end)'; }
mkdir -p "$T/tmp"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-1)" TMPDIR="$T/tmp"
contains "speckit: first edit in a session nudges" "$(nudge_ctx)" "specify init --here"
hook nudge-speckit.sh "$(sedit "$T/nospec/b.ts" sess-1)" TMPDIR="$T/tmp"
check "speckit: second edit in the same session is silent" "$RC:$OUT" "0:"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-1 agent-a)" TMPDIR="$T/tmp"
contains "speckit: a subagent of the session nudges" "$(nudge_ctx)" "specify init --here"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-1 agent-a)" TMPDIR="$T/tmp"
check "speckit: the same subagent again is silent" "$RC:$OUT" "0:"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-1 agent-b)" TMPDIR="$T/tmp"
contains "speckit: another subagent nudges" "$(nudge_ctx)" "specify init --here"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-2)" TMPDIR="$T/tmp"
contains "speckit: a new session nudges again" "$(nudge_ctx)" "specify init --here"
check "speckit: markers are in a per-user folder, mode 700" "$(ls -ld "$T/tmp/unst-nudge-speckit-$(id -u)" | cut -c1-10)" "drwx------"
# Each kind has its own marker: once spec-kit is set up, "no specs yet" still goes out once.
repo "$T/kinds" main
hook nudge-speckit.sh "$(sedit "$T/kinds/a.ts" sess-k)" TMPDIR="$T/tmp"
contains "speckit: kinds: no spec-kit nudges" "$(nudge_ctx)" "specify init --here"
mkdir -p "$T/kinds/.specify"
hook nudge-speckit.sh "$(sedit "$T/kinds/a.ts" sess-k)" TMPDIR="$T/tmp"
contains "speckit: kinds: no specs yet nudges once too" "$(nudge_ctx)" "/speckit-specify drafts one"
hook nudge-speckit.sh "$(sedit "$T/kinds/a.ts" sess-k)" TMPDIR="$T/tmp"
check "speckit: kinds: and then it's silent" "$RC:$OUT" "0:"
# No session_id: every time.
for k in 1 2; do
  hook nudge-speckit.sh "$(edit "$T/nospec/a.ts")" TMPDIR="$T/tmp"
  contains "speckit: no session_id nudges every time ($k)" "$(nudge_ctx)" "specify init --here"
done
# Markers older than 7 days are pruned.
touch -t 202001010000 "$T/tmp/unst-nudge-speckit-$(id -u)/old-sess.init"
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-3)" TMPDIR="$T/tmp"
check "speckit: an old marker is pruned" "$([ -e "$T/tmp/unst-nudge-speckit-$(id -u)/old-sess.init" ] && echo kept)" ""
hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" ../../escape)" TMPDIR="$T/tmp"
contains "speckit: an odd session_id nudges without a marker" "$(nudge_ctx)" "specify init --here"
check "speckit: no marker outside the marker folder" "$(find "$T" -name '*escape*' | wc -l | tr -d ' ')" 0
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
# Synchronous: the fixer is done when the hook returns, and Claude hears when it changed the file.
check "hooks.json: post-edit-lint isn't async" "$(jq -r '.hooks.PostToolUse[].hooks[] | select(.args[0] | endswith("post-edit-lint.sh")) | .async // false' "$PLUGIN/hooks/hooks.json")" false
check "hooks.json: post-edit-lint timeout is above LINT_SECONDS" "$(jq -r '.hooks.PostToolUse[].hooks[] | select(.args[0] | endswith("post-edit-lint.sh")) | .timeout' "$PLUGIN/hooks/hooks.json")" 10
cp "$T/lint/node_modules/.bin/eslint" "$T/eslint-recording"
printf '#!/bin/sh\nfor a; do f=$a; done\necho "// fixed" >> "$f"\n' > "$T/lint/node_modules/.bin/eslint"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint"
check "lint: a fix that changed the file is reported" "$RC:$(jq -r '.hookSpecificOutput.hookEventName + " " + .hookSpecificOutput.additionalContext' <<<"$OUT" 2>/dev/null)" \
  "0:PostToolUse post-edit-lint: eslint --fix changed $T/lint/a.ts after this edit, so the file on disk differs from the edit's result."
contains "lint: the fix was applied before the hook returned" "$(cat "$T/lint/a.ts")" "// fixed"
# A hung linter is stopped LINT_SECONDS after the hook started, with everything it started: a
# wrapper (no exec) whose child writes late, and one that ignores TERM (the KILL a second later).
# LINT_SECONDS=2: at 1, bash's whole-second SECONDS can already read 1 when the fixer starts,
# and a spent budget skips the fixer.
echo 'const a = 1' > "$T/lint/a.ts"
stopped() { echo "post-edit-lint: eslint --fix was stopped $1 s after the hook started; $T/lint/a.ts was not linted."; }
printf '#!/bin/sh\n( sleep 4; echo "// late" >> "%s/lint/a.ts" ) &\nwait\n' "$T" > "$T/stub-spawn"
printf '#!/bin/sh\ntrap "" TERM\nsleep 4\necho "// late" >> "%s/lint/a.ts"\n' "$T" > "$T/stub-noterm"
for stub in stub-spawn stub-noterm; do
  cp "$T/$stub" "$T/lint/node_modules/.bin/eslint"; chmod +x "$T/lint/node_modules/.bin/eslint"
  start=$(date +%s)
  hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint" LINT_SECONDS=2
  secs=$(( $(date +%s) - start ))
  check "lint: $stub is stopped and says so" "$RC:$(jq -r .hookSpecificOutput.additionalContext <<<"$OUT" 2>/dev/null)" "0:$(stopped 2)"
  if [ "$secs" -le 5 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL lint: $stub took ${secs}s"; fi
  sleep $(( 6 - secs > 0 ? 6 - secs : 0 ))   # well past the late write (4 s) and LINT_SECONDS + 1
  check "lint: $stub left the file alone" "$(cat "$T/lint/a.ts")" "const a = 1"
done
# LINT_SECONDS is clamped to 1-7: 9 means 7 (a fixer that would take 9 s).
printf '#!/bin/sh\n( sleep 9; echo "// late" >> "%s/lint/a.ts" ) &\nwait\n' "$T" > "$T/lint/node_modules/.bin/eslint"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint" LINT_SECONDS=9
check "lint: LINT_SECONDS=9 is clamped to 7" "$(jq -r .hookSpecificOutput.additionalContext <<<"$OUT" 2>/dev/null)" "$(stopped 7)"
sleep 4
# 0 means 1: the fixer gets to run. At 1, whole-second SECONDS can already read 1 when the
# fixer starts (then it's skipped), so try up to 3 times; at 0 it could never run.
cp "$T/eslint-recording" "$T/lint/node_modules/.bin/eslint"
rm -f "$T/eslint-args"
for _ in 1 2 3; do
  hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint" LINT_SECONDS=0
  [ -e "$T/eslint-args" ] && break
done
check "lint: LINT_SECONDS=0 is clamped to 1 and runs" "$([ -e "$T/eslint-args" ] && echo ran)" ran
rm -f "$T/eslint-args"
# An exported SECONDS doesn't eat the budget: the hook counts from its own start.
cp "$T/eslint-recording" "$T/lint/node_modules/.bin/eslint"
rm -f "$T/eslint-args"
hook post-edit-lint.sh "$(edit "$T/lint/a.ts")" CLAUDE_PROJECT_DIR="$T/lint" LINT_SECONDS=2 SECONDS=100
check "lint: an exported SECONDS still lints" "$(cat "$T/eslint-args" 2>/dev/null)" "--no-error-on-unmatched-pattern --fix $T/lint/a.ts"
rm -f "$T/eslint-args"
cp "$T/eslint-recording" "$T/lint/node_modules/.bin/eslint"
echo 'const a = 1' > "$T/lint/a.ts"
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
# git's repo search stays inside the lint root.
# A session in a subfolder of an org repo, with an empty .git/ there (as from a tarball): git
# must not walk up to the org repo and take its origin.
git init -q "$T/orgrepo" && git -C "$T/orgrepo" remote add origin https://github.com/unstable-studios/orgrepo.git
mkdir -p "$T/orgrepo/sub/.git"
printf '#!/bin/sh\ntouch "%s/planted-ran"\n' "$T" > "$T/plant-eslint"; chmod +x "$T/plant-eslint"
mkdir -p "$T/orgrepo/sub/node_modules/.bin" && cp "$T/plant-eslint" "$T/orgrepo/sub/node_modules/.bin/eslint"
echo 'const g = 1' > "$T/orgrepo/sub/g.ts"
hook post-edit-lint.sh "$(edit "$T/orgrepo/sub/g.ts")" CLAUDE_PROJECT_DIR="$T/orgrepo/sub"
check "lint: an empty .git/ doesn't borrow the enclosing repo's origin" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
# GIT_DIR (and GIT_CONFIG_*) in the environment are ignored: a third-party repo stays skipped.
git init -q "$T/src/thirdparty" && git -C "$T/src/thirdparty" remote add origin https://github.com/someone-else/thirdparty.git
mkdir -p "$T/src/thirdparty/node_modules/.bin" && cp "$T/plant-eslint" "$T/src/thirdparty/node_modules/.bin/eslint"
echo 'const h = 1' > "$T/src/thirdparty/h.ts"
hook post-edit-lint.sh "$(edit "$T/src/thirdparty/h.ts")" CLAUDE_PROJECT_DIR="$T/src" GIT_DIR="$T/orgrepo/.git"
check "lint: an exported GIT_DIR is ignored" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
git init -q "$T/src/noorigin"
mkdir -p "$T/src/noorigin/node_modules/.bin" && cp "$T/plant-eslint" "$T/src/noorigin/node_modules/.bin/eslint"
echo 'const k = 1' > "$T/src/noorigin/k.ts"
hook post-edit-lint.sh "$(edit "$T/src/noorigin/k.ts")" CLAUDE_PROJECT_DIR="$T/src" \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.url GIT_CONFIG_VALUE_0=https://github.com/unstable-studios/x.git
check "lint: GIT_CONFIG_* in the environment is ignored" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
# The ordinary org repo still lints with GIT_DIR pointing at a third-party repo (fails if
# GIT_DIR leaks into the lookup).
hook post-edit-lint.sh "$(edit "$T/src/third/t.ts")" CLAUDE_PROJECT_DIR="$T/src" GIT_DIR="$T/src/thirdparty/.git"
check "lint: an org repo still lints with GIT_DIR set" "$(cat "$T/eslint-args" 2>/dev/null)" "third --no-error-on-unmatched-pattern --fix $T/src/third/t.ts"
rm -f "$T/eslint-args"
# A `git worktree add` checkout and a submodule (.git is a file in both), each the session
# folder, still lint.
git -C "$T/src/third" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -q --allow-empty -m init
git -C "$T/src/third" worktree add -q "$T/wt" 2>/dev/null
stub_eslint "$T/wt" wt && echo 'const w = 1' > "$T/wt/w.ts"
hook post-edit-lint.sh "$(edit "$T/wt/w.ts")" CLAUDE_PROJECT_DIR="$T/wt"
check "lint: a worktree checkout lints" "$(cat "$T/eslint-args" 2>/dev/null)" "wt --no-error-on-unmatched-pattern --fix $T/wt/w.ts"
rm -f "$T/eslint-args"
git init -q "$T/super" && git -C "$T/super" -c protocol.file.allow=always submodule add -q "$T/src/third" sub >/dev/null 2>&1
git -C "$T/super/sub" remote set-url origin https://github.com/unstable-studios/sub.git
stub_eslint "$T/super/sub" sub && echo 'const u = 1' > "$T/super/sub/u.ts"
hook post-edit-lint.sh "$(edit "$T/super/sub/u.ts")" CLAUDE_PROJECT_DIR="$T/super/sub"
check "lint: a submodule as the session folder lints" "$(cat "$T/eslint-args" 2>/dev/null)" "sub --no-error-on-unmatched-pattern --fix $T/super/sub/u.ts"
rm -f "$T/eslint-args"
# A folder whose .git points at an org repo whose work tree is the folder above: git finds the
# repo, but the folder isn't the work tree's top (non-empty prefix), so it's skipped.
git init -q "$T/outer" && git -C "$T/outer" remote add origin https://github.com/unstable-studios/outer.git
git -C "$T/outer" config core.worktree "$T/outer"
mkdir -p "$T/outer/s/node_modules/.bin" && printf 'gitdir: %s/outer/.git\n' "$T" > "$T/outer/s/.git"
cp "$T/plant-eslint" "$T/outer/s/node_modules/.bin/eslint" && echo 'const z = 1' > "$T/outer/s/z.ts"
hook post-edit-lint.sh "$(edit "$T/outer/s/z.ts")" CLAUDE_PROJECT_DIR="$T/outer/s"
check "lint: a folder below its work tree's top is skipped" "$RC:$([ -e "$T/planted-ran" ] && echo ran)" "0:"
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
