# Patterns

Templates for text that comes up in every app. Fill the brackets; drop what
doesn't apply.

## Errors

Title: `Couldn't [verb] [object]`. Body: `[What to do].`

- "Couldn't save run" / "Try again."
- "Couldn't load libraries" / "Check the connection and try again."
- "Run not found" / button "Back to runs"

Give the cause only when it helps the person act: "Couldn't upload photo.
Files must be under 10 MB." Show an error code only if support or the
person can use it. Put the error next to the thing that failed.

Not: "Error", "Something went wrong", "Failed to…", "Oops", "Sorry",
"Please try again", "We're having trouble…".

## Validation

Say what's needed, beside the field, as an instruction: "Enter a name",
"Use a dot for decimals, as in 0.45", "Use at least 8 characters". Not
"Invalid input", "Field required" or "You forgot to…".

## Confirmations

Title: `[Verb] “[name]”?`. Body: what goes and what stays, with counts,
as one line or a short list. Buttons: the verb, and Cancel.

- "Delete “Shop”?" / "212 runs, for all 6 members of “Makerspace”. This
  can't be undone." / Delete · Cancel
- "Leave “Makerspace”?" / "3 libraries stay as copies that no longer
  update." / Leave · Cancel

Not "Are you sure?", "OK" or "Yes". The confirming button acts at once, so
it has no "…". The button that opened the dialog does: "Delete library…".
Skip the dialog for common actions that can be undone; offer Undo instead.

## Success

A toast of 2–3 words, noun then past participle: "Run saved", "Preset
copied", "3 filaments deleted". Add Undo for deletions. Skip the toast when
the change is visible on screen. Never "successfully".

## Empty states

Title `No [things] yet`, one button that makes the first one with the same
noun: "No filaments yet" / "Add filament…". The button opens a form, so it
ends in "…". Don't add a line saying what appears here. If the first entry
isn't obvious, show a sample row instead.

Filtered or searched to nothing: "No matching filaments" and a
"Clear filters" link, with no create button. Failed to load: it's an error,
not an empty state.

## Status and notices

State first, then the consequence or the action, if there is one:

- "Offline" / "Changes sync when you reconnect."
- "Read-only"
- "This browser can't save libraries. Export a zip to keep your work."

## Limits

`[Who] has reached its limit of [limit]. [How to make room].`

"Makerspace has reached its limit of 20 libraries. Delete one to add
another."

## Dimmed controls

A dimmed control can't run until the person changes something on the same
screen. A button that is busy with its own action is not one. It shows
progress, not a reason.

Dim only when that change exists and is plain to see. Otherwise leave the
control on and say what is needed when it is pressed, as an error beside
the thing. Never dim a form's submit button.

Each dimmed control says what turns it back on, about that control alone:
"Select two or more items.", "Unlock the layer to move it." Say what is
in the way first only when the instruction doesn't show it: "The pockets
are wider than the bin. Make the bin wider or the pockets narrower."

Where it goes:

- A control on its own row, such as a switch, a field or a single button:
  one help line beside it.
- One of a row of icon buttons, a toolbar or a rail: on the control, after
  its name. It shows when the control is pointed at, has the keyboard or
  is pressed, and it is read as the control's description. The control
  stays reachable by keyboard.
- A menu item: a line under the item.

Not: a paragraph that collects the reasons of several controls, one
sentence repeated for two controls, a reason that doesn't say which
control it is about, several lines about a command nobody reached for.

## Toggles for detail

Name what's inside: "What's shared", "How this works", "Options". Not
"Learn more", "Details" or "Click here".
