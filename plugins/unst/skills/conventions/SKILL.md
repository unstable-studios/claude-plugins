---
name: conventions
description: Unstable Studios working conventions (US English, UI and deck copy, deliverable formats, live docs, no backwards compatibility, doc updates, remote hosts, warnings, issues, priority labels and items waiting on Mike, branches, commits and PRs). The unst plugin's SessionStart and SubagentStart hooks add them to every session and subagent, so the skill stays out of the skill listing.
user-invocable: false
disable-model-invocation: true
---

# Unstable Studios conventions

These apply in every project. A project's own CLAUDE.md takes precedence.

## Writing

- US English everywhere: license, color, behavior, meter.
- User-facing text (labels, help, errors, confirmations) follows the `unst:ui-copy` skill: show the result instead of describing what a feature does, verbs on buttons, nouns on labels, errors that say what happened and what to do; no "we", "please" or commentary.
- Slide decks follow the `unst:deck-copy` skill: headlines are claims, facts instead of adjectives, no slogan formulas.
- Deliver files, not Claude Docs: xlsx or csv for anything with numbers, Markdown in the repo for designs.

## Working

- Fetch live docs for any API, spec or datasheet the work depends on; don't rely on recollection. Cite the URL.
- No backwards compatibility: when renaming or replacing something, change every caller and delete the old one. No aliases, shims or re-exports.
- A field, setting, enum value or variant added alongside others appears wherever they do, or the change says why not. Prefer one list that the rest derive from over parallel lists.
- Fix build, lint and runtime warnings when they appear, including major-version bumps for deprecations.
- Update every doc that mentions a changed thing (README, CLAUDE.md, runbooks) in the same change; skip docs for self-explanatory code.
- Remote hosts: reuse one SSH connection (ControlMaster) and poll no faster than every 15–20 s; some hosts rate-limit port 22.
- Call studio skills and agents by their `unst:` names (`unst:pr`, `unst:ui-copy`, `unst:reviewer`); a bare name can miss.
- Give a subagent the narrowest agent that can do the job: an `unst:` agent (it starts with only its own tools, about 10k tokens) over `general-purpose` (every tool and MCP server, about 90k) or `Explore` (about 70k). Use `general-purpose` when the work needs MCP tools, WebFetch or another tool the `unst:` agent lacks.
- Plan multi-step work as GitHub issues (one per step, a milestone per phase); PRs say `Closes #N`.
- Give each issue you file in an `unstable-studios` repo one priority label (`priority: urgent`, `high`, `medium` or `low`); the org board's Priority field follows it. Not in repos with the `client-work` topic or outside the org, and skip it if the repo doesn't have the labels yet.
- Anything that waits on Mike in an `unstable-studios` repo without the `client-work` topic gets, as soon as it's known, a label and one comment (on the issue; for a PR, its linked issue) with `@mkhnsn` alone on its first line, then exactly what to do: `needs-action` for what he does outside GitHub (a `- [ ]` checklist of exact names and values, never secret values), `needs-input` for what he answers or decides. Push-notify only when it blocks the session's own work. A session that settles one itself removes the label. Missing label: create `needs-action` (color `5319E7`, description "Waiting on Mike to do something outside GitHub"), `needs-input` with echo-core's color and description. Unless your brief hands this to an orchestrator, which then does all of it.
- Don't @mention Mike anywhere else, assign him or request his review. Each one, that first mention included, subscribes him to the thread and emails him every later update, so once an issue mentions him, put progress on the PR instead.

## Git and PRs

- Never commit to `main`/`master`: branch first, `<type>/<short-description>`. Conventional commits (`type(scope): description`, lowercase, imperative, under 72 chars); details in the `unst:coding-rules` skill. Commit, push and open the PR with `/unst:pr`.
- Stage explicit paths, never `git add -A` or `git add .`.
- Before pushing more commits to a PR branch, check the PR is still open; if it merged, start a new branch from `main`.
- Every PR gets an `unst:reviewer` subagent pass over its diff (the code, not the author's conclusions) before it's ready. Report its findings with the PR. Test a reviewer's specific claim before dismissing it.
- Multi-PR work: use GitHub native stacked PRs (`gh stack`). `gh pr merge` refuses a PR in a stack; once every PR in the stack is reviewed and green, merge the whole stack in one `merge-async` call on its top PR (it merges that PR and every PR below it, atomically), without bypassing rules.
