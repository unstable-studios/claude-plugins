# Placement and routing

Placement and routing are separate PRs. Mike approves the placement from the
images first: moving a part after routing throws the routing away.

## Scripts

The template ships libraries, not recipes. A board that wants scripted
placement or routing adds its own `gen_<board>_pcb.py` and `route_<board>.py`,
with `regen-pcb` and `route` recipes below the include in its Makefile. They
are optional: a small board can be placed and routed in KiCad.

- `tools/route_core.py` has the shared routing steps. The board script sets
  `PCB`, `PRO`, `CLASSES`, `HAND_NETS`, `SOLID` and `POUR_LAYERS`, writes its
  own `prep`, `finish` and `padvias`, and passes the rest to `main()`. On a
  4-layer board, add the inner pours to `POUR_LAYERS` and list inner layers
  that carry tracks in `INNER`.
- `make` refuses `regen`, `regen-pcb` and `route` without `OVERWRITE=1` on the
  command line. Running the script directly skips that guard, so don't.
- `route_core.py`'s `clear` deletes every zone, hand-drawn pours included,
  and all tracks except those on `HAND_NETS`. A `regen-pcb` rebuilds the board,
  so expect it to delete everything.

## Castellated edges

Settle these at placement; `make fab` refuses a board that gets them wrong:

- Set the pad property "Castellated pad" on each plated hole on the edge.
- Run the board edge through the hole, at least 0.127 mm (5 mil) into it.

OSH Park doesn't fully support castellations. "Files for OSH Park" in the
[fab README](https://github.com/unstable-studios/pcb-gen/blob/main/template/hardware/fab/README.md)
has the limits. Tell Mike before the design depends on them.

## Autoroute the bulk

The order that worked, with Freerouting in Docker:

1. **Net classes** into the project file, so DRC and the router agree. Route
   power nets just wide enough to connect: at full width Freerouting boxes in
   fine-pitch parts and leaves nets open. Copper for the current comes later.
2. **Edge keep-outs.** Freerouting doesn't know the fab's copper-to-edge
   rule, so put a keep-out band along each edge.
3. **High-current trunks**, scripted and locked before the router runs.
4. **Everything but GND** through Freerouting.
5. **GND last**: pours and stitching vias, not tracks.
6. **Power pours** along the routed power nets, clear of GND pads. A pour
   drawn as a plain box fences GND pins into islands.
7. **Cleanup** from the DRC report: drop dangling vias and stubs, stitch
   islands, link stranded pads.

Freerouting gives a different result each run. Never rerun it on a board
Mike has reviewed.

## When to stop

Stop when there are no shorts or clearance errors and another run doesn't
clearly cut the number of open connections. A handful to a few dozen open is
a normal hand-off. Don't change fab rules or layer count to close the rest:
that is Mike's decision.

Leave these for him even when the router connects them:

- Pins boxed in on fine-pitch parts.
- Differential pairs (USB data) and crystals.
- Switching regulator input loops and switch nodes.
- Power copper that needs both layers or a via field.
- Anything the datasheet's layout section restricts, such as no layer change
  before a filter capacitor.

## The hand-routing list

In the board's README, so it stays with the files. Mike should be able to work
down it without reopening datasheets:

- **Open connections:** net, reference and pin, and what is in the way.
- **Power copper to widen:** net, the current it carries, the width it needs,
  its narrowest point now and where that is (x, y).
- **Routes to redo:** what is wrong, what the datasheet asks for, and the
  section.
- **GND return paths** that a trunk cuts.

Then leave the `.kicad_pcb` alone until he says he is done.

## After his hand work

1. If the board has a routing script, add his nets to `HAND_NETS` so a rerun
   keeps them. Not GND: `clear` would then also keep the generated GND stubs
   and vias. So a rerun deletes any GND tracks and vias he routed by hand, and
   his pours: tell him that, and don't rerun without asking him.
2. Set `ROUTED := 1` in the board's Makefile, above the include. `make check`
   now runs the full DRC, and the board's releases get gerbers.
3. Run `make fab`. It refuses problems the DRC doesn't show, such as zones whose
   saved fill is old. Give Mike anything that needs KiCad as a list.
4. Go through the hand-routing list against the board, and delete what is done.
5. Changes from here are edits in KiCad, not reruns.
