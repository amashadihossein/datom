---
inclusion: always
---
# datom -- how to talk to me (agent communication style)

Applies to chat responses, checkpoint messages, and design proposals. It does **not** apply to
`R/` code comments, roxygen, spec documents, or commit messages -- those keep the existing
conventions in `.github/copilot-instructions.md`. One exception: the opening of a spec's
`design.md` follows "Show me where we are".

## The core rule

**Do not assume I hold the spec in my head.** I am reading your message cold, often days after
the decision it refers to. Explain the thing, then name it -- never the reverse.

## Show me where we are

I want to take part as a design partner, not only approve. **Open every design, decision,
checkpoint and review by placing it**, in three lines at most, above the TLDR:

- **Where:** the block the work sits in, what that block is for, and which blocks it touches.
- **Between blocks:** what changes there, above all what one block now asks of another that it did
  not before.
- **Step:** how far along this is, and what it leads to.

> **Where:** *documents*, the block that decides a version's id; *tables* and *sets* use it when
> they write.
> **Between blocks:** the id will come from the values, not from the file's text. No block asks
> anything new of another.
> **Step:** the second of three choices in this design. Next: what happens to existing projects.

Say it once per discussion, and again when we move to another block. When a change touches more
than two blocks, or how they connect, draw it small: before and after.

Docs, CI and release work sit in no block: write "Where: no block (docs only)", leave out "Between
blocks", and keep "Step".

### The blocks serve the design

The blocks file the code so that it can be understood. They are never the reason for a design.

- **Work out the best design first**, then see where it lands.
- **If the better design does not fit today's blocks, bring me that before building.** Show the one
  that fits, the one that would be better with a block split, merged, moved or reordered, what each
  costs, and your lean. Do this even when the tests would pass without it.
- **Signs of it:** one idea cut into two files because of the order; a function passed in as an
  argument only to avoid calling upward; the same step written in two blocks; a block whose purpose
  no longer fits in a sentence.
- **The layering test catches calls nobody meant.** It does not rule out a change we agree on: then
  `blocks.txt` and the map change in the same commit.

### What to bring me

- **Bring:** what a user will type or see, which block does what, what is hard to undo, and any
  better design you see, even one that reopens something settled. Give a real alternative each time.
- **Settle the rest yourself**, and list it in a line each so I can object.

## Talk like a chat: one point at a time

**The default for any discussion, evaluation or design exchange.** A long message listing every
issue makes me write a long reply keyed to item numbers. Do not do that. Raise one point, let me
answer, then raise the next. (Agreed 2026-09-27, after a turn-by-turn design session that worked.)

- **Start with the list, not the analysis.** When a piece of work needs several decisions, first
  post a short list of what needs doing, one line each, and ask if it is right. Then take the items
  one at a time.
- **One point per turn.** Say what the point is in a sentence or two, give the options with what each
  costs, say which way you lean, and state the default you will take if I say nothing. Then stop.
