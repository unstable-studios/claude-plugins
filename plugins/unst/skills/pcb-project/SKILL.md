---
name: pcb-project
description: How to take an Unstable Studios PCB from idea to bring-up - design first, a repo from the pcb-gen template, then schematic, parts, placement, routing, hand work and order. Use when asked to design, plan or start a PCB or hardware project, to bootstrap a board repo or add a board to one, or when working in a repo that has hardware/fab/ (schematic, parts, DigiKey order, placement, routing, KiCad checks).
---

# PCB project for Unstable Studios

KiCad 10, OSH Park, DigiKey, lead-free reflow in the lab. The files and
commands come from the `pcb-gen` template; this skill is the judgment that
goes with them. The board repo's CLAUDE.md and `tools/board.mk` say what
each `make` target does. Read those first in an existing repo, and any
`.claude/rules/` whose `paths:` match the files you work on or that name them
(`grep -l 'MODULE' .claude/rules/*.md`).

The rules here come from two board repos that predate the template. The
template passes its own CI. If you are the first to bootstrap a real board
from it, expect gaps, and fix them in `pcb-gen`.

This skill describes `pcb-gen` after v0.1.1. If `tools/board.mk` in a board
repo has no `fab:` target, it was rendered from v0.1.1 or older, as a new repo
also is until the next release. It can't produce board files to order from. It
also lacks `make doctor`, `make check` in CI and inner-layer images. `make
parts` doesn't notice a repeated row in `parts.csv`, and `import_prices.py`
fails on a list with only a header. Once
`pcb-gen` has a newer release, run `uvx copier update --defaults` there on a
branch, and add what's new in the template's CLAUDE.md to the repo's own, which
the update leaves alone.

## Order of work

One GitHub issue per step, a milestone per phase.

1. **Design spec, approved by Mike.** No schematic first. With no repo yet,
   the spec is committed in the bootstrap PR.
2. **Bench tests** for anything the spec marks as gating an order: what the
   design can't settle on paper gets measured before layout.
3. **Bootstrap the repo** (`references/bootstrap.md`).
4. **Schematic**, until `make erc` is clean.
5. **Parts** (`references/parts.md`): every line has an MPN and a DigiKey
   stock check.
6. **Placement**, its own PR. Mike reviews it from the images before any
   routing (`references/rendering.md`).
7. **Routing** (`references/layout.md`): autoroute the bulk, list the rest.
8. **Mike's hand work** in KiCad.
9. **Full DRC joins the checks**: set `ROUTED := 1` in the board's Makefile,
   above the include, and get `make check` and `make fab` clean. Without that
   line, the board's release comes without gerbers.
10. **Order**, by Mike or with his go-ahead. `make order` covers the parts.
    Order boards only from the files on the GitHub release: see "Files for the
    fab" in `references/rendering.md`.
11. **Bring-up**, from a written procedure: what to measure, in what order,
    and the expected value, starting with the rails before anything that
    can be damaged is connected. Write it before the boards arrive.

Firmware is a hand-off: keep `docs/pins.md` right, and change it in the same
commit as the firmware's pin definitions. This skill stops there.

## Decisions that are Mike's

Put each to him as a question with a recommendation. Don't assume.

- Layer count and board size.
- A module or a bare MCU.
- Connectors and power inputs.
- Assembly constraints: smallest passive size, parts on one side or both.
- How many boards the first order builds.
- Anything short of full USB PD on a USB-C port. The default is a PD sink
  that powers the device from that port.

## Needs his go-ahead each time

- Creating the repo.
- `OVERWRITE=1`, for any target.
- Loosening a fab rule or changing a board's layer count.
- Placing an order, for parts or boards.
- Merging a PR.

## Rules that held

- The `.kicad_*` files are the source of truth. Generator scripts only
  bootstrap them; after that, edit the files, not the generator.
- Never write to the `.kicad_pcb` while Mike is routing. `make parts`,
  `tools/fill_zones.py` and every routing step write to it. `make check`,
  `drc`, `images` and `fab` only read the saved file.
- Fetch the datasheet and cite it (part, revision, section, URL). Never size
  a part from a distributor listing. Show worst-case arithmetic, and say
  when a number is an estimate.
- Lead-free everywhere: paste, wire and iron work, dev boards included.
- Stop iterating the autorouter. Hand the stubborn nets to Mike as a list.
- A fab-rule failure is fixed in the layout or the footprint, not the rule.
- Open the rendered images yourself before saying a placement is good.
- Record each decision, with its reason, in the board repo in the PR that
  makes it.
- Fix a shared tool in `pcb-gen`, release it, then run
  `uvx copier update --defaults` in the board repo. Never patch `tools/` or
  `hardware/fab/` in place.
- `make check` passes on every board before a merge. CI runs it, but no ruleset
  requires it, so look at the result. In a repo without
  `.github/workflows/check.yml`, run it locally.

## References

Load the one the step needs:

- `references/bootstrap.md`: machine check, the render, the repo, Doppler,
  rulesets, labels, the first PR, adding a board later.
- `references/parts.md`: where parts come from, what to check per part,
  `parts.csv`, the order and prices.
- `references/rendering.md`: which output answers which question, what the
  images leave out, and the files for the fab.
- `references/layout.md`: placement, the autoroute pipeline, what to leave
  for hand routing and how to list it.
- `references/lessons.md`: specific mistakes already caught once. Read it
  before a schematic, parts or layout PR.

## Where to look

- `unstable-studios/pcb-gen` has the tooling. Its README covers the template
  questions; `template/tools/board.mk` has every shared target.
- Two older board repos sit under `~/src/github.com/unstable-studios`, one
  with several boards and one with a single board. Find them by their
  `hardware/fab/` folder. They are good examples of a design spec, a board
  README and board-specific generator and routing scripts.
- A repo without `tools/board.mk` isn't on the template: its targets differ
  from the ones named here, so read its own Makefile. Don't copy `tools/` from
  it; `pcb-gen` has the merged versions.
