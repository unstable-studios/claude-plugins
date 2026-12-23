# Parts and orders

## Where parts come from

DigiKey for every line, consumables included. Use another supplier only when
DigiKey doesn't carry the manufacturer, or the part is out past the build
date. Then set that line's `Supplier` and flag it in the PR: what, why, and
the date DigiKey expects stock.

## Check each part

Look these up live and put the date in the PR. If the site can't be
reached, list the part as unchecked. Never fill in a number from memory.

- **Stock and lead time**, for the whole order plus spares, not one board.
- **Lifecycle:** active. Not recommended for new designs, last-time buy or
  obsolete means pick another.
- **Second source** for anything only one manufacturer makes: name the
  drop-in, or say there isn't one.
- **Ratings from the datasheet**, at the board's worst case.
- **Package and footprint** against the datasheet's land pattern, and the
  footprint against the fab's minimums (`references/lessons.md`).
- **Pack size**, if it isn't sold singly.
- **Assembly:** it fits the agreed passive size and sides, and survives a
  lead-free profile.

## `parts.csv` is the source

- `make parts` writes Manufacturer, MPN and Supplier into the schematic and
  the board. Never type them in KiCad. Close KiCad first, and don't run it
  while Mike is routing: it writes the `.kicad_pcb` too.
- Rows are matched on Value and Footprint together, and with two rows for
  the same pair the last one wins without a warning. Put what sets a part
  apart in its Value: `10uF 50V`, not `10uF`.
- An MPN of `-` means nothing to buy, such as a net tie. An empty one stops
  `make order`.
- `make check` includes the parts check once `parts.csv` has a row.

## Order

```bash
make -C hardware/<board> partscheck && make -C hardware/<board> order BOARDS=3
```

Never skip `partscheck`. `make order` takes part numbers from the schematic, so
after an edit to `parts.csv` without `make parts` it orders the old ones.

`make order` writes one CSV per supplier to `build/order/`. DigiKey's uploads to BOM
Manager. `BOARDS` defaults to 1, so always pass the count Mike chose.

- **Spares:** cheap parts (SMD resistors, capacitors, LEDs, diodes) get at
  least 10, or +20 %. The rest get +10 % from 5 up, and none below that. Set
  `CHEAP_FOOTPRINTS` in the board's Makefile to change which are cheap. It
  replaces the default list, so repeat the prefixes you want to keep.
- A small run gets no spare of its ICs. Point out any that are easy to ruin,
  such as fine-pitch parts, and ask whether to add one. A row in `extras.csv`
  with the same Supplier and MPN adds to the BOM line's quantity. Set its `Per`
  to `run`, or the spare is multiplied by `BOARDS`.
- **Consumables** go in `extras.csv`: lead-free paste, flux, wire, stencils.
  Set `Per` to `run` for once per order; otherwise the quantity is multiplied
  by `BOARDS`. These rows get no spares. Two-sided reflow needs two stencils.

Before Mike orders, give him the board count, the total, the lines not from
DigiKey, and the lines whose stock you couldn't check.

## Prices

Mike exports the priced list from BOM Manager. Read it back with:

```bash
python3 tools/import_prices.py <export.csv> hardware/<board>/parts.csv hardware/<board>/extras.csv
```

- Leave out a parts list that has only its header row: the script fails on it.
- Prices are per order unit, so a part sold in packs needs the pack price.
- It prints the parts the export had no price for. Those usually have no
  stock or no match, so look at each one.
