---
name: app-restructure
description: Use when asked to review an app's structure, navigation, user flows, user stories or information architecture, when an app "grew organically", feels messy or disorganized, has too many ways into similar pages, or its purpose has shifted since it was started, and when the owner raises a UI rebuild, redesign, reorganization or restructure of an existing web app.
---

# Restructuring an app that grew one feature at a time

The shape that worked the first time this was done, on a web app of about
26 pages and 600 browser tests, in December 2026 (see "Where to look"). Use
it unless the project gives a reason not to, and say so when you depart
from it.

What that work has proved: the review, the plan, Mike's agreement to it,
 the groundwork, the new frame (bar, settings pages, home page) shipped,
and every phase's screens drawn and agreed. Not yet proved: the phases that
redraw the pages themselves, and moving shared parts to the UI kit. Those
parts of this skill are a plan, not a record.

The features exist and work. What is wrong is the arrangement, and the
arrangement usually still describes what the app was when it started.

## Order of work

Each step ends in something Mike can check. Don't start one before the last
is settled.

1. **Get the premise.** One sentence in Mike's words: what the app started
   as and what it mainly is now. If the request doesn't say, ask that one
   question first. It heads the plan, and every finding is judged against
   it.
2. **Review**, three passes at once, read-only (`references/review-passes.md`):
   walk the live app on real data at desktop and phone widths; inventory the
   pages, ways in, jobs and nouns from the code; and have the structure and
   the cost of a rebuild read from the code. Run the command behind every
   count before it goes in the plan.
3. **Stories.** Read the app's user stories if it has them (`docs/`); if
   not, write the ten everyday ones from the walk. For each, count the
   screens it takes today. The plan says where each is answered afterward.
4. **Find who holds each address** from the code, not by asking: printed
   codes, emails, firmware, a browser extension, other apps, share links.
   An address held outside the app stays.
5. **Write the plan** (`references/plan-template.md`) on a docs branch,
   uncommitted until Mike has read the summary.
6. **First reply:** the findings ranked with evidence, the proposal as one
   drawing (the areas and the home page), the approach, and at most three
   decisions the drawing can't carry, each with your pick. Ask here what
   bothers him about the parts the review found sound.
7. **Builder check**, once those answers are in the plan and before asking
   to merge it: a fresh agent reads the plan cold against the code (brief
   in `references/review-passes.md`). Fix what the code contradicts. Bring
   Mike only the questions that are his.
8. **The plan merges as its own PR** when Mike says so. Then file a
   milestone: the groundwork steps as issues ready to build, and one issue
   per later phase that says it starts with its screens drawn and agreed.
9. **Groundwork**, with no visible change: one helper that every browser
   test starts from, every address in a test built by the routes file's
   helpers, and the shared layout parts (tabs, page frame) adopted with
   identical markup. After it, moving an address or a heading changes one
   file, not seventy.
10. **The frame**: the bar, the settings pages, the home page. Then give
    Mike something to open: a dev server on the latest, with an export of
    his own data imported, and a list of what is different on it and what
    is not yet. The pages inside the frame still look the same at this
    point; say so before he finds out.
11. **Each page phase, in order:**
    1. Draw its screens, desktop and phone, on made-up data: HTML, shown
       inline where the session can, otherwise as a screenshot.
    2. Render the drawing at the width it will be shown and look at it
       before showing it.
    3. Get Mike's yes. Record it in the plan as a numbered decision with
       his words and the date, in a small docs PR.
    4. Split the phase into step issues, each with "Done when".
    5. Build one PR per step. Open the built screen at both widths beside
       its drawing. Run `unst:reviewer` over the diff and test its claims
       against the code.
    6. Tick the step on the phase issue.
12. **Last:** one pass that applies the plan's words table everywhere, then
    the shared parts move upstream. Each phase reaches users in an ordinary
    release, which is Mike's to merge.

## Approach

Rebuild the frame and the page layouts; keep the logic under them. Never a
second app built beside the first and switched over at the end: it has no
tests until the end and two apps to keep working meanwhile.

"Keep" is not yours to decide for anything a person looks at. The review
can say a table or a wizard is sound code, and the plan lists it under
"What is in good shape". Only Mike can say it isn't part of what bothers
him, so the plan calls nothing visible "reused" until he has.

## Shared parts

When a part looks general (tabs, a page frame, a sectioned settings page, a
list), count which of the studio's other apps hand-roll it, with the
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
| The premise, the areas and the home page | Process, files, test strategy |
| Every screen, from its drawing | The order of steps inside a phase |
| Words for the app's main things | Wording of minor labels, to `unst:ui-copy` |
| What is removed, and what asks the user to do something | Thresholds and defaults, with the reason |
| Pulling a visible page forward against the order | |

A musing is a requirement. On the first app, "maybe that isn't the right
word" and "I don't love having to remember to mark it" each changed the
design.

## Rules, each from a mistake

The examples are the first app's (it tracks spools of filament).

| Rule | What went wrong without it |
|---|---|
| The drawing is the design. Make rows unable to wrap, add up the widths, render it and look | A mark wrapped to its own line and the owner asked what it was |
| A question about a drawing means the drawing failed. Fix the drawing, then answer | The same |
| Draw nothing the app doesn't have. A new concept is named as new and asked about | A filter counted spools "picked for a print"; the app has no such thing |
| A label says only what the data knows | "Sealed" for any spool with no opened date |
| Check a behavior in the code before proposing it | "Full" was proposed where the app can't tell full from never weighed |
| Issue text matches the agreed drawing. Reread the drawing when writing the issue | A sort order written the opposite way to the drawing |
| Add nothing that needs someone to remember to mark it done. Work it out from data, or leave it out | A drying reminder nobody wanted to tick off |
| Say in the plan, and again at the first merge, that with the frame first the pages look the same for a while. Name the first phase that redraws a page | After a dozen merged PRs: "it looks mostly the same" |
| Old tests move with their assertions. Never delete one to get green | |
| A local run that differs from CI gets its log read before it is called flaky | A test that only failed against a production build |

## Where to look

The first app is the repo under `~/src/github.com/unstable-studios` whose
`docs/design/app-structure.md` is titled "App structure". That file is the
plan as it stands, with its decisions; the "Filament manager" milestone in
that repo has the issues, phase by phase. Clone it if it isn't there; the
skill stands without it.
