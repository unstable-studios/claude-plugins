---
name: pr
description: Commit pending work, push the branch and open a pull request with a summary and test plan. Use when asked to open, create or raise a PR, or to commit and push for review.
argument-hint: "[base-branch]"
---

# /unst:pr — Create a Pull Request

This is a user-invokable skill. Run it as `/unst:pr` or `/unst:pr <base-branch>`.

## Argument Parsing

- If an argument is provided (e.g., `/unst:pr develop`), use it as the base branch
- If no argument is provided, default to `main`
- The argument string is: `$ARGUMENTS`

## Workflow

For more than one PR that build on each other, use a native stack instead of chained base
branches. Make each branch with `gh stack init <first-branch>` (add `--base <base>` when a
base argument was given; it defaults to the repo's default branch), then
`gh stack add <next-branch>` (both prompt if the name is left out), committing on each as in
step 1. Instead of steps 2 and 4, run `gh stack submit --auto --open`, then set each PR's
title and body (step 4's format, naming the PR below it) with
`gh pr edit <n> --title ... --body ...`. Steps 5 and 6 then run once per PR in the stack.

### 1. Branch and commit

- On main/master, create a branch first: `<type>/<short-description>` (see the `unst:coding-rules` skill).
- Run `git status`. Commit pending changes as atomic conventional commits, staging explicit
  paths (never `git add -A`/`git add .`, which sweeps in build output).
- Run `git log <base>..HEAD --oneline` to see what the PR will contain.

### 2. Push

```bash
git push -u origin HEAD
```

### 3. Gather Context

Analyze all commits in the branch (not just the latest):

```bash
git log main..HEAD --format="%s%n%b"
git diff main...HEAD --stat
```

### 4. Create PR

Use `gh pr create` with:

- **Title**: Short summary (under 70 chars) derived from the commits. Use conventional commit style if the branch has a single logical change.
- **Body**: Use this template:

```markdown
## Summary

<1-3 bullet points describing what changed and why>

## Test plan

<Bulleted checklist of how to verify the changes>
```

### 5. Link

If the org is `unstable-studios` and `link-unstable` is available, run it.

### 6. Review

Run a reviewer subagent (the `unst:reviewer` agent) over the PR's diff, giving it the code, not
your conclusions. Fix what it confirms, push, and note anything left in the PR.

### 7. Done

Print the PR URL. Don't merge: leave that to the user unless they asked for it.
