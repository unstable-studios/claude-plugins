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
| Conventions | `skills/conventions/SKILL.md`, added to the context of every session (`SessionStart`) and subagent (`SubagentStart`) |
| Agents | `architect`, `debugger`, `docs`, `refactorer`, `reviewer`, `security`, `tester`, `ux-reviewer` |
| Hooks | `guard-main-branch` (asks when any directory a git commit, push, merge, cherry-pick, revert, am or pull in the command could run in is on `main`/`master`, or a push names `main`; if it crashes or times out, the command goes ahead), `nudge-speckit` (once per session) and `nudge-echo-libs` (advisory context for Claude before an edit; silent when `CI` is set), `post-edit-lint` (fixes the edited file before Claude's next step, each fixer stopped 7 s after the hook starts; see below), `session-conventions` |
| MCP | `cloudflare`: Cloudflare's API server, read-only through its token |

File-specific rules (frontend, Node, Cloudflare, GitHub Actions) aren't in the plugin. Plugins
have no rules component, and skills with `paths` globs didn't load on matching files in an eval,
so the rules stay in the dotfiles' `~/.claude/rules`.

`guard-main-branch` asks before a Bash command could write to `main` or `master`. It doesn't
model bash's control flow; it collects every directory a commit could run in:

- Triggers: `git commit`, `push`, `merge`, `cherry-pick`, `revert`, `am`, `pull`, `subtree`,
  `submodule foreach` and inline aliases (`git -c alias.ci=commit ci`). `pull --ff-only` and
  pushes that only delete other branches don't count, so the post-merge cleanup
  (`git checkout main && git pull --ff-only && git push origin --delete feat`) is silent.
- Candidates: the tool's working directory; every `cd`/`pushd`, `env --chdir`/`env -C` and
  `sudo -D`/`sudo --chdir` target anywhere in the command; each git's `-C` chain, `--git-dir`,
  `--work-tree`, `GIT_DIR` and `GIT_WORK_TREE`. `~` and `$HOME` are expanded.
- It reads commands in `$( )`, `<( )`, `>( )`, backticks, the argument of a shell's `-c`
  (`sh -c`, `bash -ce`, `su -c`), `env -S`, after `eval` and `watch`, here-documents and
  here-strings fed to a shell, and `$( )` and backticks in unquoted here-documents. Text it
  can't read (a comment, a quoted string, a `printf` piped to a shell) counts when a line has
  `git` followed by a trigger word: on `main` that asks, and anywhere it asks when the text
  names another directory (`-C`, `--git-dir`, `cd`, `pushd`, `env`, `sudo`, `GIT_DIR`). So
  `git log --grep commit` asks on `main`.
- It asks when any candidate is on `main` or `master`; a push names `main` (`HEAD:main`,
  `heads/main`, a glob, `--all`, `--mirror`, or no refspec with an upstream on `main`); a
  `git switch`/`checkout` to `main`, `master` or `-` (including `-b`/`-B`/`-C main` and
  `--track origin/main`), or to a branch it can't read that could be `main` (`$B`, `@{-1}`;
  not `feat/$NAME`), comes before a commit; `find -execdir` runs git; a target has a `$`
  other than `$HOME`, a backtick or a glob (a push destination may be only
  `$(git branch --show-current)`, `$(git rev-parse --abbrev-ref HEAD)` or
  `$(git symbolic-ref --short HEAD)`, and not with `-C`, `--git-dir` or `GIT_DIR`), or is `cd -`,
  a bare `pushd`, or not there yet; or text it can't read as a command (a comment, a here-document
  body, a quoted string) has a commit that names another directory. The reason names what it
  couldn't work out.
- `cd` targets resolve logically, as bash does; `-C` and `--git-dir` physically, as git does.
  Each place is checked once, so long commands stay fast.
- A command that `cd`s from a `main` checkout into a feature checkout asks, by design.
- Not covered: git aliases from config (`git ci`), shell functions, and scripts or programs
  that run git themselves (`make`, npm scripts, `ssh host git push`). A crash or timeout lets
  the command through.

