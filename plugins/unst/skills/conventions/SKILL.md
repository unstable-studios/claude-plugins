---
name: conventions
description: Unstable Studios working conventions (US English, UI and deck copy, deliverable formats, live docs, no backwards compatibility, docs updates, remote hosts, warnings, issues and priority labels, branches, commits and PRs). The unst plugin's SessionStart hook adds them to every session; read this if they're missing from context.
user-invocable: false
---

# Unstable Studios conventions

These apply in every project. A project's own CLAUDE.md takes precedence.

## Writing

- US English everywhere: license, color, behavior, meter.
- User-facing text (labels, help, errors, confirmations) follows the `unst:ui-copy` skill: say what something is or what to do, briefly; no commentary.
- Slide decks follow the `unst:deck-copy` skill: headlines are claims, facts instead of adjectives, no slogan formulas.
- Deliver files, not Claude Docs: xlsx or csv for anything with numbers, Markdown in the repo for designs.

## Working

- Fetch live docs for any API, spec or datasheet the work depends on; don't rely on recollection. Cite the URL.
- No backwards compatibility: when renaming or replacing something, change every caller and delete the old one. No aliases, shims or re-exports.
- Fix build, lint and runtime warnings when they appear, including major-version bumps for deprecations.
- Update every doc that mentions a changed thing (README, CLAUDE.md, runbooks) in the same change; skip docs for self-explanatory code.
- Remote hosts: reuse one SSH connection (ControlMaster) and poll no faster than every 15–20 s; some hosts rate-limit port 22.
- Plan multi-step work as GitHub issues (one per step, a milestone per phase); PRs say `Closes #N`.
- Give each issue you file in an `unstable-studios` repo one priority label (`priority: urgent`, `high`, `medium` or `low`); the org board's Priority field follows it. Not in repos with the `client-work` topic or outside the org, and skip it if the repo doesn't have the labels yet.

## Git and PRs

- Never commit to `main`/`master`: branch first, `<type>/<short-description>`. Conventional commits (`type(scope): description`, lowercase, imperative, under 72 chars); details in the `unst:coding-rules` skill. Commit, push and open the PR with `/unst:pr`.
- Stage explicit paths, never `git add -A` or `git add .`.
- Before pushing more commits to a PR branch, check the PR is still open; if it merged, start a new branch from `main`.
- Every PR gets an `unst:reviewer` subagent pass over its diff (the code, not the author's conclusions) before it's ready. Report its findings with the PR. Test a reviewer's specific claim before dismissing it.
- Multi-PR work: use stacked PRs.
