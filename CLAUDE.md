# CLAUDE.md

## Project overview

The Unstable Studios Claude Code plugin marketplace (`.claude-plugin/marketplace.json`, name
`unstable-studios`) with one plugin, `unst`, under `plugins/unst/`. It carries the studio's
skills, agents, hooks, MCP servers and the conventions injected at session start. Personal
pieces (Mike's identity, machine settings, permissions, statusline) stay in mkhnsn/dotfiles,
which installs this plugin.

Design: mkhnsn/dotfiles#192 (decisions comment).

## Rules

- Public repo: no client names, account IDs, hostnames of client systems or credentials.
  Client-specific setup lives in per-client private repos.
- Everything is namespaced `unst:` (`/unst:pr`, `unst:reviewer`); cross-references use the
  prefixed names.
- `plugin.json` `version` pins installs; release-please bumps it.

## Git workflow

- Feature branches only, `<type>/<short-description>`; conventional commits; PRs into main.
- Stage explicit paths. Update README and this file with any change they describe.