`post-edit-lint` runs a project's own `node_modules/.bin/eslint`, whose `eslint.config.*` is
JavaScript, without a permission prompt, so it only does that for files inside the session's
folder (`CLAUDE_PROJECT_DIR`), by resolved path, in org repos:

- The lint root is the one git repo between the file and the folder, the folder included: the
  repo the file is in when the session started in a folder of repos such as `~/src`. Its
  `origin` must be `github.com/unstable-studios/<repo>` or `github.com/mkhnsn/<repo>` (https or
  ssh). Eslint runs from the lint root.
- Skipped: loose files outside any repo, files in a repo nested in another repo (submodules,
  vendored clones), repos with another origin or none, symlinked files, files whose real path is
  outside the folder, sessions with no `CLAUDE_PROJECT_DIR`, and CI (`CI` set). Sweep worktrees
  under `~/.cache/sweep` are outside the folder, so files there aren't linted.
- The origin check keeps third-party clones out. It takes the repo's own config at its word, so
  it isn't a defense against a checkout set up to pass as an org repo. git reads that config
  with its repo search held inside the lint root (`GIT_CEILING_DIRECTORIES`, and the lint root must be
  the top of the work tree git finds) and without inherited `GIT_DIR`, `GIT_WORK_TREE` or `GIT_CONFIG_*`, so an empty
  `.git/` can't borrow an enclosing repo's origin.
- `ruff`, `rustfmt`, `gofmt` and `shfmt` come from `PATH` and run on any edited file.
- It runs synchronously, so a fixer has finished before Claude's next edit. Each fixer runs in
  its own process group. `LINT_SECONDS` after the hook started (default 7; values outside 1 to 7
  are clamped, and a non-number means 7) the group gets TERM, and KILL a second later, so the
  hook ends within about 8-9 s, under its 10-second timeout. Claude gets a note when a fixer
  changed the file or was stopped. If the budget is spent before a fixer starts, it's skipped
  without a note. `SECONDS` counts whole wall-clock seconds, so at `LINT_SECONDS=1` the budget is
  often spent before the fixer starts; use 2 or more.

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
└── .mcp.json                     # the cloudflare server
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
"$unst/scripts/cf-mcp-headers" --store-token     # reads Doppler
"$unst/scripts/cf-mcp-headers" --store-token -   # reads the token on stdin
```

`--store-token` reads `CF_MCP_TOKEN` from Doppler project `dotfiles`, config `base` (set
`CF_MCP_DOPPLER_CONFIG` for another), running `doppler` from `$HOME` so a token scoped to `~` or
`/` applies. The token goes to the Keychain or the file on stdin, never on a command line. With
the Doppler CLI missing or signed out, or the key missing from the config, it stops and says
what to run. A machine without Doppler (a build host over SSH) takes the token on stdin.

On a machine with no token, the helper fails and the static `Bearer missing` header is sent:
the server refuses it, the connection fails, and Claude Code doesn't fall back to an OAuth
sign-in, which could grant write access.

## Tests

- `bash tests/run.sh` runs the shell tests (`tests/*.test.sh`) for the hook scripts,
  `hooks/hooks.json`, `.mcp.json` and `cf-mcp-headers`. They need `bash`, `git` and `jq`.
- `claude plugin validate .` and `claude plugin validate ./plugins/unst` check the
  marketplace and the plugin. They need no credentials.
- CI runs both on every PR, plus `shellcheck --severity=warning`.

## Releases

release-please opens a release PR from conventional commits on `main`. Merging it tags
`vX.Y.Z`, updates `CHANGELOG.md` and `version.txt`, and sets `version` in
`plugins/unst/.claude-plugin/plugin.json`.

## Public repo

This repo is public. Nothing client-specific goes in it: no client names, account IDs,
hostnames of client systems, internal IPs or credentials. Client-specific setup lives in
per-client private repos. Check what you add before you push.
