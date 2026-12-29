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
`claude plugin update unst@unstable-studios`. The hook scripts need `bash`, `git`, `jq` and
`perl`.

## What's in `unst`

| Component | Contents |
| :- | :- |
| Skills | `app-restructure`, `apple-app`, `cnc-project`, `coding-rules`, `deck-copy`, `new-repo`, `next`, `pcb-project`, `pr`, `reviews`, `sweep`, `ui-copy` |
| Conventions | `skills/conventions/SKILL.md`, added to the context of every session (`SessionStart`) and subagent (`SubagentStart`) |
| Agents | `architect`, `debugger`, `docs`, `refactorer`, `reviewer`, `security`, `tester`, `ux-reviewer` |
| Hooks | `guard-main-branch` (asks before a command commits to, merges into or pushes `main`/`master`, judged in the repo and branch each git command targets; see below), `nudge-speckit` (once per session, agent and kind of note) and `nudge-echo-libs` (both advisory context for Claude before an edit, both silent when `CI` is set), `post-edit-lint` (fixes the edited file before Claude's next step, each fixer stopped 7 s after the hook starts; see below), `session-conventions` |
| MCP | `cloudflare`: Cloudflare's API server, read-only through its token |

File-specific rules (frontend, Node, Cloudflare, GitHub Actions) aren't in the plugin. Plugins
have no rules component, and skills with `paths` globs didn't load on matching files in an eval,
so the rules stay in the dotfiles' `~/.claude/rules`.

`guard-main-branch` stops mistakes, not someone who wants around it: a shell command can always
hide what it does. The real barrier is branch protection on GitHub.

It reads a Bash command twice, and either reading can ask. The first splits it
with regexes and judges `git commit` and `git push`; some of its asks are false, such as for
`git -C "a path with spaces"` run from `main`. The second reads it as the shell would and follows
it in order:

- It asks before `git commit`, `merge`, `cherry-pick`, `revert`, `am`, `pull` or `subtree` on
  `main` or `master`, and before a push that updates or deletes it (`HEAD:main`, `+main`, a glob,
  `--all`, an upstream that is `main`). Silent on `main`: `--abort`, `--quit`,
  `cherry-pick -n`, `merge --ff-only origin/main`, and `git pull` only when it can do nothing but
  fast-forward (`--ff-only`, or `main` from its own remote copy with no local commits).
- The repo is the one the command runs in: `cd`, `pushd`, `git -C`, `--git-dir`, `GIT_DIR`,
  `env --chdir` and `sudo -D` count, with variables the command sets itself. The branch is the
  one there, or the one the command left it on: `switch`, `checkout`, `branch -m`,
  `symbolic-ref HEAD`, `rebase <upstream> <branch>` and `stash branch` count, also in a subshell
  or `$( )`.
- **It doesn't follow functions and aliases.** One with git in it asks, even for `git status`, and
  so does one named `git` or like a command the guard follows (`sudo`, `env`, `bash`, `cd`). One
  without git may do the rest of what's in it from there on, and its arguments are read:
  `retry git push origin HEAD:main` asks. A git command that isn't written out (`git $X`,
  `git "$@"`) asks too.
- It reads `$( )`, backticks, `sh -c`, `eval`, `watch`, `xargs`, `find -exec`,
  `git submodule foreach`, `-c alias.x=` and scripts fed to a shell on stdin. Quoted text and
  here-document bodies are only text.
- **Which branch it's on can be unknown, and unknown asks** if one of the possible branches is
  `main`. It's unknown after a switch that may not have run (after `||`, in an `if`, loop,
  pipeline or background job, or after `&&` once that list has ended) or to a name it can't read.
  So from `main`, `make && git switch -c fix/x && git commit` is silent, but with the commit on
  the next line it asks: if `make` fails, the commit lands on `main`. `echo`, `export` and a `cd`
  to a folder that exists don't count as able to fail. The same goes for directories, except that
  `x && cd y` is taken to succeed unless `x` is a `test`.
- **Where a push goes can be unknown, and unknown asks.** It's unknown when anything in the command
  changes a push, pull, merge, branch, remote, rebase, url or include setting (`-c`, `git config`,
  `GIT_CONFIG_*`, `HOME=`, a command or script that names a git config file and isn't known to only
  read), a remote or an upstream. `src:dst` always says where it goes, so
  `git push origin HEAD:feat/x` stays silent. Otherwise the repo's
  `push.default` (`matching` and `upstream` too), `remote.<name>.push` and `mirror` are followed.
  With such a change a pull on `main` asks as well. A write to a `.git/HEAD` makes
  the branch unknown in every repo.
- `git pull --ff-only <url> main` counts as the remote's own copy only when the URL is the
  remote's, as `https://host/path`, `ssh://user@host/path` or `user@host:path`.
- **Known gaps**, silent and so left to auto mode: a commit in a directory named by a variable it
  can't read; a switch or `cd` that runs and fails; a program that runs git itself (`make`, `gh`,
  `python3 -c`, `ssh host git push`, a script file, `source`); a command whose name is in a
  variable (`"$BIN" push`); branch names `xargs` adds; another `git` earlier in `PATH`; aliases in
  git's config and files it includes; `git rebase`, `reset`, `branch -f`, `update-ref` and
  `fetch origin x:main`; and a repo cloned or worktree added earlier in the same command.
- git is asked once per repo, not once per command. A check that isn't done in 3 s asks, since past
  the hook's 5 s timeout the command would go through. So does one that breaks off. Without `jq`
  or `perl` there's no check.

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
  `hooks/hooks.json`, `.mcp.json` and `cf-mcp-headers`. They need `bash`, `git`, `jq` and `perl`.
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
