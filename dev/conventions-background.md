# Conventions: background

The reasons and history behind rules in `.github/copilot-instructions.md`, moved here so the
always-loaded file holds the rules themselves. Each rule there points at its heading here. Not
loaded by any steering rule; read a section when its rule is in question. The text of each
section is as it stood in the instructions before the move (modular-cleanup task 2), so a
section can begin mid-sentence.

## Where sections came from

- Governance on demand: "(amended Phase 18, 2026-05-02; supersedes the Phase-16 lock that required gov from day one)".
- Working beside datom-py: added 2026-10-17.
- Schema Evolution and Forward Compatibility: added 2026-08-23, from the datom-sets spec.
- Commands that change state: a re-run finishes the job: "Added by #155 (spec `interrupted-commands`)."
- Rigor matches risk: added 2026-10-16, after #131.

## Schema evolution

Where the rules in `dev/schema-evolution.md` came from (until 2026-12 a section of the instructions).

Added 2026-08-23, from the datom-sets spec. The goal this serves: **code that worked once keeps
working.** A pinned analysis should not stop reading a repo because someone else upgraded datom.

## Why forward compatibility is a writer-side problem

**Forward compatibility is a writer-side problem.** A new build can always read old files, because
it knows both shapes. An old build can only read new files if the writer left it something it
already understands. Nothing can be retrofitted into a package that is already installed and locked
in an `renv.lock`, so a "converter for old readers" is not buildable -- the converter would have to
ship inside the build that predates the change.

## Reader and writer guarantees

**Reader compatibility and writer compatibility are separate guarantees.** Only the reader one
survives an addition. An older **reader** never asks for a key it does not know, so an added field is
invisible to it. An older **writer** recomputes identity before writing, so any added field makes it
disagree with the recorded version -- which is why datom **refuses** such a writer outright (see "The
writer refusals" below). Do not reason from "additive changes are free" without saying free *for
whom*.

## Why additive-only forces a writer upgrade

Accepted deliberately: writes are infrequent and done by few people, and a
   false refusal costs one person an install while a miss costs corrupted data.

## Why dual-write, and its danger

This is the only mechanism that helps builds **already released**, because it
   asks nothing of them. The danger is a **stale** legacy copy, not a leftover one -- an old reader
   consuming an out-of-date file looks like it worked.

## Why increment only on a break

Incrementing on an additive change refuses a reader that could have read the file perfectly well.

## Why the manifest's number is not frozen

a frozen number cannot distinguish a truncated manifest from a future-shaped one, since both
present with the expected key missing.

## Why the vocabulary check is primary

Evidence-based, so no configuration and no network. `custom` is opaque and
classified as a whole. Chosen over a declared floor as the primary mechanism because **it cannot be
forgotten**: a floor protects a repo only if somebody remembers to raise it.

## Why the vocabulary list is append-only

A build that forgets a name meets an *older* file, fails to classify a key it should know,
and refuses it -- blocking the **upgrade** direction, the one direction that must always work.

## Why no directional logic

A newer build's vocabulary is a superset of every older one's,
so the check cannot fire on the upgrade path. A guard for that case would be dead code protecting an
unreachable state.

## Why the pitfalls heading has no count

<!-- Deliberately not counted in the heading. It read "Two pitfalls" while carrying three, which is
     the same restate-a-count defect these documents keep finding elsewhere. Derive the list. -->

## Why identity hashing uses an allowlist

Hashing
  everything-except-a-list means a build that has never heard of a field folds it into the hash and
  reports a change on content that did not move. An allowlist fails the **opposite** way, and it is
  the more dangerous way if untested: it silently *excludes* a new field, so identity quietly stops
  responding to real content.

## Why classify a field only when it is written

Classifying a name ahead of the code
  that produces it looks like tidy preparation and quietly costs the field its protection: the
  carry-forward rule below rescues only names a build cannot place, so a name that is already on a
  list is invisible to it. A document arriving from a newer datom with that field on it therefore
  loses it on rewrite -- silently, if the field is on the not-identity list, because no version moves
  to signal the loss.

## Why unknown fields are preserved

The reason is information loss, not version churn -- churn settles either way. Two of the
  four need no code, because those documents are read-edited-written rather than rebuilt; they are
  tested anyway, since a refactor to rebuilding removes the guarantee without failing anything else.

## Why rigor matches risk

Added 2026-10-16, after issue #131 (a fix
of a few hundred lines) took hours: every step ran as a separate review loop, the full suite and
the guard probes ran several times per commit, and work stopped for approval after every commit.
That is the right price for changing how datom hashes; it is the wrong price for a bug fix.

## Why guards are probed

This is a convention rather than an anecdote because it produced an instance in **four** separate tasks, two of them shipped and found afterwards by probing.

## Why NEWS never cites dev/ or .kiro/

That is not hypothetical: one spec satisfied its documentation requirement by writing to two files that do not ship, and nobody noticed until a user asked where the article was.

## The NEWS slimming precedent

The datom-sets release block went from 7,700 words to 1,500 this way; the mapping of every removed claim to its destination is in the `sets-release-readiness` spec's Task 4 record, which is the format to reuse.

## Legacy phase docs

From the README's old "Spec Completion Procedure".

**Rule**: Kiro specs persist as durable documentation — do not delete them. (Legacy
`dev/phase_*.md` files, if any are ever created, still must not survive past completion —
migrate their content and remove them.)


## Long commit messages

The evidence behind Operational Discipline item 5a (long text in CLI calls goes in a temp file).
Moved from `dev/engineering-notes.md` (modular-cleanup task 5).

**Long commit messages: `git commit -F <tempfile>`, never a multi-line `-m`.** This is not a
style preference, it silently corrupts history. Demonstrated at commit `1bef5bd`: a multi-line
`-m` passed through this shell collapsed the entire message into a **742-character subject
line with an empty body**. `git log --oneline` becomes unreadable and the reasoning is no
longer separable from the summary. Write the message to a temp file and `git commit -F` it,
then verify with `git log -1 --pretty=format:"%s"` -- a subject over ~72 chars means it
collapsed.

## Line-number citations in a spec rot

The evidence behind "Cite code by function name" (Operational Discipline item 0c). Moved from
`dev/engineering-notes.md` (modular-cleanup task 5).

### Line-number citations in a spec rot; cite by function name

Measured 2026-10-08, 18 days after the datom-sets spec closed: 207 of its 321 distinct `file:line`
citations sat in a file edited above the cited line, so most now point at the wrong code.
`dev/check-spec.R` could see only the 14 that happened to land on a blank line -- the rest land on
real-but-unrelated lines and pass. Fixing the 14 would have turned the check green over ~190 wrong
citations, and any later edit re-breaks them.

So: **cite code by function name** in specs (`.datom_check_schema_version()` in
`R/utils-validate.R`). A move within the file does not break it; a rename or removal does, and
check 4b of `dev/check-spec.R` sees that. A closed spec's line citations are kept as history
("this line, on that day") and reported as a note. Function names in `dev/check-spec.R`'s check 4b
are gated only in **ticked tasks of an open spec**: a requirement may name a function not yet
written, and a closed spec legitimately names functions later renamed.
