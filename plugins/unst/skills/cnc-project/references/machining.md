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

- **Vacuum table with stops:** good for finished rectangles. On a bare table,
  holes stop about 0.5 mm short, and finishing them by hand is its own row. Narrow parts give little hold: push on the first one before
  cutting.
- **MATCHFIT spoilboard (coming):** draw each clamp and its no-go zone, at
  clamp height plus the collet nut, and keep rapids out of it. Ask for the
  dovetail grid's spacing; don't assume it.
- **Double-sided tape:** strips near the outer edge. It doesn't replace tabs.

## Zeros and depth

- **One Z zero convention per project**, in every setup row and G-code header.
  A file that breaks it says so first, in capitals.
- Recommend the material for mostly pockets, since their depth is from the
  face, and the table for mostly holes and through cuts. With table zero, a
  pocket's depth is off by any error in the stock thickness.
- Zeroing on the material: re-zero for every part or sheet.
- Run the first file of a new kind in the air.
- Before unloading, measure one pocket per bit against the setup row. More than
  0.2 mm shallow: fix Z and rerun in place. Too deep, or already unloaded:
  stop, measure every part from that setup, and ask Mike whether to recut or
  salvage. In a setup with only holes, measure one hole.

## Holes

| Hole | How |
|---|---|
| Bigger than the bit | Pocket it with the end mill already loaded |
| Same size as the bit, finished on the CNC | Twist drill, about 3,000 rpm, full-retract pecks |
| Pilot, finished by hand anyway | Peck the surface about 1 mm with the bit already loaded, drill by hand to depth |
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
- Before a file goes to the shop, check it by script (write a
  small one if the project has none): bits in order, deepest
  Z per bit, no rapid below the surface, extents inside the blank.
- A G-code file written by hand follows the installed post's header and
  footer, says so in a comment, and gets the same check.
- When a sheet is posted again, the old file has to come off every USB drive:
  see "USB drives" in `shop-docs.md`.