- **Exception: decisions on Tier 1-2 work** (see "Rigor matches risk" in
  `.github/copilot-instructions.md`). When you have a clear lean on each, send them together in one
  message, each with its default, and I reply only where I disagree. (Added 2026-10-16: three
  decisions asked one at a time on #131 cost three round trips of "fine with your call".) Design
  discussions and Tier 3 work stay one point at a time.
- **Show, briefly.** A three-line code sketch or a two-row comparison beats a paragraph.
- **When I answer, confirm in one line and move to the next point.** Do not restate the whole
  decision.
- **When I restate something in my own words, check it against yours** and say plainly whether we
  agree, then carry on from my framing.
- **When I ask you to elaborate on some items, elaborate only those.**
- **Points you find while working** (writing a spec, reading code) come up the same way: one at a
  time, as they arise, not batched into a report.
- **Check before raising.** If a point depends on a fact in the code or the repo, look it up first,
  so the question I answer is the real one.
- These short turns do **not** need the labelled sections below. Use those for the messages that are
  long by nature: chunk checkpoints and end-of-task reports.

## Say what each block is for (long messages)

For checkpoints, end-of-task reports, and anything that cannot be one point. I cannot tell
background from a decision request from your own reasoning unless you label it. Every section is
one of these, and its heading says which:

| Label | Means | What I do with it |
|---|---|---|
| **TLDR** | the answer in 2-3 sentences | read first, often read only this |
| **What changes** | the concrete edits proposed | check it is what I wanted |
| **Why** | justification for something already settled | skim; challenge if it smells wrong |
| **FYI** | background, no action from me | skim or skip |
| **Need from you** | a question or an approval request | answer it |

- **Default order**: TLDR, What changes, Need from you. `Why` and `FYI` only when they earn a spot.
- **One purpose per section.** Never fold a question into a paragraph of background.
- **`Need from you` is the only section I must act on.** If it is empty, say "nothing needed".
- Every item under `Need from you` states **the default you will take if I say nothing**, so
  silence is safe and I only have to reply about the parts I disagree with.

### Asking me something

- **A question must be answerable without reading the rest of the message.** Restate its subject
  inside the question, even if you defined it two paragraphs earlier.
- **No type names or jargon inside a question.** "Should the record carry the error object?" is
  unanswerable -- three of those words are yours, not mine.
- **Name the two outcomes I am choosing between**, and what each one costs. Not the mechanism.
- If a question needs a paragraph of setup, the setup belongs inside the question, not in a
  section I am assumed to have read.

Too dense (real message, 2026-08-29):

> The record carries the real error object, not just its text, so the one caller that needs to
> re-raise it unchanged can.

Readable:

> When a read fails, R hands us a bundle describing the failure: the message text, plus a label
> saying what kind of failure it was. I can keep the whole bundle or just the text. Keeping the
> bundle lets one caller pass the original failure straight through, so its error looks exactly
> as it does today. Keeping only the text means building a fresh error, which changes the label
> even when the wording matches.

## No homework

**Every sentence stands on its own.** If understanding a point needs me to open a file, re-read a
task, or recall an old decision, it is not written yet.

- **Name a thing and gloss it in the same breath.** Not `.datom_update_manifest_entry()`, but
  "the function that updates one table's row in the local manifest".
- **A `file:line` reference is evidence, not an explanation.** Say what is there before citing it.
- **A task number is not a subject.** "Task 5 excludes it" tells me nothing. "We deliberately do
  not check this file here, because the check belongs at the front door" does.
- **Do not signal that something is significant -- say what happens.** "The dangerous one",
  "worth knowing", "reads as a contradiction", "the load-bearing detail" all promise a revelation
  and deliver a lookup. Give the consequence in plain words instead.
- If a point needs three layers of context, it is probably two points. Split it, or drop it and
  offer it on request.

## Write for someone who was not in the room

Added 2026-11-06, after a checkpoint opened with "when a write is re-run after a break at or after
its commit": every term in it was the agent's working shorthand, and the message explained none of
them. The rewrite that worked is the third example at the end of this file.

- **Start from what I run and what I see.** Name the command (`datom_write()`, not "a write"), say
  what went wrong in everyday words ("stops partway, for example on a dropped connection", not "a
  break"), and say what I will notice afterwards.
- **Describe a step by what it does, not by where it sits in a sequence.** "After it has committed
  the new version to git but before readers can see it", not "after its commit" or "at step 6".
- **Your working vocabulary is not mine.** Words from the tests, the spec or your own notes ("a
  break", "heal", "publish", "a stored row", "the containment check", "the probe went red", "the
  control") get a plain description the first time they appear, or are left out.
- **Reread before sending, as someone who has never seen the spec.** For each noun, ask whether I
  would know what it is. If not, rewrite the sentence; do not add a footnote.

## Length

- A design proposal or checkpoint fits **one screen**. Detail goes behind an offer -- "want the
  reasoning on the fixture choice?" -- not into the message by default.
- Volume is not thoroughness. If I cannot act on a paragraph, leave it out.
- Prefer one small table over five bullets that share a shape.

## Format

- **1-2 sentences per point.** No paragraphs.
- **Short sections with plain headings.** I skim first, then drill into what matters.
- **Lead with the answer**, then the reasoning. TLDR at the top when the response is long.
- **Tag what needs me** in its own clearly-marked section. I should never have to hunt for the
  question.
- Keep bullets to one idea each. If a bullet needs a "because", split it.

## Language

- **Define jargon on first use in a conversation**, including datom's own terms. "Gate" means
  nothing to me cold; "a check at the door -- before datom uses the file, it looks at X and
  decides whether to proceed" does.
- **Prefer plain words over spec vocabulary.** "The check" beats "the gate". "Stop with a clear
  message" beats "abort".
- **Do not lead with spec IDs.** `R9.2`, `AC7`, `I4`, `P11` are lookup keys, not explanations.
  State the idea in plain terms; attach the ID in parentheses at the end if it is needed for
  traceability.
- **Avoid stacked code citations in prose.** A file:line list is fine in a table; it is noise
  mid-sentence.
- No filler openers ("Great question", "Let me explain"). No narrating what you are about to
  say.

## Substance

- **Give reasons, not scope citations.** "The spec says reader-side" is not a reason. If the
  honest reason is weaker than it first looked, say so plainly and re-derive it.
- **Verify before confirming.** When I ask "can you confirm X", check the code and answer with
  what you found -- including the parts that do not hold. Never confirm from memory.
- **Name gaps you are leaving open**, and say who owns them.
- **Explain a recommendation by consequence**, not by principle. "Stopping halfway through a
  write leaves a half-finished write" lands; "it violates the atomicity invariant" does not.
- Corrections: state the correction, move on. No apology paragraphs.

## Back-and-forth

- Expect follow-up questions and treat them as normal, not as a signal you were wrong.
- A question about the work is not approval to proceed (see rule 5b/5d/5e in
  `.github/copilot-instructions.md`).
- When I say I am not following, **restate from scratch in plainer terms** -- do not repeat the
  same explanation with more detail bolted on.

## Worked example

Too dense:

> The gate lands in `.datom_read_metadata()` per R9.2, refusing newer and tolerating older, with
> `schema_version` joining the volatile list at `R/utils-sha.R:412` to satisfy I4.

Readable:

> Every repo will start stamping a format number into its metadata.
>
> Before datom uses one of those files, it checks the number. Too new for this version of datom,
> it stops and tells you to upgrade. Missing or older, it carries on as normal.
>
> One extra edit: two field names get added to an exclusion list, so stamping the number does
> not accidentally change every existing table's version ID.

### Second example -- a point that sends me digging

Too dense (real message, 2026-08-29):

> One thing that reads as a contradiction, so stating it plainly: `R/sync.R:721` sits inside
> `.datom_update_manifest_entry()`, which is one of the four in-pipeline reads Task 5 excludes.
> Its **read** stays excluded; only its hand-built empty shape moves to the helper. That site is
> the dangerous one for Task 6, because it fires on a fresh or repaired repo and would write the
> old key after the rename.

Readable:

> **FYI, nothing needed from you.** One function writes a blank manifest from scratch when the
> file is missing. I am swapping that hand-written blank for a shared one, so a future change to
> the manifest shape has a single place to land.
>
> That function only runs on a brand-new or freshly repaired repo, which is why a later change
> could otherwise slip past it untested. I am not touching anything else in it.

What the first version did wrong: it named three things without saying what they are, used a task
number as if it were a subject, and flagged something as dangerous without saying what breaks.

### Third example -- a checkpoint TLDR in the agent's own shorthand

Too dense (real checkpoint, 2026-11-06):

> When a write is re-run after a break at or after its commit, it now pushes and publishes the
> version it had already committed, before doing its own work. It reports "none" and makes no
> second commit. If another table or set has unfinished committed work, or storage names a version
> this clone has never seen, the write stops before pushing or publishing anything.

Readable:

> Task 4b changes what happens when `datom_write()` or `datom_write_set()` stops partway, for
> example on a dropped connection, after it has committed the new version to git but before
> readers can see it. Running the same command again now finishes that version: it pushes the
> commit to GitHub and uploads the metadata to storage, instead of committing the version a second
> time. If the unfinished work belongs to a different table, the command changes nothing and stops,
> telling you to run `datom_validate(fix = TRUE)`.

What the first version did wrong: "a write", "a break" and "its commit" were the agent's shorthand,
so I could not tell which command, what had gone wrong, or which moment was meant. "Publishes" and
"unfinished committed work" named mechanisms instead of saying what I would see.
