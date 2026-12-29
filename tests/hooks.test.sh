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
# Judged where each git command runs, not where the session is.
decision() { [ -z "$OUT" ] && echo silent || jq -r '.hookSpecificOutput.permissionDecision' <<<"$OUT"; }
g() { in_dir "$1" hook guard-main-branch.sh "$(cmd "$2")"; check "guard: $3" "$RC:$(decision)" "0:$4"; }
g "$T/main" "cd $T/feat && git commit -m x" "cd to a branch checkout is silent" silent
g "$T/feat" "cd $T/main && git commit -m x" "cd to a main checkout asks" ask
g "$T/main" "git -C $T/feat push" "-C a branch checkout is silent" silent
g "$T/feat" "git -C $T/main commit -m x" "-C a main checkout asks" ask
g "$T/main" "git checkout -q -b fix/y && git commit -m x" "new branch earlier in the command is silent" silent
g "$T/feat" "git switch main && git commit -m x" "switch to main earlier in the command asks" ask
g "$T/main" "git push -q -u origin feat/x" "push of a named branch is silent" silent
g "$T/main" "git push origin HEAD:refs/heads/feat/x" "push HEAD to a branch is silent" silent
g "$T/feat" "git push origin feat/x:main" "push to main by refspec asks" ask
g "$T/main" "git push origin HEAD" "push HEAD on main asks" ask
g "$T/main" "git push origin --delete fix/old" "deleting a branch is silent" silent
g "$T/main" "git push origin --delete main" "deleting main asks" ask
g "$T/main" "for b in a c; do git push -q origin --delete \$b; done" "loop of branch deletes is silent" silent
g "$T/main" 'gh pr create --body "then git push and git commit"' "quoted text is not a command" silent
g "$T/main" "cat > /tmp/b.md <<'EOF'
run git push
EOF
echo ok" "heredoc body is not a command" silent
g "$T/main" "cd \$W && git commit -m x" "unresolvable cd is left to auto mode" silent
git init -q -b main "$T/empty"
g "$T/empty" "git commit -m init" "first commit of a new repo is silent" silent
# From review: no crash on bare checkout; checkout of paths or commits doesn't set the branch.
g "$T/main" "git checkout && git commit -m x" "bare checkout then commit on main asks" ask
g "$T/main" "git checkout HEAD -- a.txt && git commit -m x" "checkout of a path then commit asks" ask
g "$T/main" "git checkout src/a.ts && git commit -m x" "checkout of a file then commit asks" ask
g "$T/feat" "git checkout -t origin/main && git commit -m x" "checkout -t of main asks" ask
g "$T/main" "git checkout feat/x && git commit -m x" "checkout of an unknown word keeps main" ask
git -C "$T/main" branch -q feat/real
g "$T/main" "git checkout feat/real && git commit -m x" "checkout of an existing branch is silent" silent
g "$T/main" "mkdir -p docs && cd docs && git commit -m x" "cd to a new subfolder still asks" ask
g "$T/main" "sudo git commit -m x" "sudo git asks" ask
g "$T/main" "env A=1 git commit -m x" "env git asks" ask
g "$T/main" "if git push origin main; then echo ok; fi" "if git push asks" ask
g "$T/main" "timeout 60 git push" "timeout git push asks" ask
g "$T/main" "/usr/bin/git commit -m x" "git by path asks" ask
g "$T/main" "git push origin 2>&1 | tail -1" "redirect is not a refspec" ask
g "$T/main" "git push origin > /tmp/log" "file redirect is not a refspec" ask
g "$T/main" "git push origin @" "push @ on main asks" ask
g "$T/feat" "git push --all" "push --all asks" ask
g "$T/main" 'gh pr create --body "Summary
cd /tmp
done" && git push' "multi-line quoted body is not a command" ask
g "$T/feat" 'git commit -m "fix: x
git push origin main"' "push in a commit message is not a command" silent
g "$T/main" "cat <<<foo
git commit -m x" "here-string is not a heredoc" ask
g "$T/main" 'echo $((1<<n))
git push' "arithmetic shift is not a heredoc" ask
g "$T/feat" "git --git-dir $T/main/.git --work-tree $T/main commit -m x" "--git-dir of a main repo asks" ask
g "$T/main" "git --work-tree=$T/feat commit -m x" "--work-tree= doesn't move the commit off main" ask
g "$T/feat" "pushd $T/main && git commit -m x" "pushd to main asks" ask
g "$T/main" "git push origin \\
  feat/x" "continued refspec is read" silent

