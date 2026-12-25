# Machining

## Which machine

| Part | Machine |
|---|---|
| Straight rectangle | Table saw or track saw, to final size |
| Holes, slots, pockets, grooves in it | CNC, one finished rectangle at a time against a stop |
| Curves or a shaped outline | CNC, oversize blank |
| Thin strips | Table saw. They flex and lift on the CNC |
| Longer than the bed | CNC with the end hanging off, if the work is in reach |

If a part does need cutting out of a blank, leave tabs, and saw and flush-trim
them. Snapping a tab splits the show face.

## Hold-down

Name the method in every setup row.

- **Vacuum table with stops:** good for finished rectangles. Holes stop short
  of a bare table. Narrow parts give little hold: push on the first one before
  cutting.
- **MATCHFIT spoilboard (coming):** draw each clamp and its no-go zone, at
  clamp height plus the collet nut, and keep rapids out of it. Ask for the
  dovetail grid's spacing; don't assume it.
- **Double-sided tape:** strips near the outer edge. It doesn't replace tabs.

## Zeros and depth

- **One Z zero convention per project**, in every setup row and G-code header.
  A file that breaks it says so first, in capitals.
- Through cuts and vacuum work suit zero on the table; pockets measured from
  the face suit zero on the material. The choice is per project, not per file.
- Re-zero Z on each sheet. Run the first file of a new kind in the air.
- Before unloading, measure one pocket per bit against the setup row. Off by
  more than 0.2 mm: fix Z and rerun in place.

## Holes

| Hole | How |
|---|---|
| Bigger than the bit | Pocket it with the end mill already loaded |
| Same size as the bit, position matters | Twist drill, about 3,000 rpm, full-retract pecks |
| Pilot, position matters, no spare bit change | Peck the surface about 1 mm as a mark, drill by hand to depth |
| Same size as the end mill, no drill to hand | Plunge at low rpm, never at the routing speed: it burns |

Marks and hand-drilled holes are rows in the hand operations, or they get
missed.

## Bits

- One bit per diameter per job: pick the one that suits the hardest work at
  that size.
- Group each sheet by bit, so each loads once.
- Downcut or compression where a face shows. Lead in on the waste side.
- A last pass belongs in the same toolpath, not a second trip round.
- Speeds and feeds come from the tool library for that material. A slow feed
  at routing speed burns as surely as a fast one breaks bits.

## VCarve and G-code

- Never move the job's XY origin: it is job-wide and invalidates every
  toolpath.
- Existing VCarve files rapid to X0 Y0 after the spindle starts. Keep that
  corner clear.
- Before a file goes to the shop, check it by script: bits in order, deepest
  Z per bit, no rapid below the surface, extents inside the blank.
- A G-code file written by hand follows the installed post's header and
  footer, says so in a comment, and gets the same check.
- When a sheet is posted again, the old file comes off every USB drive.
