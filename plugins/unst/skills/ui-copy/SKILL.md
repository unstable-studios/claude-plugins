---
name: ui-copy
description: Rules for writing UI copy (labels, buttons, help text, notices, errors, confirmations, empty states). Use when writing, editing or reviewing any user-facing text in an app or site, including server error messages people see.
---

# UI copy

Text in the interface is part of the controls. It names a thing, an action
or a state, in the fewest words that do the job. It doesn't talk to the
person, explain how the system works, or comment on what just happened.

Based on the published product-writing guides of Apple, Google Material,
Microsoft, Atlassian, Shopify and GitHub Primer, and on Stripe's and
Linear's shipped UI. URLs in `references/sources.md`.

## Write to the surface

Most chatty copy is a sentence where the surface wants a fragment.

| Surface                          | Form                           | Length            | Example                          |
| -------------------------------- | ------------------------------ | ----------------- | -------------------------------- |
| Button, menu item, link          | Verb + noun, no article        | 1–3 words         | Save changes, Duplicate invoice  |
| Label, heading, tab, column      | Noun phrase                    | 1–4 words         | Share links, Favorites           |
| Toast                            | Noun + past participle         | 2–3 words         | Run saved, Library deleted       |
| Status                           | State word                     | 1–2 words         | Offline, Read-only               |
| Error or alert title             | What happened, specific        | 3–6 words         | Couldn't save run                |
| Error, notice or dialog body     | Full sentences                 | 1–2 sentences     | Check the connection and try again. |
| Empty-state title                | What's missing                 | 2–5 words         | No filaments yet                 |
| Help under a field or heading    | One sentence                   | Under ~14 words   | Use a dot for decimals, as in 0.45. |

## Rules

1. **Lead with the noun or verb that matters.** "Export a zip to keep your
   work", not "To keep your work, you can export a zip".
2. **Buttons are verbs, labels are nouns.** No articles in controls: "Add
   printer", not "Add a printer". Name the action, never "OK", "Yes" or
   "Submit" when a verb fits: "Delete", "Leave", "Save changes". Cancel is
   always "Cancel".
3. **Keep pronouns out of controls and states.** "Favorites", not "Your
   favorites". "Library deleted", not "You deleted the library". Use "you"
   in a sentence only when it names who acts or who's affected. Never
   "we", "I" or "my" for the app: "Couldn't load runs", not "We're having
   trouble loading your runs".
4. **No niceties or noise.** No "please", "sorry", "oops", "uh-oh",
   "successfully", "just", "simply", "easy", "great", exclamation marks,
   emoji or jokes.
5. **Errors say what happened and what to do.** The title names the
   failure. The body gives the fix, or the next best step. No blame ("You
   entered an invalid…"), no "Error:", "Failed to", "invalid" or raw codes
   unless the person can act on the code. If the cause is unknown, don't
   guess: "Couldn't save run. Try again."
6. **Confirmations ask with the verb and the object.** "Delete “Shop”?",
   not "Are you sure?". The body states the consequence once, the buttons
   repeat the verb: Delete / Cancel. Don't confirm common actions that can
   be undone.
7. **Say the state, don't narrate it.** "Read-only", not "Someone shared
   this with you". "Offline", not "It looks like you've lost your
   connection".
8. **No mechanism, no justifying.** Say what the person gets or must do,
   not how the system works or why. State a consequence plainly, without
   hedging around it. How and why go in help or behind a toggle.
9. **No edge cases up front.** Cover the common case. Exceptions go where
   they happen: an error, or a notice on the affected item.
10. **One idea per sentence.** No semicolons, colon chains or
    parentheticals in body text.
11. **Same thing, same word.** Pick one term per object and action and
    use it everywhere. Feedback uses the trigger's verb: "Transfer issue"
    leads to "Issue transferred".
12. **A button that needs more from the person ends in "…".** A
    confirmation or a form: "Delete account…", "Edit…". One that acts at
    once, or only navigates, has none: "Save", "Log in". Use the one
    character. Placeholders don't take one.
13. **Sentence case, numerals, no end period on fragments.** Buttons,
    labels, headings and toasts have no period. Full sentences in bodies
    and help do.
14. **Apple platforms follow the HIG where it differs.** Title case for
    button titles, menu items and fragment alert titles. "New Note" has no
    "…" and "Settings…" has one.
15. **Cut, then cut again.** Remove every word that doesn't change what
    the reader does next.

**Don't cut meaning.** Short must still be true: keep who is affected, what
can't be undone and what to do. "You left the team" is wrong when an owner
removed them.

## Where longer text goes

| Need                    | Put it                                         |
| ----------------------- | ---------------------------------------------- |
| What a control does     | Its label; a tooltip if the label can't say it |
| Why, or how it works    | A "How this works" toggle, or the docs         |
| What happens on failure | The error, beside the failed thing             |
| A one-off warning       | A notice on the affected item                  |
| Reference material      | A dialog or the docs                           |

## Checking copy

For each string:

- Is it longer than its surface allows (table above)?
- Does it break rules 2–4 (articles, pronouns, niceties)?
- Does a sentence explain the system, narrate, or hedge? Cut or move it.
- Does a button open a form or confirmation? It ends in "…".
- Is it still true in every case the code allows?

## References

- `references/examples.md`: before and after rewrites, by pattern.
- `references/patterns.md`: templates for errors, confirmations, empty
  states, toasts, notices and limits.
- `references/sources.md`: the guides behind these rules, with URLs.

## Extending

Put a new topic in `references/<topic>.md` and list it under References
with one line on when to load it. Keep the rules above short and general.
