# CLAUDE.md

## Project overview

The Unstable Studios Claude Code plugin marketplace (`.claude-plugin/marketplace.json`, name
`unstable-studios`) with one plugin, `unst`, under `plugins/unst/`. It carries the studio's
skills, agents, hooks, the Cloudflare MCP server and the conventions injected at session
start. Personal pieces (Mike's identity, machine settings, permissions, statusline, local-app
MCP servers) stay in mkhnsn/dotfiles, which installs this plugin. README.md has the layout.

Design: mkhnsn/dotfiles#192 (decisions comment).

## Rules

- Public repo: no client names, account IDs, hostnames of client systems, internal IPs or
  credentials. Client-specific setup lives in per-client private repos. Grep what you add
  before pushing.
- Everything is namespaced `unst:` (`/unst:pr`, `unst:reviewer`, the `unst:ui-copy` skill);
  cross-references between skills, agents and the conventions use the prefixed names.
- Plugins have no rules or CLAUDE.md component. File-specific rules stay in the dotfiles
  (`~/.claude/rules`): skills with `paths` globs didn't load in an eval. Always-on text is
  `skills/conventions/SKILL.md`, which
  `scripts/session-conventions.sh` injects at `SessionStart` and `SubagentStart`
  (10,000-character cap; a test checks it).
- Plugin agents ignore `permissionMode`, `hooks`, `mcpServers` and `initialPrompt`; use only
  `name`, `description`, `tools` (and `model` if needed) in agent frontmatter.
- Hook commands use exec form (`"command": "bash", "args": ["${CLAUDE_PLUGIN_ROOT}/scripts/..."]`).
  Advisory hooks exit 0 and stay silent when `CI` is set.
- `skills/pcb-project` holds judgment only; the files and `make` targets live in the
  `pcb-gen` template, where CI tests them. Name only targets that exist on its `main`, and
  update the skill when one changes. The older board repos are described, never named.
- `skills/cnc-project` holds judgment plus `scripts/usb-copy.sh`. Posts, bits and the Masso tool
  table live in `vectric-config`; the earlier project repo is described, never named.
- `skills/app-restructure` holds judgment only: how to review and rearrange an app that grew
  one feature at a time. The first app it was done on is described, never named. Its header
  says which parts are proved and which are still a plan; update that as the work finishes.
- `plugin.json` `version` pins installs; release-please bumps it (`extra-files`). Don't edit
  it by hand.

## Tests

- `bash tests/run.sh`: shell tests for `scripts/`, the skills' scripts, `hooks/hooks.json` and `.mcp.json`.
- `claude plugin validate .` and `claude plugin validate ./plugins/unst`: static, no
  credentials.
- Test suites run on a build host (echo-turbine), not the laptop; static checks
  (shellcheck, jq, validate) are fine locally.

## Git workflow

- Feature branches only, `<type>/<short-description>`; conventional commits; PRs into main.
- Stage explicit paths. Update README and this file with any change they describe.
