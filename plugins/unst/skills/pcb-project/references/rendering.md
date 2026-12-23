# Which output answers which question

Run from `hardware/<board>/`. Everything lands in `build/`, which is ignored
by git.

| When | Run | Why |
|---|---|---|
| Schematic changed | `make erc`, `make pdf` | ERC is the gate, and warnings fail it too. The PDF is what a reviewer reads |
| Parts changed | `make partscheck`, `make bom` | The fields match `parts.csv`. Read the BOM for blank MPNs: `make bom` doesn't fail on one, `make order` does |
| Placement changed | `make placecheck`, `make images` | DRC errors and schematic parity. 2D top and bottom before routing; 3D for part height and connector access |
| Routing in progress | `make placecheck`, `make images` | Same gate, and it prints the unconnected count without failing on it. The 2D plots show copper |
| Routing finished | `make drc`, `make images` | Full DRC with parity: unconnected items and warnings fail |
| Before any PR | `make check` | Everything that applies to the board's current state |
| Routed, before the release PR merges | `make fab` | Its own DRC, then the gerbers read back against the board. A zip in `build/fab/` means it passed |

## Look at the images

`make images` writes PNGs to `build/images/`: `<board>-2d-top`, `-2d-bottom`,
`-3d-top`, `-3d-bottom`, `-3d-iso`, and `-2d-in1` and so on for each inner
copper layer. Open each one before saying a placement is good: DRC passes a
board with a connector facing inward. Check:

- Connectors at the edge, facing out, with room for the plug and a hand.
- Decoupling capacitors at the pins they serve, and the regulator's input
  loop short.
- Antenna keep-out clear, or off the board.
- Mounting holes clear of parts, with room for the screw head.
- Tall parts not blocking a connector, a button or an iron tip.
- Reference, polarity and pin 1 marks readable, not under a part.
- Parts only on the sides Mike agreed to.

Then give Mike the images, with what you want him to decide. On a PR, CI posts
them in a comment.

## What they leave out

- **Missing 3D models.** A part with no model is just absent from the 3D
  render. Compare with the 2D plot before calling a space free. If most parts
  are missing, `KICAD10_3DMODEL_DIR` isn't pointing at KiCad's models: the
  Ubuntu `kicad` package doesn't include them.
- **Current zone fills.** `make drc` refills zones for the check and doesn't
  save them, so the plots can show an old pour. Fill and save the board
  first, or ask Mike to if he is routing.
- **The back is mirrored** in the 2D plot, as seen from behind.

## Files for the fab

Merging a board's release PR makes a draft GitHub release. The release workflow
runs `make release` on its tag, attaches the gerber zip, BOM and images, and
then publishes it. As of 2026-12-23 no board has been released this way, so
watch the first run.

- **`ROUTED := 1` first.** Without it in the board's Makefile, the release comes
  without gerbers and says so.
- **`${VERSION}` on the silkscreen.** `make fab` refuses a board without it. It
  shows `x.y.z-dev` on anything but a release, except in the images CI makes for
  a release PR.
- **Fix a refusal before the merge.** CI runs `make fab` on the release PR.
  After the merge the version is spent.
- **Read what `make fab` prints last**, also in `build/fab/notes.txt`: what it
  can't judge, such as the number of cutouts. Pass it on to Mike.
- **Order only from the GitHub release**: `<board>-vx.y.z-gerbers.zip`. A zip
  that starts with `DEV-` isn't a release. Neither is a board whose silkscreen
  says `-dev`, or a file exported from KiCad's window, which has no version.

Mike orders the boards. Give him the link to the release and what to check in
OSH Park's preview before he pays: every copper layer, inner ones included, the
cutouts and slots, the size, and the version on the silkscreen.

`hardware/fab/README.md`, "Files for OSH Park", has the file list and what `fab`
refuses
([on GitHub](https://github.com/unstable-studios/pcb-gen/blob/main/template/hardware/fab/README.md)).
