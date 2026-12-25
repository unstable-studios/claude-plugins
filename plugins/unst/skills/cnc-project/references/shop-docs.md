# Shop document, labels and G-code

## One document

One PDF per project, in the order the work happens. Not a cut list, a review,
a run order and a guide that each hold part of the answer.

1. **Contents**, linked.
2. **Status:** what is done, what is next, what changed since the last build.
3. **Buy and have ready.**
4. **Machining**, one page per setup, hand and CNC mixed in run order. Batched
   by machine, then stock thickness, then bit.
5. **Dry fit**, one page per unit, with what to check.
6. **Assembly**, one page per step, drawn. Glue-ups name the clamps and what
   has to go in first.
7. **Part index:** each part code, linked to its setup and assembly pages.

A setup page has: a drawing with the reference face and edge marked, the row
from the setup table, where the label goes, a checkbox per part, and the depth
to measure. Every hand operation has its own checkbox: one in a note gets
missed.

For PDF Expert on the iPad: bookmarks for each section and page, links between
part codes and pages, real text so search finds a code, letter size, type that
reads at arm's length, and room to write. Open the PDF and check the bookmarks
and links before sending it.

## Labels

- Every part has its own code. A blank's label lists the parts it gives; a
  part's label names its blank.
- The label shows the size to cut. A blank's label and its part's label show
  different sizes when there is an allowance.
- **The label's place is part of the setup:** which face, which corner, which
  way up. Draw it on the setup page, on a hidden face, off every cut and glue
  area. A label under the part breaks the vacuum seal.
- The label marks the reference face, the front and the top. Mirror-image
  parts say L or R.
- Keep print inside the label printer's margins, in black.

## Stamps and deltas

- Every page, label and G-code header has the build it came from.
- After any change, say exactly which pages, labels and files to reprint or
  recopy, by code. "Reprint everything" only when that is true.
- Don't reprint a label for a part that is already cut and unchanged.

## USB drives

From the project, with the script's full path:

```bash
bash <this skill's folder>/scripts/usb-copy.sh <G-code folder> <drive name>
```

It copies the `.nc` files, removes macOS's `._` files and `.DS_Store`, remounts
the drive to compare every copy, and ejects. The drive name is the one Finder
shows; only an external FAT or exFAT drive is accepted.

- `WOULD REPLACE`: a different file has that name, and nothing was copied.
  Check it is an old version, not another project's, then add `--replace`.
- `NOT IN SOURCE`: G-code on the drive that the folder doesn't have. Tell Mike.
  If he says to delete it, he plugs the drive back in.

Finder and plain `cp` leave `._` files behind, `cp -X` included. For MASSO Link,
send the `.nc` alone.

Keep a line per drive in the cut record: name, build, date.

## Stock and offcuts

Mike shouldn't have to remember to log anything. Tie it to what he already
says.

- The plan names the workshop piece for each blank, and the sheets to buy.
  Pull a new snapshot first: an old one names pieces that are gone.
- When the last blank from a piece is cut, the piece is used. Ask one question
  then: "Anything left worth keeping?", with the size you expect.
- An offcut counts if it is at least 150 mm wide and 300 mm long. Smaller is
  scrap and isn't tracked.
- Sizes in the app are measured, not worked out. Mark an expected size as
  expected.
- The project's token can only read. Give Mike the changes as one short list
  to enter in the app.
- If a named piece isn't on the rack, take the next match and correct the
  record. Don't hunt for how it went missing.

## Cut record

A file in the project repo, one entry per part: cut to size, machined, hand
work, dry fit, installed, with dates. "It's cut" for a CNC part means
machined; hand work stays open until he says so. Update it in the same turn Mike reports something, and
read it before saying what is left. If his report doesn't match a code, ask
which.

Never test against the record's contents: stock and progress change daily.
Test the generators on made-up parts.
