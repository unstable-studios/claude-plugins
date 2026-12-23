# Bootstrap a board repo

Settle these with Mike first: the repo name, the boards and each one's layer
count, and whether firmware lives here. Ask once for the repo and the setup
below (Doppler project, syncs, `release` environment, rotation list, tag
ruleset).

## Check the machine

```bash
kicad-cli version                    # must be 10.x; every check needs it
uvx copier --version
gh auth status
doppler projects >/dev/null && echo "doppler ok"
rsvg-convert --version               # make images
docker info >/dev/null && echo "docker ok"    # Freerouting only
"${KICAD_PY:-python3}" -c 'import pcbnew'     # placement and routing scripts only
```

`KICAD_PY` is KiCad's own Python. On macOS:
`/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3`.
On Linux it is usually `python3`.

Missing on macOS: `brew install --cask kicad`, `brew install librsvg`. On
Ubuntu: `ppa:kicad/kicad-10.0-releases`, `librsvg2-bin`. Without KiCad 10,
stop. The rest only block the step they're for.

## Render

New repo, after Mike's go-ahead:

```bash
cd ~/src/github.com/unstable-studios
gh repo create unstable-studios/<repo> --private --add-readme --clone
cd <repo>
git switch -c feat/bootstrap
git rm README.md    # an existing README is kept, so the template's would be skipped
uvx copier copy gh:unstable-studios/pcb-gen . \
  -d project_name='<Name>' -d description='<one line on what it is>' \
  -d 'boards=[{name: hub, layers: 4}, {name: pod, layers: 2}]' \
  -d firmware=none    # none, esphome or other
make -C hardware/<board> check    # each board; must pass before you change anything
```

Pass all four answers. With no terminal to ask in, copier exits with
"Interactive session required" and renders nothing. Commit
`.copier-answers.yml`: updates need it.

**A repo that already has content:** copier can't ask about a file that
differs, so without `--overwrite` it stops partway and leaves a partial
render.

1. Commit everything, and work on a branch.
2. Run the same `copier copy` with `--overwrite`.
3. Go through `git diff` and restore the repo's own entries, in `.gitignore`
   for example, before committing.
4. Files the board repo owns (README, CLAUDE.md, a board's own files) are kept
   if they exist, so add the template's README and CLAUDE.md sections by hand.

Don't use `/unst:new-repo` here. It writes a generic README and CLAUDE.md.

## Repo setup

Do this before the first merge to `main`, which runs release-please.

1. **GitHub environment `release`**, limited to `main`, administrators unable
   to bypass. Create it before any key reaches it.
2. **Doppler project** named after the repo, with two configs:
   - `base` syncs to the repo, unmasked values as variables. It must not
     inherit the shared release key, which would put the key in a repo secret
     that any same-repo PR can read.
   - `release` inherits the shared release key and syncs only to the
     `release` environment.
3. **Both syncs through Doppler's REST API**; the CLI has no sync command.
   The `unstable-studios/.github` README, "Release token from a GitHub App,
   in an environment", has the `release` commands. The `base` sync is the same
   call with `config=base` and no `environment_name`.
4. **Rotation list:** add the repo to the release key's copies, in the file
   that README section names.
5. **Tag ruleset** on the release tags (`<board>-v*` for each board, and
   `firmware-v*` if there is firmware): restrict creation, update and
   deletion, with bypass for repository admins and the release app. The same
   README section ends with it.
6. **Labels:** the priority labels, `needs-action` and `needs-input`.

Secrets and variables reach GitHub only through Doppler: no `gh secret set`.
Check that they landed by name, never by value:

```bash
gh secret list --env release --json name -q '.[].name'
gh variable list --env release --json name -q '.[].name'
```

Add no branch ruleset and no required checks. The org ruleset requires a pull
request but no approval, and a rendered repo's CI doesn't run `make check` yet
(pcb-gen #6), so green CI says nothing about the board. Before a merge, run
`make -C hardware/<board> check` locally on the PR's head for every board it
touches, and put the result in the PR.

## First PR

The untouched render, plus the approved design spec and its decisions in
CLAUDE.md. No circuit yet, so a later template diff is easy to read. Commits
are conventional and scoped to the board (`feat(hub): ...`): release-please
versions each board separately.

## Add a board later

```bash
uvx copier update --defaults --data 'boards=[{name: hub, layers: 4}, {name: pod, layers: 2}, {name: dock, layers: 2}]'
```

`--defaults` keeps the earlier answers instead of asking. Give the whole
list, from a clean tree. Leaving a board out or renaming it
deletes template files in its folder, so move the folder yourself first.

Then add `<newboard>-v*` to the tag ruleset, or the new board's release tags
are unprotected.