# Every form of #6 and #24 naming another checkout (@T@/@R@): from a branch it asks when that one
# is on main, from main it's silent when that one is on a branch.
mkdir -p "$T/a b"
repo "$T/a b/main" main
repo "$T/a b/feat" feat/x
git -C "$T/main" worktree add -q -b feat/wt "$T/wt-feat"
git -C "$T/feat" worktree add -q -b main "$T/wt-main"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  f=${f//@T@/$T}
  g "$T/feat" "${f//@R@/main}" "to main: $f" ask
  g "$T/main" "${f//@R@/feat}" "to a branch: $f" silent
done <<'FORMS'
/usr/bin/git -C @T@/@R@ commit -m x
git --no-pager -C @T@/@R@ commit -m x
git -c user.name=t -p -C @T@/@R@ push origin HEAD
git -c "user.name=A B" -C @T@/@R@ commit -m x
git -C @T@ -C @R@ commit -m x
git -C ../@R@ commit -m x
cd @T@ && cd @R@; git push
(cd @T@/@R@ && git commit -m x)
git --git-dir=@T@/@R@/.git commit -m x
git --git-dir @T@/@R@/.git push
cd @T@; GIT_DIR=@R@/.git git commit -m x
/usr/bin/env -u FOO -C @T@/@R@ git commit -m x
sudo -D @T@/@R@ git commit -m x
sudo -u me --chdir=@T@/@R@ git push
D=@T@/@R@; cd "$D" && git commit -m x
D=@T@/@R@; git -C "$D" push origin HEAD
D="$(cd @T@/@R@ && pwd)"; git -C "$D" push origin HEAD
D="$(git -C @T@/@R@ rev-parse --show-toplevel)"; cd "$D" && git commit -m x
dash -c 'git -C @T@/@R@ commit -m x'
G="git -C @T@/@R@"; $G commit -m x
for r in @R@; do git -C "@T@/$r" commit -m x; done
echo "$(git -C @T@/@R@ commit -m "a b")"
x=`git -C @T@/@R@ push`
echo $(( $(git -C @T@/@R@ push; echo 0) + 0 ))
bash -c "cd @T@/@R@ && git commit -m x"
bash -ec 'cd "$1" && git push' _ @T@/@R@
xargs -I{} sh -c 'git -C @T@/@R@ commit -m {}'
find . -name x -exec sh -c 'git -C @T@/@R@ push' \;
find . -name x -exec git -C @T@/@R@ commit -m x \;
eval "cd @T@/@R@; git commit -m x"
watch -n 5 "git -C @T@/@R@ push"
su -c "git -C @T@/@R@ commit -m x"
bash <<< "git -C @T@/@R@ commit -m x"
printf 'cd @T@/@R@\ngit push\n' | sh
git -C @T@/@R@ -c alias.ci=commit ci -m x
git -C @T@/@R@ submodule foreach 'git commit -m x'
'git' -C @T@/@R@ "commit" -m x
FORMS
g "$T/feat" "git -C $T/wt-main commit -m x" "a worktree on main asks" ask
g "$T/feat" "git --git-dir=$T/wt-main/.git commit -m x" "--git-dir of a worktree on main asks" ask
g "$T/main" "git -C $T/wt-feat commit -m x" "a worktree on a branch is silent" silent
g "$T/main" "cd $T/wt-feat && git commit -m x && git push -u origin HEAD" "work in a worktree is silent" silent
g "$T/main" "$(printf 'git -C %s \\\n  commit -m x' "$T/feat")" "a continued command is read" silent
g "$T/feat" "$(printf "bash -s <<'EOF'\ncd %s/main\ngit commit -m x\nEOF" "$T")" "a here-document fed to a shell asks" ask
g "$T/feat" "$(printf 'cat <<EOF\n$(git -C %s/main push)\nEOF' "$T")" "\$( ) in a here-document asks" ask
g "$T/main" "$(printf "cat <<'EOF'\n\$(git push)\nEOF")" "\$( ) in a quoted here-document is text" silent

for c in "git -C '$T/a b/main' commit -m x" "cd '$T/a b/main' && git commit -m x" "GIT_DIR=$T/main/.git git commit -m x" \
  "export GIT_DIR=$T/main/.git; git commit -m x" "env --chdir=$T/main git commit -m x"; do
  g "$T/feat" "$c" "to main: ${c//$T\//}" ask
done

# Asks the first reading makes that aren't about main. They stay until Mike drops them. `\n` is a
# newline. The first 20 came from comparing the two readings on generated commands.
mkdir -p "$T/main/sub"
while IFS= read -r f; do
  f=${f//@T@/$T}
  g "$T/main" "$(printf '%b' "$f")" "kept: $f" ask
done <<'KEPT'
git switch main && git --git-dir "../feat"/.git commit -m x
git checkout main && ! git --git-dir "../feat"/.git commit -m x
git -C $(git rev-parse --show-toplevel) switch -c q && git push --tags
echo 'a b' && git -C $(git rev-parse --show-toplevel) switch -c q\ngit push origin
true \\\n && git -C $(git rev-parse --show-toplevel) switch -c q; git --no-pager -c a.b=c commit
git checkout nope && git -C $(git rev-parse --show-toplevel) switch -c q &&\n  time git commit --amend
for i in 1 2; do cd @T@/main; done | git -C . checkout main \\\n && sudo git --git-dir ../feat/.git commit -m x
git checkout main\ngit --git-dir "../feat"/.git commit -m x
git switch main && git --git-dir "../feat"/.git commit -m "a b"
B=feat/x && git -C $(git rev-parse --show-toplevel) switch -c q &&\n  git commit -m x
git -C "$(mktemp -d)" checkout main && [ -d x ] \\\n && git --git-dir "../feat"/.git commit -m x
git -C . checkout main | git checkout -t origin/main && env A=1 git --git-dir "../feat"/.git commit -m x
git switch -c fix/z origin/main; git checkout main && for i in 1; do git --git-dir "../feat"/.git commit -m x; done
git -C $(git rev-parse --show-toplevel) switch -c q; echo $(git push origin @)
git -C $(git rev-parse --show-toplevel) switch -c q \\\n && echo $(git push origin)
git -C $(git rev-parse --show-toplevel) switch -c q\ntest -n "$X" && git status \\\n && git push --tags
echo "git push; cd ../main" && git -C $(git rev-parse --show-toplevel) switch -c q && A=1 git push origin
git checkout nope & git -C $(git rev-parse --show-toplevel) switch -c q && [ -d x ] || /usr/bin/git commit -m x
git -C $(git rev-parse --show-toplevel) switch -c q &&\n  for i in 1; do git -C "$(git rev-parse --show-toplevel)" commit -m x; done
git switch --create fix/n | git checkout -t origin/main && xargs git --git-dir @T@/feat/.git commit -m x
git -C "@T@/a b/feat" commit -m x
cd "@T@/a b/feat" && git commit -m x
GIT_DIR=@T@/feat/.git git commit -m x
export GIT_DIR=@T@/feat/.git; git commit -m x
env --chdir=@T@/feat git commit -m x
echo x >/dev/null; cd ../feat && git commit -m x
echo x >/dev/null; git switch -c fix/y && git commit -m x
git switch --create fix/y && git commit -m x
git checkout -b fix/y && cd sub && git commit -m x
git status # then; git commit -m x
cat <<'---'\ngit commit -m x\n---
cd "$(git -C ../feat rev-parse --show-toplevel)" && git commit -m x
cd -P ../feat && git commit -m x
KEPT
g "$T/feat" "(cd $T/main && git status); git commit -m x" "kept: cd to main in a subshell, then commit" ask

# The other commands that write to the branch.
for c in 'merge feat/x' 'merge --ff-only feat/x' 'cherry-pick abc' 'revert HEAD' 'am x.patch' 'pull' 'pull --rebase' 'pull origin feat/x' 'subtree pull --prefix x o r'; do
  g "$T/main" "git $c" "git $c on main asks" ask
  g "$T/feat" "git $c" "git $c on a branch is silent" silent
done
for c in 'merge --abort' 'cherry-pick --abort' 'am --quit' 'cherry-pick -n abc' 'merge --ff-only origin/main' 'pull --ff-only'; do
  g "$T/main" "git $c" "git $c on main is silent" silent
done
g "$T/feat" "git switch main && git merge --ff-only feat/x && git push" "switch to main, merge and push asks" ask
g "$T/feat" "git checkout main && git pull --ff-only && git branch -d feat/x && git push origin --delete feat/x" "cleanup after a merge is silent" silent
# A pull of main that can only fast-forward doesn't make a commit; with a local one it can.
git clone -q "$T/main" "$T/clone"
git clone -q "$T/main" "$T/clean"
g "$T/clone" "git pull -q" "pull of main with nothing local is silent" silent
g "$T/clone" "git pull origin main" "pull origin main with nothing local is silent" silent
g "$T/clone" "git pull --no-ff" "pull --no-ff asks" ask
g "$T/clone" "git pull fork main" "pull of main from another remote asks" ask
git -C "$T/clone" config pull.ff false
g "$T/clone" "git pull" "pull with pull.ff=false asks" ask
git -C "$T/clone" config pull.ff only
g "$T/clone" "git pull" "pull with pull.ff=only is silent" silent
git -C "$T/clone" config --unset pull.ff
git -C "$T/clone" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -q --allow-empty -m local
g "$T/clone" "git pull -q" "pull of main with a local commit asks" ask

# Anything in the command that can change what the pull does drops that.
for c in 'git -c pull.ff=false pull' 'git -c branch.main.mergeOptions=--no-ff pull --ff-only' 'X=false git --config-env=pull.ff=X pull' 'git --config-env pull.ff=X pull' \
  'git config pull.ff false; git pull' 'git config set merge.ff false && git pull' 'GIT_CONFIG_COUNT=1 git pull' 'echo x >> .git/config; git pull' 'git $OPTS pull' \
  'git branch -u origin/feat/x main; git pull --ff-only' 'git remote set-url origin ../x; git pull' 'git pull --no-ff --ff-only' 'git pull --squash' 'git pull --ff-only origin feat/x' \
  'git -c merge.ff=false merge --ff-only origin/main' 'git merge --ff-only --no-ff origin/main'; do
  g "$T/clean" "$c" "not a plain fast-forward: $c" ask
done
for c in 'git pull' 'git pull --ff-only' 'git pull --rebase -q origin main' 'git switch main && git pull --prune'; do g "$T/clean" "$c" "plain fast-forward: $c" silent; done
# The remote's own URL is the same remote, in any of its forms; another one isn't.
url=$(git -C "$T/clean" remote get-url origin); git -C "$T/clean" remote set-url origin git@github.com:o/r.git
for c in https://github.com/o/r.git ssh://git@github.com/o/r git@github.com:o/r.git; do g "$T/clean" "git pull -q --ff-only $c main" "pull from the remote's URL: $c" silent; done
for c in https://github.com/x/r.git https://github.com/o/r2.git https://example.com/o/r.git http://github.com/o/r.git; do g "$T/clean" "git pull -q --ff-only $c main" "pull from another URL: $c" ask; done
g "$T/clean" "git pull -q https://github.com/o/r.git main" "pull from the remote's URL without --ff-only" ask
for c in github.com/o/r.git github.com:o/r.git ./github.com/o/r x/y@github.com:o/r evil@github.com:o/r.git ssh://evil@github.com/o/r.git @github.com:o/r https://github.com:o/r.git https://github.com:8443/o/r.git \
  https://github.com/o/r.git/../../x/y https://github.com@example.com/o/r 'ext::sh -c git@github.com:o/r' git@github.com:/o/r; do g "$T/clean" "git pull -q --ff-only '$c' main" "not the remote's URL: $c" ask; done
git -C "$T/clean" remote set-url origin "$url"
git -C "$T/clean" config branch.main.mergeOptions --no-ff
g "$T/clean" "git pull" "pull with mergeOptions in the config asks" ask
git -C "$T/clean" config --unset branch.main.mergeOptions
g "$T/clean" "git pull" "pull without it is silent again" silent

# Pushes that name main, wherever they run.
for c in 'HEAD:main' '+HEAD:refs/heads/main' '+main' 'main' 'master' 'HEAD:heads/main' ':main' 'feat/x main' "'refs/heads/*:refs/heads/*'" ':' '"$(git rev-parse --abbrev-ref origin/HEAD | cut -d/ -f2)"' 'HEAD:$B'; do
  g "$T/feat" "git push origin $c" "push $c asks" ask
done
for c in 'HEAD' 'feat/x' 'HEAD:feat/x' '+feat/x' ':feat/old' 'v1.0.0' 'HEAD:feat/$B' 'main:feat/copy' "'refs/tags/*'" '"$(git branch --show-current)"' 'HEAD:$(git rev-parse --abbrev-ref HEAD 2>/dev/null)'; do
  g "$T/feat" "git push -u origin $c" "push $c on a branch is silent" silent
done
g "$T/feat" "cd \$W && git push origin main" "push main from an unknown directory asks" ask
g "$T/feat" "git push -o ci.skip --all origin" "push -o value --all asks" ask
g "$T/feat" "B=main; git push origin \$B" "push of a variable set to main asks" ask
g "$T/feat" "for b in feat/a main; do git push origin \$b; done" "push loop with main asks" ask
g "$T/main" "for b in feat/a feat/b; do git push origin \$b; done" "push loop of branches is silent" silent
g "$T/main" 'git push origin "$(git branch --show-current)"' "push \$(show-current) on main asks" ask
g "$T/main" "git -C $T/feat push origin \"\$(git branch --show-current)\"" "push \$(show-current) of another checkout asks" ask
g "$T/main" "git -C $T/feat push origin \"\$(git -C $T/feat branch --show-current)\"" "push \$(-C show-current) is silent" silent
repo "$T/up" feat/u
git -C "$T/up" remote add origin "$T/main"
git -C "$T/up" update-ref refs/remotes/origin/main HEAD
git -C "$T/up" config branch.feat/u.remote origin
git -C "$T/up" config branch.feat/u.merge refs/heads/main
git -C "$T/up" config push.default upstream
g "$T/up" "git push" "push with main as the upstream asks" ask
g "$T/up" "git push origin feat/u" "push of a branch with main as the upstream asks" ask
git -C "$T/up" config --unset push.default
g "$T/up" "git push" "push under the default config is silent" silent
g "$T/up" "git -c push.default=upstream push" "push with push.default on the command line asks" ask
g "$T/up" "git push origin HEAD" "push HEAD ignores the upstream" silent

# Which branch: a switch counts for the whole repo, and one that may not run adds to it.
mkdir -p "$T/feat/sub" "$T/main/sub"
g "$T/feat" "git switch main && cd sub && git commit -m x" "switch to main, then cd in the repo asks" ask
g "$T/feat" "git checkout -B main origin/main && git commit -m x" "checkout -B main asks" ask
g "$T/feat" 'git switch "$(gh repo view -q .defaultBranchRef.name)" && git merge feat/x' "switch to an unreadable branch, then merge asks" ask
g "$T/feat" 'git switch "$B"' "switch to an unreadable branch alone is silent" silent
g "$T/main" 'git switch -c "fix/$(date +%s)" && git commit -m x' "a new branch named with a \$( ) is silent" silent
g "$T/main" "git switch nope 2>/dev/null || git switch -c nope; git commit -m x" "switch or create is silent" silent
g "$T/main" "for r in $T/main; do git -C \$r switch -c fix/y && git -C \$r commit -m x; done" "switch and commit in a loop is silent" silent
g "$T/main" "if true; then cd $T/feat; fi; git switch -c fix/y; git -C $T/main commit -m x" "a switch in one of two directories doesn't clear the other" ask
# A subshell or child process ends with its directory and variables, not with the branch it left.
for c in '(git switch main) && git merge feat/x' 'x=$(git switch main); git merge feat/x' 'x="$(git switch main 2>&1)"; git commit -m x' 'echo `git checkout main`; git cherry-pick x' \
  "bash -c 'git switch main'; git commit -m x" "env -S 'git switch main'; git commit -m x" 'git -c alias.s=switch s main; git commit -m x' "git -c alias.s='!git switch main' s; git revert x" \
  '((git switch main)); git merge feat/x' '(git switch main) | cat; git merge feat/x' 'cat <(git switch main); git am x' '(cd sub && git switch main); git merge feat/x'; do
  g "$T/feat" "$c" "still switched after a subshell: $c" ask
done
g "$T/main" '(git switch -c fix/y); git merge feat/x' "a new branch from a subshell is silent" silent
g "$T/feat" "(cd $T/main; B=main); git merge \$B" "a subshell's directory ends with it" silent
# Unknown asks. Every way to change the branch or git's config, in every kind of group, each pair
# followed by one of the commands that depend on it, in turn. @X@ is the change.
git -C "$T/feat" branch -q feat/other
MAYBE=('true || (@X@)' 'test -n "$N" && (@X@)' 'test -n "$N" && { @X@; }' 'false || { @X@; }' '(@X@) | cat' '{ @X@; } & wait' 'true | @X@' 'if test -n "$N"; then @X@; fi'
  'for i in $L; do @X@; done' 'case $N in a) @X@ ;; esac' 'false || x=$(@X@)' 'make && @X@' 'f() { @X@; }; test -n "$N" && f')
SURE=('@X@' '(@X@)' '{ @X@; }' 'x="$(@X@)"' 'true && @X@' "bash -c '@X@'" "eval '@X@'" 'f() { @X@; }; f' 'if @X@; then :; fi' 'if true; then @X@; else @X@; fi')
AFTER=('git commit -m x' 'git merge feat/z' 'git pull --no-rebase origin feat/z' 'git push' 'git push origin HEAD' 'git cherry-pick x')
n=0
after() { AFTER_CMD=${AFTER[n++ % ${#AFTER[@]}]}; }
for x in 'git switch -c fix/y' 'git checkout -q -b fix/y origin/main' 'git switch feat/real' 'git branch -m fix/y' 'git symbolic-ref HEAD refs/heads/fix/y' 'git checkout --detach'; do
  for f in "${MAYBE[@]}"; do after; c="${f//@X@/$x}; $AFTER_CMD"; g "$T/main" "$c" "may still be on main: $c" ask; done
  for f in "${SURE[@]}"; do [[ $f == f\(\)* ]] && continue; c="${f//@X@/$x}; git merge feat/z"; g "$T/main" "$c" "left main: $c" silent; done
done
for x in 'git switch main' 'git checkout -q main' 'git checkout -qfB main origin/main' 'git switch --force-create=main' 'git symbolic-ref -m why HEAD refs/heads/main' 'git rebase origin/main main' 'git switch "$B"'; do
  for f in "${MAYBE[@]}" "${SURE[@]}"; do after; c="${f//@X@/$x}; $AFTER_CMD"; g "$T/feat" "$c" "may be on main: $c" ask; done
done
for x in 'git config push.default matching' 'git config -f .git/config remote.origin.push HEAD:main' 'git branch -u origin/main' 'git remote set-url origin ../x' 'git pull --set-upstream origin main' \
  'export GIT_CONFIG_COUNT=1' 'echo x >> .git/config'; do
  for f in "${MAYBE[@]}" "${SURE[@]}"; do
    f=${f//@X@/$x}
    g "$T/feat" "$f; git push" "the push may go elsewhere: $f" ask
    ((n++ % 4)) || [[ $f == f\(\)* ]] || g "$T/feat" "$f; git push origin HEAD:feat/x" "the push names its branch: $f" silent
    ((n % 4)) || g "$T/clean" "$f; git pull" "the pull may do more: $f" ask
  done
done
# Feature-branch work stays silent in all of them but functions, also when it's unclear which
# feature branch.
for x in 'git commit -m x' 'git push' 'git push -u origin HEAD' 'git pull --ff-only' 'git rebase -X theirs origin/main && git push --force-with-lease' 'git switch feat/other' 'git switch -c fix/y'; do
  for f in "${MAYBE[@]}" "${SURE[@]}"; do [[ $f == f\(\)* ]] && continue; c="${f//@X@/$x}; git commit -m x && git push"; g "$T/feat" "$c" "on a branch: $c" silent; done
done

# Push settings on the command line and on disk.
for c in 'git -c remote.origin.push=HEAD:refs/heads/main push origin' 'git -c remote.origin.push=refs/heads/feat/x:refs/heads/main push origin feat/x' 'git -c push.default=matching push' \
  'git --config-env=push.default=X push' 'HOME=/x git push' 'git push $ARGS' 'git branch -u origin/main && git push'; do
  g "$T/feat" "$c" "the push may go elsewhere: $c" ask
done
for c in 'git -c push.default=matching push origin HEAD:feat/x' 'git -c push.autoSetupRemote=true push' 'git -c user.name="$N" push' 'git config user.name "$N"; git push' 'git config --get push.default; git push' \
  'git remote -v; git push' 'git remote set-head origin -a; git push' 'git config push.default matching; git commit -m x'; do
  g "$T/feat" "$c" "the push goes to its own branch: $c" silent
done
conf() { git -C "$T/feat" config "$1" "$2"; g "$T/feat" "$3" "$1=$2: $3" "$4"; git -C "$T/feat" config --unset "$1"; }
conf push.default matching 'git push' ask
conf push.default matching 'git push origin feat/x' silent
conf push.default current 'git push' silent
conf remote.origin.mirror true 'git push' ask
conf remote.origin.push HEAD:refs/heads/main 'git push' ask
conf remote.origin.push 'refs/heads/*:refs/heads/*' 'git push' ask
conf remote.origin.push 'refs/heads/*:refs/heads/*' 'git push origin feat/x' silent
conf push.default upstream 'git switch -c fix/y --track origin/main; git push' ask

# Refspecs on disk, with their +.
for v in +HEAD:refs/heads/main '+refs/heads/*:refs/heads/*' +refs/heads/feat/x:refs/heads/main +main : +:; do conf remote.origin.push "$v" 'git push' ask; done
for v in '+refs/heads/feat/*:refs/heads/feat/*' +HEAD:refs/heads/feat/x +HEAD; do conf remote.origin.push "$v" 'git push' silent; done
# Settings from the environment, set without a command after them.
for c in 'HOME=/x' 'XDG_CONFIG_HOME=/x' 'GIT_CONFIG_GLOBAL=/x' 'GIT_CONFIG_COUNT=1' 'HOME+=/x' 'read HOME < f' 'unset HOME' 'printf -v HOME /x' 'readonly HOME=/x' 'for HOME in /x; do :; done'; do
  g "$T/feat" "$c; git push" "settings from the environment: $c" ask
done
g "$T/feat" 'X=/x; echo "$HOME"; git push' "other variables are silent" silent
g "$T/main" "GIT_DIR=$T/feat/.git; git merge feat/z" "GIT_DIR that isn't exported may not count" ask
# -- with nothing after it, or something that may be nothing.
for c in 'git checkout main --' 'git switch main --' 'git switch -- main' 'git switch -q --end-of-options main' 'git checkout main -- $F' 'X=; git $X checkout main' 'set -- main; git switch $1'; do
  g "$T/feat" "$c; git commit -m x" "switches to main: $c" ask
done
for c in 'git checkout main -- a.txt' 'git checkout -- main' 'git checkout main -- "$F"' 'F=a.txt; git checkout main -- $F' 'git checkout origin/main -- $F'; do
  g "$T/feat" "$c; git commit -m x" "only paths: $c" silent
done
# Functions and aliases aren't followed. One with git in it asks, whether it's called or not, and so
# does one that takes the name of git or of a command the guard follows.
for b in '( git switch main )' '{ git status; }' '{ git switch main; } 2>/dev/null' 'if true; then git switch main; fi' 'for i in 1; do git switch main; done' 'case a in a) git switch main ;; esac' $'\n(\ngit switch main\n)' 'git switch main' \
  '{ bash -c "git push"; }' '{ x=$(git fetch); }' '{ sudo git push; }' '{ f; git push; }' '{ [ $1 -gt 0 ] || return; f $(($1-1)); git push origin "$2"; }'; do
  g "$T/feat" "f() $b"$'\n''git push' "function with git: f() ${b//$'\n'/ }" ask
done
for c in 'function f { git switch main; }' 'function f ( git switch main )' $'function f\n{ git switch main; }' 'git() { command git "$@"; }' 'git() { echo "$@"; }' 'command() { :; }' 'function sudo { "$@"; }' 'bash() { :; }' 'cd() { :; }' \
  "alias git='git -C ../main'" 'alias git=hub' 'alias env="nice env"' 'alias a=b sudo=doas' 'alias ci="git commit"' 'f() { alias g=git; }' "eval 'f() { git push; }'"; do
  g "$T/feat" "$c"$'\n'"git merge feat/z" "function or alias: ${c//$'\n'/ }" ask
done
# One without git may run its arguments, and may do what else is in it.
g "$T/feat" 'retry() { n=$1; shift; until "$@"; do sleep 1; done; }; retry 3 git push origin HEAD:main' "a function's arguments are read" ask
g "$T/main" 'x() { :; }; x git switch feat/real; git merge feat/z' "a function may not run its arguments" ask
g "$T/feat" "f() { cd $T/main; }; f; git merge feat/z" "a function may cd" ask
g "$T/feat" "f() { GIT_DIR=$T/main/.git; }; f; git merge feat/z" "a function may set GIT_DIR" ask
g "$T/feat" 'f() { B=main; }; B=feat/x; f; git push origin $B' "a function may set a variable" ask
g "$T/feat" 'f() { echo x >> .git/config; }; git push' "a function may write git's config" ask
for c in 'f() { [ ${#1} -gt 5 ] && return; f "x$1"; }; f a' 'fib() { [ $1 -lt 2 ] && echo $1 || echo $(( $(fib $(($1-1))) + $(fib $(($1-2))) )); }; fib 9' 'walk() { for d in "$1"/*; do [ -d "$d" ] && walk "$d"; done; }; walk src' \
  'retry() { "$@" || { sleep 1; retry "$@"; }; }; retry git fetch' 'log() { echo "$(date) $*"; }; log "git push origin main"' 'alias ll="ls -l"; ll' 'f() ( cd sub; ls ); f'; do
  g "$T/feat" "$c; git commit -m x && git push -u origin HEAD" "function without git: $c" silent
done
g "$T/feat" "bash -c 'git \"\$@\"' _ push origin main" "an unreadable git command asks" ask
g "$T/feat" 'for c in fetch push; do git $c origin main; done' "a git command that varies asks" ask

# Writes to git's config files and HEAD, however they're spelled.
for c in "sed -i 's/a/b/' .git/config" 'echo x | tee -a .git/config' $'cat >> .git/config <<EOF\n[push]\ndefault = matching\nEOF' "python3 -c \"open('.git/config','a').write('x')\"" $'python3 - <<\'EOF\'\nopen(".git/config","a").write("x")\nEOF' \
  'perl -pi -e s/a/b/ ~/.gitconfig' 'mv x .git/config' 'ln -sf /x ~/.gitconfig' 'cd .git && cat >> config < x; cd ..' 'echo x > "$(git rev-parse --git-dir)/config"' 'dd if=x of=.git/config' 'echo x >> ~/.config/git/config' \
  'echo x >> .git/config.worktree' 'echo x >> .git/./config' 'echo x >> .git//config' "sh -c 'echo x >> .git/config'" "node -e \"fs.appendFileSync('.git/config','x')\"" 'echo x >> $D/config'; do
  g "$T/feat" "$c"$'\n'"git push" "writes git's config: ${c//$'\n'/ }" ask
done
for c in 'cat .git/config' 'cat < .git/config' 'grep url .git/config' 'cat .git/HEAD' 'echo "see .git/config"' 'git commit -m "docs: explain .gitconfig"' 'gh pr create --body "edit ~/.gitconfig"' 'echo x >> app/config' 'echo x > config' 'vim .gitconfig.example'; do
  g "$T/feat" "$c; git push" "doesn't write git's config: $c" silent
done
# Only commands that can't write count as readers.
for c in 'sort -o .git/config x' 'sort --output=.git/config x' "sed -n 'w .git/config' x" "sed 's/a/b/w .git/config' x" 'less -o .git/config x' 'rg --pre ./x foo .git/config' 'git diff --output=.git/config' 'git archive -o .git/config HEAD' \
  'gh release download v1 -O .git/config' 'tee .git/conf* < x' 'cp x .GIT/config' 'awk 1 x .git/config'; do
  g "$T/feat" "$c; git push" "may write git's config: $c" ask
done
# HEAD of any repo, wherever it is in the text.
for c in 'echo x > .git/HEAD' "echo x > $T/main/.git/HEAD" 'echo x > $D/HEAD' 'cp x a/.git/config .git/HEAD' "python3 -c \"open('.git/config'); open('.git/HEAD','w')\""; do
  g "$T/feat" "$c; git commit -m x" "writes HEAD: ${c//$T\//}" ask
  g "$T/feat" "$c; git -C $T/feat merge x" "writes HEAD, then -C: ${c//$T\//}" ask
done
g "$T/main" '$SUDO git merge feat/z' "git after an unknown word asks" ask

# From generated commands that were run for real: each of these moved main.
g "$T/feat" 'g() { git switch main; }; g; g() { :; }; git merge feat/z' "defining a function doesn't call it" ask
g "$T/main" 'git branch -m fix/y; g() { g() { git checkout -B main; }; g; }; g; git merge feat/z' "a function redefined while it runs asks" ask
g "$T/main" 'g() { f() { git switch -c fix/y; }; f; }; git merge feat/z' "a function in a function isn't called either" ask
g "$T/main" 'make && B=feat/real; git checkout $B; git merge feat/z' "a variable that may not be set asks" ask
g "$T/main" 'true || git switch fix/q || git switch -c fix/q; git merge feat/z' "switch or create that may both be skipped asks" ask
g "$T/feat" 'x="$(case a in a) git switch main ;; esac; git merge feat/z)"' "case in a \$( ) is read" ask
g "$T/feat" 'git switch main; git checkout a.txt; git switch -; git switch -; git merge feat/z' "switch - goes back" ask
g "$T/feat" 'git symbolic-ref HEAD refs/heads/main; git switch -; git merge feat/z' "switch - after symbolic-ref asks" ask
g "$T/clean" 'git config branch.main.mergeOptions --no-ff; git pull' "a setting whose value is an option asks" ask
g "$T/main" '((git switch -c fix/y)); git merge feat/z' "(( )) may be arithmetic, so it asks" ask
g "$T/main" "true || eval 'git switch fix/q || git switch -c fix/q'; git merge feat/z" "switch or create in a skipped eval asks" ask
for c in 'if make; then :; fi' '{ make; }' 'x=$(make)' '! true'; do g "$T/main" "$c && git switch -c fix/y"$'\n'"git merge feat/z" "$c can fail" ask; done
for c in 'x=1' 'cd sub' 'echo hi' 'export A=$(make)'; do g "$T/main" "$c && git switch -c fix/y"$'\n'"git merge feat/z" "$c can't fail" silent; done
g "$T/feat" 'make && git switch main && make && git switch feat/other; git merge feat/z' "a list that may stop on main asks" ask
g "$T/main" "! test -d x && cd $T/feat; git merge feat/z" "a negated test may not run the cd" ask

# Which directory: a cd that may not run leaves the old one possible.
for c in "test -n \"\$CI\" && cd $T/feat; git commit -m x" "cd $T/main || cd $T/feat; git commit -m x" "(cd $T/feat && git status); git commit -m x" \
  "if true; then cd $T/feat; fi; git commit -m x" "case x in y) cd $T/feat ;; esac; git commit -m x" "cd $T/feat | cat; git commit -m x" \
  "cd $T/feat & git commit -m x" "f() { cd $T/feat; }; git commit -m x" "cd $T/feat; cd -; git commit -m x" "bash -c 'cd $T/feat'; git commit -m x"; do
  g "$T/main" "$c" "still on main: ${c//$T\//}" ask
done
g "$T/main" "cd $T/feat || exit 1; git commit -m x" "cd or exit is silent" silent
g "$T/main" "pushd $T/feat && git commit -m x && popd" "pushd, commit, popd is silent" silent

# Text that only mentions git.
for c in 'echo "git commit -m x"' "printf '%s' 'git push origin main'" 'git status # then git commit' 'git log --grep commit' \
  'gh issue create --title "guard: git push origin main" --body "$(cat f)"' "grep -c 'git push' README.md" 'git log --oneline main..HEAD -- commit' \
  "$(printf 'cat <<EOF\ngit commit -m x\nEOF')" "$(printf "gh pr create --body \"\$(cat <<'EOF'\nIt's (a git push origin main\nEOF\n)\"")"; do
  g "$T/main" "$c" "only text: $c" silent
done
g "$T/feat" "$(printf "git commit -m \"\$(cat <<'EOF'\nfix: don't git push origin main\n\n- cd %s/main; git commit\nEOF\n)\" && git push -u origin HEAD" "$T")" "a here-document commit message is silent" silent
g "$T/main" "$(printf "# don't\ngit commit -m 'x'")" "an apostrophe in a comment hides nothing" ask
g "$T/feat" 'command -v git >/dev/null && git' "git without a subcommand is silent" silent

flat='git push'; for ((i = 0; i < 120; i++)); do flat="echo \$(true); $flat"; done
g "$T/feat" "$flat" "120 substitutions and a push on a branch is silent" silent
# The reason names the command.
in_dir "$T/main" hook guard-main-branch.sh "$(cmd 'git merge feat/x')"
contains "guard: the reason names the command and branch" "$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$OUT")" "This git merge writes to main."
# The input's cwd wins over the hook's own directory.
in_dir "$T/feat" hook guard-main-branch.sh "$(jq -cn --arg d "$T/main" '{cwd: $d, tool_input: {command: "git commit -m x"}}')"
check "guard: uses the input's cwd" "$(decision)" ask
# Past the hook's 5 s timeout the command goes through, so git is asked once per repo, not once
# per command, and a check that takes too long asks. The JSON is built from stdin: Linux caps one
# argument at 128 KB.
mkdir -p "$T/shim" "$T/slow"
printf '#!/bin/sh\necho x >> "%s/lookups"\nexec "%s" "$@"\n' "$T" "$(command -v git)" > "$T/shim/git"
printf '#!/bin/sh\nexec sleep 8\n' > "$T/slow/git"
chmod +x "$T/shim/git" "$T/slow/git"
long() { # long <name> <dir> <want>, the command on stdin
  local json; json="$(jq -Rsc '{tool_input: {command: .}}')"; : > "$T/lookups"
  in_dir "$2" hook guard-main-branch.sh "$json" PATH="$T/shim:$PATH"
  check "guard: $1" "$(decision)" "$3"
  n=$(wc -l < "$T/lookups"); check "guard: $1: 20 lookups or fewer ($((n)))" "$((n <= 20))" 1
}
mkdir -p "$T/feat/packages"; for ((i = 0; i < 300; i++)); do mkdir "$T/feat/packages/p$i"; done
long "300 commits and pushes, then main" "$T/feat" ask < <(for ((i = 0; i < 300; i++)); do echo "git commit -m x$i && git push origin HEAD"; done; echo 'git push origin main')
long "300 commits and pushes on a branch" "$T/feat" silent < <(for ((i = 0; i < 300; i++)); do echo "git commit -m x$i && git push origin HEAD"; done)
long "300 merges, then main" "$T/feat" ask < <(for ((i = 0; i < 300; i++)); do echo "git merge x$i"; done; echo 'git push origin HEAD:main')
long "200 folders of one repo, then main" "$T/feat" ask < <(for ((i = 0; i < 200; i++)); do echo "git -C packages/p$i commit -m x"; done; echo 'git push origin main')
long "300 branches pushed, then main" "$T/feat" ask < <(for ((i = 0; i < 300; i++)); do echo "git push origin feat/b$i"; done; echo 'git push origin main')
long "a 300 KB here-document" "$T/main" ask < <(echo "cat > f <<'EOF'"; for ((i = 0; i < 4000; i++)); do echo "- line $i: commit and push the \"git\" change (it's quoted) with \$vars and \`code\`"; done; echo EOF; echo 'git commit -m x')
long "a run of cds" "$T/main" ask < <(for ((i = 0; i < 60; i++)); do echo "cd . && cd ./sub && cd .. && git -C sub status; true || cd sub"; done; echo 'git commit -m x')
long "100 nested substitutions" "$T/main" ask < <(for ((i = 0; i < 100; i++)); do printf 'echo $('; done; printf 'git commit -m x'; for ((i = 0; i < 100; i++)); do printf ')'; done)
s=$SECONDS; in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git commit -m x')" PATH="$T/slow:$PATH"
contains "guard: a check that takes too long asks" "$OUT" "Too long to check for main."
check "guard: and asks inside the hook's timeout" "$((SECONDS - s <= 4))" 1

# A reader that breaks off has checked nothing, so it asks. Without perl there's no guard.
printf '#!/bin/sh\nexit 3\n' > "$T/slow/perl"; rm "$T/slow/git"; chmod +x "$T/slow/perl"
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git commit -m x')" PATH="$T/slow:$PATH"
contains "guard: a check that breaks off asks" "$OUT" "Couldn't check this command for main."
printf '#!/bin/sh\nexit 127\n' > "$T/slow/perl"
in_dir "$T/feat" hook guard-main-branch.sh "$(cmd 'git commit -m x')" PATH="$T/slow:$PATH"
check "guard: without perl it's silent" "$RC:$(decision)" "0:silent"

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
# A marker that can't be created (here: a file name too long) nudges every time.
long=$(printf 's%.0s' {1..300})
for k in 1 2; do
  hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" "$long")" TMPDIR="$T/tmp"
  contains "speckit: a failed marker create still nudges ($k)" "$(nudge_ctx)" "specify init --here"
done
# A marker folder that's a symlink: nudges every time, writes nothing into the target.
mkdir -p "$T/tmp-link" "$T/link-target"
ln -s "$T/link-target" "$T/tmp-link/unst-nudge-speckit-$(id -u)"
for k in 1 2; do
  hook nudge-speckit.sh "$(sedit "$T/nospec/a.ts" sess-link)" TMPDIR="$T/tmp-link"
  contains "speckit: a symlinked marker folder nudges every time ($k)" "$(nudge_ctx)" "specify init --here"
done
check "speckit: nothing is written through the symlink" "$(ls -A "$T/link-target")" ""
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
# Input that isn't JSON, or whose tool_input isn't an object: the nudges exit 0 quietly.
for s in nudge-speckit.sh nudge-echo-libs.sh; do
  hook "$s" 'not json'
  check "bad input: $s exits 0 quietly" "$RC:$OUT" "0:"
  hook "$s" '{"tool_name":"Edit","tool_input":"x"}'
  check "bad tool_input: $s exits 0 quietly" "$RC:$OUT" "0:"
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
