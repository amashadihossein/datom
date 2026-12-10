# Cut list: `.github/copilot-instructions.md` (task 2, R1.2)

**Status**: draft, for the owner's review. Nothing has been edited.

Each row is a passage that moves out, unchanged, to `dev/conventions-background.md` under the heading
given. The rule it explains stays, and ends with the pointer shown. Sizes are measured by
`research/measure-cuts.R` at `b134cf0` (the file is 36,323 characters).

**Rule for choosing** (decision 6): a dated story, a justification longer than about two sentences,
or a long example moves. Every rule, table and "Don't" stays.

| # | Section | Passage (first words) | Kind | Chars | Background heading | Pointer left behind |
|---|---|---|---|---|---|---|
| C1 | Project Overview | "(amended Phase 18, 2026-05-02; supersedes the Phase-16 lock ...)" | history | 91 | Governance on demand | none needed |
| C2 | Documentation Hierarchy | the hierarchy diagram | duplicate of `dev/README.md`'s diagram, also always loaded | 578 | (deleted, not moved: the README keeps it) | "The full map is in `dev/README.md`." |
| C3 | Working beside datom-py | "Added 2026-10-17." | history | 18 | (dropped date; the background file lists dates per section) | none |
| C4 | Schema Evolution | "Added 2026-08-23, from the datom-sets spec. The goal ..." | history | 192 | Schema evolution: where it came from | none; the goal sentence stays |
| C5 | Schema Evolution | "A new build can always read old files, because ..." | reasoning | 388 | Why forward compatibility is a writer-side problem | (Background: "Why forward compatibility is a writer-side problem".) |
| C6 | Schema Evolution | "An older **reader** never asks for a key ..." | reasoning | 307 | Reader and writer guarantees | (Background: "Reader and writer guarantees".) |
| C7 | The four rules, 1 | "Accepted deliberately: writes are infrequent ..." | reasoning | 154 | Why additive-only forces a writer upgrade | (Background: same heading.) |
| C8 | The four rules, 3 | "This is the only mechanism that helps builds ..." | reasoning | 232 | Why dual-write, and its danger | (Background: same heading.) |
| C9 | Stamped always | "Incrementing on an additive change refuses ..." | reasoning | 194 | Why increment only on a break | (Background: same heading.) |
| C10 | Stamped always, per-file response | "-- a frozen number cannot distinguish ..." | reasoning | 134 | Why the manifest's number is not frozen | (Background: same heading.) |
| C11 | The writer refusals | "Evidence-based, so no configuration ..." | reasoning | 251 | Why the vocabulary check is primary | (Background: same heading.) |
| C12 | The writer refusals | "A build that forgets a name meets ..." | reasoning | 185 | Why the vocabulary list is append-only | (Background: same heading.) |
| C13 | The writer refusals | "A newer build's vocabulary is a superset ..." | reasoning | 182 | Why no directional logic | (Background: same heading.) |
| C14 | The writer refusals | "Aborting mid-pipeline leaves ..." | reasoning | 105 | (short; stays) | -- |
| C15 | Pitfalls | the HTML comment "Deliberately not counted ..." | history | 197 | Why the pitfalls heading has no count | none |
| C16 | Pitfalls, allowlist | "Hashing everything-except-a-list means ..." | reasoning | 337 | Why identity hashing uses an allowlist | (Background: same heading.) |
| C17 | Pitfalls, classify when written | "Classifying a name ahead of the code ..." | reasoning | 452 | Why classify a field only when it is written | (Background: same heading.) |
| C18 | Pitfalls, never destroy a field | "The reason is information loss ..." | reasoning | 289 | Why unknown fields are preserved | (Background: same heading.) |
| C19 | Pitfalls, silent repair | "A recovery nobody is told about ..." | reasoning | 131 | (short; stays) | -- |
| C20 | Commands that change state | "Added by #155 (spec `interrupted-commands`)." | history | 44 | Re-runs finish the job: where it came from | none |
| C21 | Operational Discipline, tiers | "Added 2026-10-16, after issue #131 ... the wrong price for a bug fix." | history | 327 | Why rigor matches risk | (Background: same heading.) |
| C22 | Operational Discipline, workflow model | "Translate legacy wording as you read: ..." | duplicate of `dev/README.md`'s "Workflow model", also always loaded | 287 | (deleted, not moved: the README keeps it) | "Old terms (phase, chunk): see `dev/README.md`, Workflow model." |
| C23 | Item 2a | "This is a convention rather than an anecdote ..." | history | 157 | Why guards are probed | (Background: same heading.) |
| C24 | Item 7a | "That is not hypothetical: one spec satisfied ..." | history | 177 | Why NEWS never cites dev/ or .kiro/ | (Background: same heading.) |
| C25 | Item 7a | "The datom-sets release block went from 7,700 words ..." | example | 210 | The NEWS slimming precedent | (Background: same heading.) |

**Total moved or deleted**: about 5,400 characters of 36,323 (15%), C14 and C19 staying. The
pointers add back roughly 600, so the file would end near 31,000 characters, not the half the brief
targeted. See the question to the owner in chat.
