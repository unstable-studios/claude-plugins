# The review passes

Three passes, run at the same time. Two go to subagents and one is yours.
Each is read-only: no edits, no commits, no test runs, nothing changed in
the live app.

Before you write a brief, read the routes file, the navigation component
and the home page yourself. Put what you learned in each brief under "What
I already know", so the agent doesn't spend its budget finding it again.
Ask for file and line on every finding, a word limit (about 1,800), and
for anything inferred without reading the code to be marked as inferred.

## 1. Walk the live app (yours)

Open the live app in the session's browser, on Mike's real data, at a
desktop width (about 1,200 px) and a phone width (375 px). If it needs his
sign-in, ask him to sign in in the browser pane. Change nothing: no saves,
no deletes, no forms submitted. Read a page's height from
`document.documentElement.scrollHeight`.

Write down, per page:

- how you got there, and whether there was a second way
- its height in pixels at each width (a page eleven screens tall on a phone
  is a finding by itself)
- what the first screen shows, and whether that is what a person came for
- anything that scrolls sideways
- every word that names a thing, to find one name used for two things and
  two names for one

Then answer the everyday questions on one screen each (on the first app:
"what's on shelf B?", "what needs doing?"). A question with no one-screen
answer is a finding.

Small faults you pass on the way (a clipped label, a dead link, a button
that says the wrong thing) go on a polish list. The plan carries it as
"fixable without the restructure".

## 2. Inventory from the code (`unst:ux-reviewer`)

Not an accessibility audit: say so, and tell this agent to skip contrast,
aria and copy nits (polish comes from your walk). Ask for:

1. **Page inventory.** For each route: what a person does there, its
   sections in order, and every place that links to it. Flag pages with one
   way in or none, and pages reached only by an address or a QR code.
2. **Jobs per page.** For the three heaviest pages, the sections in order
   and which job each serves. Name the app's jobs for it (for example:
   stock, profiles, testing, admin, devices). Call out pages that mix jobs.
3. **Duplicates and overlaps.** One action offered in different forms in
   different places; two names for one concept; one name for two. Quote the
   labels.
4. **Nouns with and without a home.** List every noun the app has. For
   each: is there a list, a page for one, and where is it made, edited and
   removed? Flag nouns that can only be edited inside another's page, and
   lists that don't exist.
5. **Phone and desktop.** Anything structural that differs under 640 px.
6. **Top ten structural problems**, ranked, each with evidence and one
   sentence on what a person experiences.

## 3. Structure and cost (`unst:architect`)

Tell it Mike would accept a ground-up rebuild and that you need to
know what one would cost and what must be kept. It is not designing the
new UI. Ask for:

1. **Layering.** For the big components: how much is model code with unit
   tests, and how much lives in the component? Which could go into a new
   page unchanged, and which are welded to theirs (read route parameters,
   own the heading, assume a page-level provider)?
2. **Mechanisms a new frame must keep working.** Name the ones you found:
   the current-item context, drafts and saving, undo, sync, roles,
   redirects for old addresses, lazy loading. For each: where it is
   mounted, what it assumes about routes, what breaks if they move.
3. **Addresses held outside the app.** Printed codes, emails, firmware, a
   browser extension, other apps, share and invite links, the sign-in
   callback. Have it grep the server and packages for where addresses are
   built. You grep for each one again before the plan relies on it.
4. **Test coupling.** Sample ten browser tests: how do they find things?
   What share would need rewriting if only the frame changed, if pages
   moved to new addresses, if page contents were recomposed?
5. **The UI kit.** What it offers for app structure, and what the app
   hand-rolls that the kit has or lacks.
6. **Size and churn.** Lines per area, and the fifteen files changed most
   in the last 30 days.
7. **Its read:** three ways to restructure, least to most invasive, with
   cost and risk, and which it would pick. Tell it of any hazard you know,
   such as files owned by a template.

## Check the reports

A subagent's count is a claim. Before a number goes in the plan (pages,
tests, files), run the command that produces it. The first plan carried
three wrong counts into review.

## The builder check (`unst:architect`)

After Mike's answers to the first reply are in the plan, and before asking
to merge it. Brief:

> You are a talented front-end engineer. You've been handed a design
> document and asked to plan the build. You can't talk to its author. Read
> `<path>`. You may read the code to check whether a question is already
> answered there; change nothing. Report only the questions you'd still
> need answered: places where you'd have to guess and a wrong guess would
> matter. For each, the question and why the answer changes the plan,
> ranked. Separately, list any statement the code contradicts, with file
> and line. Check at least: `<the five or six claims the plan leans on>`.
> Skip what the document leaves to the builder. Under 600 words.

Sort what comes back into three piles: answered by the code (put the
answer in the plan), minor (settle it, mark it as your call), and Mike's
(bring those in one message, most important first).
