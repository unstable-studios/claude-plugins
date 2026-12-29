# The plan document

One Markdown file in the app's repo (`docs/design/app-structure.md`), on a
docs branch, merged as its own PR before any code. It is kept current: each
later decision is a small docs PR that edits it.

Sections, in order. Each line says what the section holds. The first
app's plan differs in small ways (three separate goals headings, a status
paragraph); follow this outline, not its headings.

## Status

One paragraph: what is agreed, with whom and when, and what is still to be
drawn. Links to the design docs it builds on.

## Intent

Mike's premise in his own words, quoted and dated ("we started it as X
and now it's primarily Y"). Then three or four sentences on what the
structure still says and what it should say.

## What the review found

- **Structure:** numbered findings, each with a bold claim, the evidence
  (file and line, pixel heights, counts) and what a person experiences.
- **Polish, fixable without the restructure:** a list. It becomes one
  issue that can be worked at any time.
- **Stories:** only where the app has no user stories document. Each
  everyday story, the screens it takes today, and where it is answered in
  the new structure. Where it has one, the Status paragraph links to it.
- **What is in good shape:** the parts the review found sound. Not "what
  we will reuse": Mike hasn't cleared them yet.

## Goals, Non-goals, Anti-goals

Anti-goals are what would make it a failure even if it works: a second
app built beside the first, a printed or emailed address that stops
working, the old main job buried, a home page of numbers nobody acts on.

## The structure

- A table of areas: name, address, what is in it.
- The bar, desktop and phone.
- One subsection per area and per kind of page.
- **Settings:** where each setting lives, by one rule a person can say
  aloud (on the first app: "saved in the library" or "about you").
- **Starting out:** what a new person sees, and what is optional.
- **Words:** a table of every overloaded word, what it means from now on,
  and what the other meanings are renamed to.
- **Page rules:** one heading, one filled button, where Save lives.

## The list and table views

Where the app has them. Rules for every list (nothing scrolls sideways as it opens, one toolbar,
one-line rows, one shared component). Then, per table, the alternatives
considered with what each costs, and the pick.

## What goes upstream

A table: the part, where it would live (UI kit or template), which other
apps hand-roll it today (counted, with the command), which phase builds
it. Then what "polished" means and what stays in the app.

## Addresses

A table of every address that changes or is held outside the app: the
address, who holds it, what happens to it. Held outside the app means it
stays.

## Constraints

What the frame must keep working, from the structure pass.

## Approaches

The two or three ways considered, what each costs in code and tests, the
pick, and why.

## Phases

A table: phase, what ships, which findings it answers. Each phase ships
alone. Say plainly which phase is the first to redraw a page.

## Decisions

Numbered, never renumbered. Each group opens with who, when, about what,
and their words in quotes. Your own calls go in a separate list marked as
yours.

## Left to the builder

What the plan leaves open on purpose. Delete an item the day a decision
settles it.
