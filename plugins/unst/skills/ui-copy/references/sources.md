# Sources

Product-writing guides and shipped UI behind the rules, read December 2026.
Load this when a rule is questioned or needs extending.

| Source | What it sets |
| ------ | ------------ |
| Apple HIG, Writing: https://developer.apple.com/design/human-interface-guidelines/writing | Verbs on buttons ("Send", not "Let's do it!"); possessives sparingly ("Favorites", not "Your Favorites"); no "we" ("Unable to load content"); no "oops"; errors say how to fix |
| Apple HIG, Menus: https://developer.apple.com/design/human-interface-guidelines/menus#Labels | "…" on menu items that need more input; title case on Apple platforms |
| Apple HIG, Alerts: https://developer.apple.com/design/human-interface-guidelines/alerts | Titles describe the situation, at most two lines; body only if it adds value; 1–2 word button titles; no "OK" unless informational; "Cancel" always; title case on Apple platforms |
| Material 3, UX writing: https://m3.material.io/foundations/content-design/style-guide/ux-writing-best-practices | Sentence case everywhere; scannable; state consequences neutrally |
| Material 3, Word choice: https://m3.material.io/foundations/content-design/style-guide/word-choice | Avoid "we"/"I" for the product; don't mix "my" and "your"; drop the pronoun where possible |
| Material 3, Dialogs: https://m3.material.io/components/dialogs/guidelines | A specific title question, not "Are you sure?" |
| Microsoft, Top 10 tips: https://learn.microsoft.com/en-us/style-guide/top-10-tips-style-voice | Shorter is better; cut "you can"; start with a verb; sentence case; no end period on titles |
| Microsoft, Windows writing style: https://learn.microsoft.com/en-us/windows/apps/design/style/writing-style | Buttons a couple of words at most; no padding introductions; no period on buttons and labels |
| Microsoft, Error messages: https://learn.microsoft.com/en-us/windows/win32/uxguide/mess-error | Problem, cause, solution; brief; no blame; no "please"/"sorry" for ordinary errors; avoid "failed to", "invalid", "fatal"; no "OK" on errors |
| Atlassian, Error messages: https://atlassian.design/foundations/content/designing-messages/error-messages | Titles 3–4 words; body 1–2 sentences; don't invent a cause; 1–2 word imperative CTA; no "please"/"sorry" |
| Shopify, Voice and tone: https://shopify.dev/docs/apps/design/content/voice-and-tone | Everyday UI stays out of the way; "Product saved", not "You successfully added a product"; no "Congrats!"; no scary words ("invalid", "fatal"); no codes |
| Shopify, Grammar and mechanics: https://shopify.dev/docs/apps/design/content/grammar-and-mechanics | Sentence case ("Create purchase order"); menu actions verb + noun ("Rename", "Duplicate"); headings without periods; articles only in conversational areas like empty states; contractions |
| GitHub Primer, Content: https://primer.style/guides/content | Imperative verb labels ("Save preferences"); no "Sorry"/"Oops"; no humor; no exclamation marks; no semicolons; no "just" or "easy"; "Enter a name", not "Field required"; feedback uses the trigger's terms ("Issue transfer in progress") |
| GitHub Primer, Empty states: https://primer.style/product/ui-patterns/empty-states/ | Title states the purpose; brief secondary text; error states summarize and point to a fix |
| GitHub Primer, Messaging: https://primer.style/product/ui-patterns/notification-messaging/ | Skip success messages the UI already shows; place messages near the action |
| GitHub Primer, Links and buttons: https://primer.style/accessibility/design-guidance/links-and-buttons/ | Disable a button only when an obvious, immediate action turns it back on; say why beside it; keep it focusable (`aria-disabled`) so its state is announced; never disable a form's submit button |
| GitHub Primer, Tooltip accessibility: https://primer.style/product/components/tooltip/accessibility/ | No tooltip on a control that can't take the keyboard; one that must have a tooltip uses `aria-disabled` and stays focusable |
| Atlassian, Button usage: https://atlassian.design/components/button/usage | Avoid disabling buttons, above all in forms: keep them pressable and explain with validation and errors |
| Stripe Apps, Empty state: https://docs.stripe.com/stripe-apps/patterns/empty-state | "No customers" with "Add customer", not "Get started"; filtered-empty copy with "Clear filters"; descriptions under 14 words |
| Stripe Apps, Communicating state: https://docs.stripe.com/stripe-apps/patterns/communicating-state | Toasts fewer than four words and at most 30 characters ("Changes saved") |
| Stripe Dashboard: https://docs.stripe.com/refunds, https://docs.stripe.com/invoicing/dashboard | Shipped labels: "Refund payment", "Cancel refund", "Duplicate invoice", "Add one-time item", "Review invoice" |
| Linear: https://linear.app/docs/delete-archive-issues, https://linear.app/docs/creating-issues | Shipped labels: "Delete issue", "Make recurring…", "Show description history" |

Where the guides differ: Microsoft's Windows guide and Primer allow a
friendly, conversational voice, and Atlassian prefers "we" over "you" in
errors. This guide takes the terser line shared by Apple, Material,
Shopify's everyday-task guidance and Stripe's shipped UI: no "we", and no
pronoun where none is needed.

On dimmed controls, Primer asks for the reason as text beside the control.
This guide does that where there is room for one line, and puts the
reason on the control itself in a row of icon buttons, where a line each
doesn't fit. That is only allowed, by Primer's tooltip page too, when the
dimmed control still takes the keyboard.
