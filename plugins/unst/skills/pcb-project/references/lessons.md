# Mistakes already caught once

Check your change against these before opening a PR. Add one here when a
review or a bench test catches something the next board could repeat. This
file is public: no project names, clients or prices.

## Circuit

- **Inductor saturation current** above the regulator's maximum current
  limit, not above the load. In a short, current climbs to the limit first,
  and a saturated inductor stops limiting it.
- **Fuse families share pads.** Fast-acting and slow-blow parts fit the same
  footprint, so nothing on the board shows the wrong one. Check the family in
  the MPN against the inrush, and the maker's derating for continuous load.
- **One 2-pad jumper per setting.** On a jumper that picks between settings,
  a solder blob can make a state nobody designed. All open must be the safe
  setting, and say on the silkscreen or README what closing two does.
- **Capacitance on VBUS at attach.** Count everything VBUS charges before a
  PD contract, including bulk behind a diode, against the USB Type-C limit.
  Bulk that doesn't fit goes behind the PD switch.

## Footprints

- **Library footprints can break the fab's rules.** Thermal vias drilled
  smaller than the fab's minimum, and fine-pitch pads closer than its minimum
  gap, have both come from KiCad's own library. The ESP32-WROOM ones have
  0.2 mm vias, and OSH Park's minimum hole is 0.254 mm. Copy the footprint to
  `hardware/lib/` under its own name and fix it there. Use the copy in the
  schematic, on the board and in `parts.csv`, and record the edit in that
  folder's README. Don't loosen the rule.

## Generated files

- **Seed the UUIDs** in a placement script
  (`pcbnew.KIID.SeedGenerator(<fixed number>)`). The same netlist then gives
  the same file, and a regen diff shows only what changed. `tools/kisch.py`
  already does this for schematics.
- **Filling zones on a board just created in Python can crash.** Save it,
  load it again, then fill. `tools/fill_zones.py` does the last two.
- **Removing items breaks later calls in the same process.** After
  `board.Remove()`, `pcbnew` objects can lose their types. Do removal in its
  own run, as `route_core.py clear` does.
- **Placement is keyed by reference.** A part added in the middle of a
  schematic script renumbers the ones after it, and they land in each other's
  places. Add new parts at the end, and keep a removed part's reference
  reserved.

## Commands

- **Don't export `BOARDS`** in a shell or a workflow. `board.mk` reads it as
  the number of boards to order for.
