---
name: app-restructure
description: Use when asked to review an existing web app's structure, navigation, user flows, user stories or information architecture, when an existing app "grew organically", feels messy or disorganized, has too many ways into similar pages, or its purpose has shifted since it was started, and when the owner raises a rebuild, reorganization or restructure of its whole UI. Not for a new app, a native app, or the redesign of one page.
---

# Restructuring an app that grew one feature at a time

The shape that worked the first time this was done, on a web app of about
26 pages and 570 browser tests, in December 2026 (see "Where to look"). Use
it unless the project gives a reason not to, and say so when you depart
from it.

What that work has proved: the review, the plan, Mike's agreement to it,
the groundwork, most of the frame shipped (the bar, the library's settings
page, the account page's first sections, the home page's list), and every
later phase's screens drawn and agreed. Not yet proved: the phases that
redraw the pages themselves, the pass over the app's words, and moving
shared parts to the UI kit. Those parts of this skill are a plan, not a
record.

The features exist and work. What is wrong is the arrangement, and the
arrangement usually still describes what the app was when it started.

Three words used below. The **bar** is the app's top navigation. The
**frame** is everything around a page's content: the bar, the settings and
account pages, the home page. The **routes file** is the one module that
builds the app's addresses.

## Order of work

Mike sees the result at steps 6, 8 and 10, and every drawing in step 11.
The other steps are yours. Don't start one before the last is settled.

1. **Get the premise.** One sentence in Mike's words: what the app started
   as and what it mainly is now. If the request doesn't say, ask that one
   question first. It heads the plan, and every finding is judged against
   it.
2. **Review**, three passes at once, read-only (`references/review-passes.md`):
   walk the live app on real data at desktop and phone widths; inventory the
   pages, ways in, jobs and nouns from the code; and have the structure and
   the cost of a rebuild read from the code. Run the command behind every
   count before it goes in the plan.
3. **Stories.** Read the app's user stories if it has them (`docs/`), and
   build the plan on them. If it has none, write the everyday ones from the
   walk, with the screens each takes today. (The first app had them; writing
   them fresh is untried.)
4. **Check who holds each address.** The structure pass lists the addresses
   held outside the app. Grep for each yourself. One held outside the app
   stays where it is.
5. **Write the plan** (`references/plan-template.md`) on a docs branch,
   uncommitted until Mike has read the summary.
6. **First reply:** the findings ranked with evidence, the proposal as one
   drawing (the areas and the home page), the approach, and at most three
   decisions the drawing can't carry, each with your pick. Ask here what
   bothers him about the parts the review found sound. If the review finds
   the structure sound, say so and hand over the polish list: there is no
   restructure to plan.
7. **Builder check**, once his answers are in the plan and before asking
   to merge it: a fresh agent reads the plan cold against the code (brief
   in `references/review-passes.md`). Fix what the code contradicts. Bring
   Mike only the questions that are his.
8. **The plan goes up as its own PR.** Then file a milestone: the
   groundwork steps as issues ready to build, and one issue per later phase
   that says it starts with its screens drawn and agreed.
9. **Groundwork**, with no visible change. Where the app has browser
   tests: one helper that every test starts from, and every address in a
   test built by the routes file. Then the shared layout parts (tabs, the
   heading-and-actions wrapper every page uses), adopted with identical
   markup. After it, moving an address or a heading changes one file, not
   seventy. Where the app has no browser tests, say in the plan that
   nothing will catch a page that moved.
10. **The frame**, through the phase loop below. When it ships, give Mike
    something to open: a dev server on the latest, with his own data
    imported if the app can import it and example data if not, and a list
    of what is different on it and what is not yet. The pages inside the
    frame still look the same at this point; say so before he finds out.
11. **Each page phase**, through the same loop.
12. **Last:** one pass that applies the plan's words table everywhere, then
    the shared parts move upstream.

## The phase loop

For the frame and for every page phase.

1. Draw the phase's screens, desktop and phone, as HTML: shown inline where
   the session can, otherwise as a screenshot. Use real names and realistic
   counts from the walk, and say which values are made up.
