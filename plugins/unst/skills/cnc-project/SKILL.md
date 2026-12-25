---
name: cnc-project
description: Use when designing, planning, cutting or assembling a plywood, furniture or fixture project for the CNC router, table saw or Domino, or when writing cut lists, labels, toolpaths, G-code, setup sheets, assembly guides or USB drives for the shop (VCarve Pro, Masso, Festool DF 500, vacuum table, MATCHFIT).
---

# CNC and woodworking project for Unstable Studios

Parts go from a model to VCarve Pro to a Masso controller, with a table saw,
track saw and Festool DF 500 beside it. Most mistakes so far came from the
hand-offs: a stale label, a missed hand operation, a depth nobody measured.
So the plan and the shop document carry the checks, not anyone's memory.

## Where things happen

| Place | What | So |
|---|---|---|
| Desk, or the Claude app | Design, VCarve, docs | Mike may be on a phone: send files, not paths |
| Office | Label printer and page printer | Say what to print before he walks to the shop |
| Shop | CNC, saws, iPad with PDF Expert | He can't ask the model: the PDF has to answer |
| Between | USB drive or MASSO Link | Copy with `scripts/usb-copy.sh`, never by hand |

## Order of work

Each step ends in something Mike can check. Don't start one before the last
is settled.

1. **Measure the space** with doors, trim and corners, and write the maximum
   size in the design.
2. **Get the hardware in hand** (slides, hinges, inserts, supplies) and
   measure it. A catalog model or stand-in is not enough to drill for.
3. **Design** (`references/design.md`), approved by Mike.
4. **Freeze it**, except sizes the design names as open until the dry fit,
   such as drawer width. Those parts are cut in a second stage. Any other
   change after the first cut lists what it does to parts already cut, labels,
   G-code and docs, and Mike agrees first.
5. **Shop document and labels** (`references/shop-docs.md`).
6. **Cut one complete unit**, hand operations included: the carcass, dry fit,
   then the parts sized from it. Dry fit it all with the real hardware. Stop
   here until Mike says it fits. A one-off is its own first unit, with one
   drawer or door done before the rest.
7. **Cut the rest**, batched by setup (`references/machining.md`).
8. **Dry fit, then assemble**, from the same document.

## Every plan includes

Fill in all of these before the freeze; the print list follows it. Ask Mike
for what only he knows, and work out the rest.

- **Space:** measured width, depth and height at several points, doors and
  drawers swinging or open, how it is anchored; the design's size.
- **Hardware:** each item, measured or not, on hand or ordered.
- **Open sizes:** what waits for the dry fit, and the sum that sets it.
- **Joint table:** joint, rabbet/dado/Domino, reference face, position,
  depth, how it is fixtured. One row per joint, none left as glue only.
- **Setup table:** machine, stock, hold-down, X/Y zero, Z zero, bits in
  order, parts, the depth to measure before unloading. Hand operations are
  rows too.
- **First unit:** which parts, and what the dry fit has to prove.
- **Stock:** the workshop piece or new sheet for each blank, and the offcuts to
  expect.
- **Print list:** each label and page, with its build stamp.

## Decisions that are Mike's

Ask with a recommendation:

- Overall size, species, show faces and grain.
- Joint type where it shows, and any joint without a rabbet, dado or Domino.
- Buying sheets, and which offcuts to use.
- Recut or salvage, when a part goes wrong.
- Z zero on the table or the material, once per project.

## Rules that held

- **Measure thickness positions from the outside face**, as a fixed number,
  never half the measured thickness. `references/design.md` has the exception.
- **Ply thickness shouldn't matter.** Overlap or trim hides the variation.
  Dadoes and rabbets are the exception: size them to measured stock.
- **The size on a tag, drawing or cut sheet is the size to cut.** Mike cuts to
  the tag. An allowance goes in that number, never in a note.
- **Saw first, CNC second.** The table saw makes the final rectangle; the CNC
  adds holes, slots and pockets to that one part.
- **Measure a depth before unloading.** Once the part moves, the pass can't be
  rerun.
- **Few bit changes.** One bit per diameter per job, and drop a bit that has
  only a little work.
- **Never tell Mike to ignore a file on the USB drive.** Opening a macOS `._`
  file on the Masso crashes it. Remove it.
- **Record a part as done when he says so**, in the project's cut record, with
  the date. Don't rebuild the list from the conversation.

## References

- `references/design.md`: joints, reference faces, Dominos, thickness,
  what has to be on hand.
- `references/machining.md`: which machine, hold-down, zeros, bits, holes,
  VCarve and G-code.
- `references/shop-docs.md`: the one document, labels, stamps, deltas, the
  USB copy, stock and offcuts, the cut record.
- `scripts/usb-copy.sh`: puts G-code on a USB drive. "USB drives" in
  `references/shop-docs.md` says how.
- `references/lessons.md`: mistakes already caught once. Read it before the
  first cut and before any recut.

## Where to look

- `unstable-studios/vectric-config` has the post processors, the bit
  inventory, the Masso tool table and the setup sheet template. Its README
  says how each is installed. Tool numbers come from there.
- The vtdb-editor app is the source of truth for the tool library and feeds.
  Match tools by uuid, never by name.
- The workshop app lists sheets and offcuts on hand.
- An earlier project repo has working generators for cut lists, labels,
  stamps, deltas and assembly guides, and the VCarve Lua that builds the
  sheets. Find it by `tools/vcarve_sheetpaths.lua` under
  `~/src/github.com/unstable-studios`. Reuse them, but check them against this
  skill: they predate some of these rules.
