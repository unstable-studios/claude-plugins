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

## Look at the images

`make images` writes five PNGs to `build/images/`: `<board>-2d-top`,
`-2d-bottom`, `-3d-top`, `-3d-bottom` and `-3d-iso`. Open each one before
saying a placement is good: DRC passes a board with a connector facing
inward. Check:

- Connectors at the edge, facing out, with room for the plug and a hand.
- Decoupling capacitors at the pins they serve, and the regulator's input
  loop short.
- Antenna keep-out clear, or off the board.
- Mounting holes clear of parts, with room for the screw head.
- Tall parts not blocking a connector, a button or an iron tip.
- Reference, polarity and pin 1 marks readable, not under a part.
- Parts only on the sides Mike agreed to.

Then give Mike the image paths, with what you want him to decide.

## What they leave out

- **Inner layers.** The 2D plots are front and back only. For a 4-layer
  board, plot each inner layer too, after `make images`, and open the PNG:

  ```bash
  kicad-cli pcb export svg --layers In1.Cu,Edge.Cuts --mode-single --fit-page-to-board \
    --exclude-drawing-sheet -o build/images/<board>-in1.svg <board>.kicad_pcb
  rsvg-convert -w 1400 -b white build/images/<board>-in1.svg -o build/images/<board>-in1.png
  ```

- **Missing 3D models.** A part with no model is just absent from the 3D
  render. Compare with the 2D plot before calling a space free. If most parts
  are missing, `KICAD10_3DMODEL_DIR` isn't pointing at KiCad's models: the
  Ubuntu `kicad` package doesn't include them.
- **Current zone fills.** `make drc` refills zones for the check and doesn't
  save them, so the plots can show an old pour. Fill and save the board
  first, or ask Mike to if he is routing.
- **The back is mirrored** in the 2D plot, as seen from behind.

## Version on the board

Silkscreen and title blocks that use `${VERSION}` show `x.y.z-dev`, except on
the commit with the release tag `<board>-vx.y.z`. A board that says `-dev`
wasn't rendered from a release: don't order from it.

**Gap:** no target produces the board files for the fab yet (pcb-gen #7). The
Makefile passes the version to `kicad-cli` and doesn't store it in the project,
so a file exported from KiCad's window has no version on it. Tell Mike that
before he orders a board.