2. Render the drawing at the width it will be shown and look at it before
   showing it.
3. Get Mike's yes. Record it in the plan as a numbered decision with his
   words and the date, in a small docs PR.
4. Split the phase into step issues, each with "Done when".
5. Build one PR per step. Open the built screen at both widths beside its
   drawing. Run `unst:reviewer` over the diff and test its claims against
   the code.
6. Tick the step on the phase issue.

Steps 1 to 4 can run ahead for later phases while earlier ones build; on
the first app every phase was drawn and agreed while phase 3 was still
being built. A phase is never built before its yes.

Merging is Mike's, as everywhere. On the first app he said to merge PRs as
they passed review and CI once the first drawings were agreed; that was his
to say, for that work only. A release is always his.

## Approach

Rebuild the frame and the page layouts; keep the logic under them. Never a
second app built beside the first and switched over at the end: it has no
tests until the end and two apps to keep working meanwhile.

"Keep" is not yours to decide for anything a person looks at. The review
can say a table or a wizard is sound code, and the plan lists it under
"What is in good shape". Only Mike can say it isn't part of what bothers
him, so the plan calls nothing visible "reused" until he has.

## Shared parts

When a part looks general (tabs, a page wrapper, a sectioned settings page,
a list), count which of the studio's other apps hand-roll it, with the
command, and put the table in the plan. Build it in the app first, in one
folder that imports only the UI kit, with words and links passed in. Promote
it once it is polished: every page its phase names uses it, its props
haven't changed for a phase, and it has been checked on a phone, by
keyboard and in both themes. Mike picks what goes upstream.

A file the app template owns (the bar, an account page) is edited in place
in the app until its part is promoted. A template update will conflict on
it meanwhile; resolve by hand in the app's favor and say so in the plan.

## Whose call

| Mike's | Yours, stated as a call he can overrule |
|---|---|
| The premise, the areas and the home page: the first drawing | Process, files, test strategy |
| Every screen, from its drawing | The order of steps inside a phase |
| The words for the app's main things: the plan's words table | Minor labels, to `unst:ui-copy` |
| What is removed, and what asks the user to do something: listed in the plan | Thresholds and defaults, with the reason |
| Pulling a visible page forward against the order | |

A musing is a requirement. On the first app, a passing doubt about one
word and a remark about not wanting to remember to mark things done each
changed the design.

## Rules, each from a mistake

The examples are the first app's (it tracks spools of filament).

| Rule | What happened |
|---|---|
| The drawing is the design. Make rows unable to wrap, add up the widths, render it and look | A mark wrapped to its own line and Mike asked what it was |
| A question about a drawing means the drawing failed. Fix the drawing, then answer | The same |
| Draw nothing the app doesn't have. A new concept is named as new and asked about | A drawing counted spools "picked for a print"; the app has no such thing |
| A label says only what the data knows | "Sealed" for any spool with no opened date |
| Check a behavior in the code before proposing it | "Full" was agreed for an unused spool before anyone checked that the app can't tell full from never weighed; adding a spool then had to ask |
| Issue text matches the agreed drawing. Reread the drawing when writing the issue | A sort order written the opposite way to the drawing |
| Add nothing that needs someone to remember to mark it done. Work it out from data, or leave it out | A drying reminder nobody wanted to tick off |
| Say in the plan, and again at the first merge, that with the frame first the pages look the same for a while. Name the first phase that redraws a page | After a dozen merged PRs: "it looks mostly the same" |
| Keep the plan's status line and decisions current as each yes arrives | The plan still said screens were to be drawn after all were agreed |
| Old tests move with their assertions. Never delete one to get green | |
| A local run that differs from CI gets its log read before it is called flaky | A test that failed only against a production build |

## Where to look

The first app is the repo under `~/src/github.com/unstable-studios` whose
`docs/design/app-structure.md` is subtitled "a filament manager first"; if
that doesn't find it, ask Mike. That file is the plan as it stands, with
its decisions, and the repo's "Filament manager" milestone has the issues,
phase by phase. The skill stands without it.
