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
targeted. The owner then chose to add the list below (2026-12-08, option b).

## List 2: the README's older copy of the working rules

Both files load into every Kiro session, but GitHub Copilot reads only
`.github/copilot-instructions.md` by itself. So where the two state the same rule, **the
instructions keep it and the README's copy goes**. A rule only the README has either moves into
the instructions (one line each, marked "add") or stays in the README.

Sizes from the README at `b134cf0` (15,537 characters).

| # | README section | Chars | Overlaps | Conflicts with the newer rules | Proposal |
|---|---|---|---|---|---|
| D1 | Units of Work (Specs) | 499 | the README's own "Workflow model", and instructions item 0 | -- | delete |
| D2 | Quick Context for New Sessions | 793 | instructions "Quick Start" | -- | delete; task 3 writes the one reading order into the instructions' Quick Start, which absorbs the README's newer step ("read the state block at the top of `tasks.md`"). **Add** to the Quick Start: "run `Rscript dev/check-spec.R` with each chunk when the spec suits it (what it checks: `dev/tooling.md`)" |
| D3 | Chunk Lifecycle | 479 | instructions items 5b, 5d | **yes**: you approve each chunk's design and review each chunk; the tiers say Tiers 0-2 stop once, at the PR, and only Tier 3 stops after each chunk | delete |
| D4 | Chunk Size Guidelines | 187 | instructions item 3 | mild: "1-3 functions per chunk"; the tiers size work by risk | delete |
| D5 | Communication Pattern | 363 | `.kiro/steering/communication.md`, the tier table's "Decisions" row | **yes**: a design approval per chunk | delete |
| D6 | Chunk Delivery Checklist | 1,688 | instructions items 2, 0e, 5d | **yes**: a walkthrough snippet for you every chunk; "then you push" (the agent pushes) | delete. **Add** to item 0e: "if the task changes the metadata schema, storage layout, governance refs, lineage, access control, roles, migration or decommissioning, update `dev/datom_pathways.md` or record 'no pathway impact'" (also README Maintenance rule 8, which stays) |
| D7 | QA Methods | 214 | instructions item 2 | -- | delete |
| D8 | Code Style for Debuggability | 293 | instructions "Coding Style" | **yes**: "avoid long pipe chains; use named variables" against "Tidyverse idioms: pipes" | delete (decision for the owner) |
| D9 | Branch Workflow | 583 | instructions items 0b, 0f | **yes**: "squash-merge or merge" (see D12) | delete |
| D10 | Git Commit Cadence | 750 | instructions item 3 | -- | delete. **Add** to item 3: "Message format: `{feature}: brief description`." |
| D11 | Spec Completion Procedure | 1,564 | instructions item 7 | **yes**: "Merge (squash or regular)" (see D12) | delete. **Add** to item 7 the two destinations it lacks: route changes to `dev/datom_pathways.md`, ecosystem learnings to `dev/daapr_architecture.md`. The legacy rule about `dev/phase_*.md` files goes to `dev/conventions-background.md`. `dev/history.md` points at item 7 instead |
| D12 | Branch roles and Workflow step 1 (stay) | -- | -- | "PR into `dev` (squash or merge is fine)"; this spec and #161 needed a merge commit because their commit ids are cited | keep, and say when a merge commit is required (decision for the owner) |

**Kept in the README**: the file table at the top, Workflow model, Documentation Hierarchy (adding
the `dev/engineering-notes.md` line the instructions' copy had), What Goes Where, Branching and
Releases, Current Development State, Maintenance Rules.

**Total**: about 7,400 characters leave the README (15,537 to about 8,100); about 450 are added to
the instructions.
