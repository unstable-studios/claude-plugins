# claude-plugins

The Unstable Studios Claude Code plugin marketplace (`unstable-studios`). It has one plugin,
`unst`: the studio's skills, agents, hooks, working conventions and the Cloudflare MCP server.
Everything it adds is namespaced `unst:`, such as `/unst:pr` and the `unst:reviewer` agent.

## Install

```bash
claude plugin marketplace add unstable-studios/claude-plugins
claude plugin install unst@unstable-studios
```

Or in settings, with `extraKnownMarketplaces` and `enabledPlugins`:

```json
{
  "extraKnownMarketplaces": {
    "unstable-studios": {
      "source": { "source": "github", "repo": "unstable-studios/claude-plugins" }
    }
  },
  "enabledPlugins": { "unst@unstable-studios": true }
}
```

`plugin.json` sets `version`, so installs stay on a release until the next one; update with
`claude plugin update unst@unstable-studios`. The hook scripts need `bash`, `git` and `jq`.

## What's in `unst`

| Component | Contents |
| :- | :- |
| Skills | `apple-app`, `coding-rules`, `deck-copy`, `new-repo`, `next`, `pr`, `reviews`, `sweep`, `ui-copy` |
| Rule skills | `rule-cloudflare`, `rule-frontend`, `rule-github-actions`, `rule-node`: file-specific rules with `paths` globs, so Claude loads them when it works on a matching file |
| Conventions | `skills/conventions/SKILL.md`, added to the context of every session (`SessionStart`) and subagent (`SubagentStart`) |
| Agents | `architect`, `debugger`, `docs`, `refactorer`, `reviewer`, `security`, `tester`, `ux-reviewer` |
| Hooks | `guard-main-branch` (asks before a commit or push on `main`/`master`), `nudge-speckit` and `nudge-echo-libs` (advisory; silent when `CI` is set), `post-edit-lint` (lints after edits, in the background; see below), `session-conventions` |
| MCP | `cloudflare`: Cloudflare's API server, read-only through its token |

`post-edit-lint` runs a project's own `node_modules/.bin/eslint`, whose `eslint.config.*` is
JavaScript, without a permission prompt, so it only does that for files inside the session's
folder (`CLAUDE_PROJECT_DIR`), by resolved path:

- The lint root is the one git repo between the file and the folder, the folder included: the
  repo the file is in when the session started in a folder of repos such as `~/src`, or the
  folder itself when there's no repo. Eslint runs from the lint root.
- Skipped: files in a repo nested in another repo (submodules, vendored clones), symlinked
  files, files whose real path is outside the folder, sessions with no `CLAUDE_PROJECT_DIR`,
  and CI (`CI` set). Sweep worktrees under `~/.cache/sweep` are outside the folder, so files
  there aren't linted.
- `ruff`, `rustfmt`, `gofmt` and `shfmt` come from `PATH` and run on any edited file.

All hooks that read their input with `jq` exit quietly when it's missing.

## Layout

```text
.claude-plugin/marketplace.json   # marketplace "unstable-studios"
plugins/unst/
├── .claude-plugin/plugin.json    # name, version (release-please bumps it)
├── skills/<name>/SKILL.md        # plus references/ where a skill has them
├── agents/*.md
├── hooks/hooks.json              # runs scripts/ through ${CLAUDE_PLUGIN_ROOT}
├── scripts/                      # hook scripts, cf-mcp-headers
├── .mcp.json                     # the cloudflare server
└── evals/                        # claude plugin eval cases
tests/                            # shell tests for scripts/ (tests/run.sh)
```

## Cloudflare MCP

The `cloudflare` server gets its `Authorization` header from `scripts/cf-mcp-headers`, its
`headersHelper`. The token is read-only and stored once per machine: in the login Keychain on
macOS (service `cf-mcp`), in `~/.config/cf-mcp/token` (mode 0600) on Linux. The helper reads
that per-machine store, rather than a `userConfig` value, so build hosts need no prompt when
the plugin is installed or enabled.

Store it with the installed plugin's copy of the script:

```bash
unst="$(ls -td ~/.claude/plugins/cache/unstable-studios/unst/*/ | head -1)"
"$unst/scripts/cf-mcp-headers" --store-token     # reads 1Password
"$unst/scripts/cf-mcp-headers" --store-token -   # reads the token on stdin
```

On a machine with no token, the helper fails and the static `Bearer missing` header is sent:
the server refuses it, the connection fails, and Claude Code doesn't fall back to an OAuth
sign-in, which could grant write access.

## Tests and evals

- `bash tests/run.sh` runs the shell tests (`tests/*.test.sh`) for the hook scripts,
  `hooks/hooks.json`, `.mcp.json` and `cf-mcp-headers`. They need `bash`, `git` and `jq`.
- `claude plugin validate .` and `claude plugin validate ./plugins/unst` check the
  marketplace and the plugin. They need no credentials.
- CI runs both on every PR, plus `shellcheck --severity=warning`.
- Plugin evals call the model with your Claude Code credentials, so CI doesn't run them. Run
  them on a machine that's signed in:

  ```bash
  claude plugin eval plugins/unst --scaffold --allow-tools Edit --ablation none
  ```

  `rule-frontend-loads-on-tsx` asks for a rename across two `.tsx` files, a task that needs no
  frontend judgment, and checks that `unst:rule-frontend` loads anyway (its `paths` globs) and
  that the rename landed.
  If the rule skills don't load reliably, the fallback is to keep the rules in the dotfiles.

## Releases

release-please opens a release PR from conventional commits on `main`. Merging it tags
`vX.Y.Z`, updates `CHANGELOG.md` and `version.txt`, and sets `version` in
`plugins/unst/.claude-plugin/plugin.json`.

## Public repo

This repo is public. Nothing client-specific goes in it: no client names, account IDs,
hostnames of client systems, internal IPs or credentials. Client-specific setup lives in
per-client private repos. Check what you add before you push.
