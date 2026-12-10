# Copilot Instructions for datom

## Quick Start for New Sessions

1. **Check active work**: Open `dev/README.md` → see the "Active Specs" table.
2. **Load context, in parts, not whole files** (a spec can run to 100k tokens). In the active spec
   under `.kiro/specs/{feature}/`, read in this order:
   1. the state block at the top of `tasks.md` -- its branch, PR target, current test count, next
      task, and anything still open with the owner;
   2. the current task (the next unchecked one);
   3. the design's invariants and correctness properties, always, whether or not the task cites
      them: they are the must-never rules, and a task that forgets to cite one is how one breaks;
   4. the requirement and design sections the task cites, found by searching for their IDs or
      headings.
   Read more when the task needs it. Review rounds are in the spec's `reviews.md`; read them only
   when a task or the owner points there.
3. **Find your place**: the next unchecked task in `tasks.md` is where to resume. When the spec
   suits it, run `Rscript dev/check-spec.R` with each chunk (what it checks and cannot:
   `dev/tooling.md`).
4. **Continue work**: As you complete each task, check it off in `tasks.md` in the **same commit** as its code, and update the `dev/README.md` Active Specs status line. See "Workflow model — spec = phase" under Operational Discipline.

**How to talk to the owner** (chat, checkpoints, design discussions): follow
`.kiro/steering/communication.md` -- above all, one point at a time rather than long numbered reports.

## Project Overview

datom is an R package for version-controlled data management. It stores tabular data in S3 with git-tracked metadata, enabling reproducibility for clinical/scientific workflows.

**Compatibility posture**: datom is `lifecycle: experimental` (0.1.0 under/after CRAN review, no reverse dependencies). The distinction that governs a change is failure mode, not compatibility: breaking a behavior loudly (user upgrades, gets a clear error, fixes their code) is acceptable at this stage; silently degrading or disabling an integrity/verification check is not acceptable at any stage. Don't default to "rename/delete freely" reasoning — check whether a change can be made to fail loudly instead of silently before treating it as a free rename.

**Core concept**: Tables abstracted as code in git; actual data in cloud storage (parquet format).

**Git + GitHub for the data repo are mandatory, always; the governance layer is optional and on-demand.** Every datom project requires a data git repo with a remote (today: GitHub) and a storage backend for parquet bytes. The governance layer -- portfolio register, dispatch routing, managed migration -- is adopted on-demand via `datom_attach_gov()`, typically when graduating to object storage or migrating data. Once attached, gov cannot be detached; `project.yaml`'s `storage.governance` block, once populated, is permanent. The companion governance package (`datomanager`) will eventually own the gov surface; the `# GOV_SEAM:` boundary already marks the lift-out. See `dev/datomanager_scope.md` for full scope. There is still no "local-only / no-remote" mode for the data repo: a `data_repo_url` is required. Single-user no-GitHub demos are explicitly rejected scope.

## Documentation Hierarchy

The map of the dev docs is in `dev/README.md`, "Documentation Hierarchy".

**Navigation rules**:
- Start here for conventions → go to `dev/README.md` for current work
- Before designing a new lookup/traversal path, check `dev/datom_pathways.md` for an existing canonical route
- Units of work are Kiro specs under `.kiro/specs/{feature}/` (requirements → design → tasks); they persist as durable documentation
- Keep `tasks.md` status current as you work; durable learnings migrate to the spec docs / `dev/engineering-notes.md`

## Working beside datom-py (one workspace, two repos)

The Python reader, `amashadihossein/datom-py`, is a sibling clone (`../datom-py`)
opened in the same editor workspace, so its code is in view when it helps. The two repos stay
separate:

- **A change touches one repo.** Work that needs both is two issues and two PRs: the R change merges
  into `dev` first, then datom-py bumps the R commit it pins. Never edit one repo as part of the
  other's task.
- **The pin is the only link.** datom-py's tests fetch the shared reader cases
  (`tests/testthat/fixtures/reader-cases/`) from one pinned commit of this repo. They never read this
  checkout, so a branch switch here cannot break them.
- **Each repo keeps its own rules.** This file and `.kiro/steering/` govern `datom/`;
  `datom-py/.kiro/steering/conventions.md` governs `datom-py/`. Branches, PRs and issues belong to the
  repo whose files change. Check which repo a git command runs in before running it.
- **R datom is the reference.** A read behaviour changes here first, with a new reader case; datom-py
  follows. A committed case is never edited (see the cases README).

## Architecture Context

datom is the foundational layer that other packages build on:
- **datom** → versioned table storage (this package)
- **a product layer** (new package, name open, #141) → building and reproducing data products
- **datomanager** (planned, #140) → governance, managed migration, org policy

daapr and its packages (dpbuild, dpdeploy, dpi) are a separate, pins-based world: untouched, run in
parallel, no migration path to datom. Do not describe them as datom's future callers.

See `dev/datom_specification.md` for full spec. `dev/daapr_architecture.md` records the earlier
vision of moving daapr onto datom, which is superseded.

## Coding Style

### Principles
- **Flat over nested**: Early returns, guard clauses
- **Tidyverse idioms**: pipes, purrr, dplyr
- **Small functions**: Single responsibility, composable
- **Clear naming**: `datom_` prefix for exports, `.datom_` for internals

### Patterns to Follow
```r
# Early validation, flat flow
datom_write <- function(conn, data, name, metadata = NULL) {
  if (!inherits(conn, "datom_conn")) stop("Invalid connection")

  if (!is.data.frame(data)) stop("data must be a data frame
")
  
  sha <- .datom_compute_sha(data)
  # ... flat logic continues
}

# Functional over loops -- but lapply(), not purrr, over anything that can
# reach storage (see "Don'ts")
purrr::map_chr(rows, "name")

# Glue for strings
cli::cli_alert_success("Wrote {name} ({sha})")
```

### Packages to Use
- `fs::` for filesystem
- `glue::glue()` for strings
- `cli::` for user messages
- `purrr::` for iteration that cannot reach storage; `lapply()` / `vapply()` for iteration that can (see "Don'ts")
- `arrow::` for parquet I/O
- `digest::` for SHA computation
- `yaml::` for config files

### Naming Conventions
| Type | Convention | Example |
|------|------------|---------|
| Exported functions | `datom_verb` | `datom_read`, `datom_write`, `datom_init` |
| Internal functions | `.datom_verb` | `.datom_compute_sha`, `.datom_storage_upload` |
| S3 methods | `verb.class` | `print.datom_conn` |
| Store constructors | `datom_store_{backend}` | `datom_store_s3`, `datom_store_local`, `datom_store` (composite) |
| Store predicates | `is_datom_store_{type}` | `is_datom_store`, `is_datom_store_s3`, `is_datom_store_local` |
| Storage dispatch | `.datom_storage_verb` | `.datom_storage_upload`, `.datom_storage_read_json` |
| S3 backend | `.datom_s3_verb` | `.datom_s3_upload`, `.datom_s3_read_json` |
| Local backend | `.datom_local_verb` | `.datom_local_upload`, `.datom_local_read_json` |
| Config files | snake_case.yaml/json | `project.yaml`, `dispatch.json` |

## Key Files

- `dev/datom_specification.md` — Full technical specification
- `dev/datom_pathways.md` — Quick route map for canonical lookups and traversals
- `dev/daapr_architecture.md` — Ecosystem context
- `R/store.R` — Store constructors (`datom_store_s3`, `datom_store_local`, `datom_store`), validation, GitHub repo creation
- `R/utils-storage.R` — Storage abstraction dispatch (`.datom_storage_*()` → `.datom_s3_*()` or `.datom_local_*()`)
- `R/utils-local.R` — Local filesystem backend (`.datom_local_*()` functions via `fs::`)
- `R/ref.R` — Data location reference (`ref.json` create/resolve)
- `R/` — Source code (organized by domain)
- `tests/testthat/` — Tests mirror R/ structure

## User Types

1. **Data developers**: git + S3 access, create/update data
2. **Data readers**: S3 only, consume versioned data

Auto-detected via `github_pat` on the `datom_store()` object.

## Secret Handling Principle

datom receives secrets explicitly at runtime; it never discovers, persists, or treats secrets as project state. Users may source secret values from `keyring`, standard environment variables, CI secret stores, or other mechanisms, but those values must enter datom through store constructors such as `datom_store()` and `datom_store_s3()`. Environment variables are a caller-side convenience, not datom's internal credential contract.

- Never write PATs, access keys, secret keys, or session tokens to `project.yaml`, metadata JSON, manifests, `ref.json`, `dispatch.json`, git remotes, logs, or printed objects.
- Runtime objects may carry secrets only in memory and must mask them in `print()` methods.
- Downstream helpers (e.g. git credential helpers) must use the explicit value passed from `conn` / `store`. **No env-var fallback inside datom** -- if no explicit value is available, the helper returns NULL / unauthenticated. Callers who rely on env vars must read them themselves and pass the value to the store constructor.

## Schema Evolution and Forward Compatibility

The goal this serves: **code that worked once keeps working.** A pinned analysis should not stop
reading a repo because someone else upgraded datom. (Background for this section, by heading:
`dev/conventions-background.md`, "Schema evolution".)

**Forward compatibility is a writer-side problem.** Nothing can be retrofitted into a build already
installed, so a "converter for old readers" is not buildable. (Background: "Why forward
compatibility is a writer-side problem".)

**Reader compatibility and writer compatibility are separate guarantees.** Only the reader one
survives an addition; datom **refuses** an older writer outright (see "The writer refusals" below).
Do not reason from "additive changes are free" without saying free *for whom*. (Background: "Reader
and writer guarantees".)

### The four rules, in decreasing order of what they buy

1. **Additive only, by default.** Add fields; never rename, move, or remove one. This keeps **readers**
   working, which is the guarantee that can be kept. It does **not** keep older writers working -- a
   release that adds any field to a datom-owned document forces a fleet-wide writer upgrade, cosmetic
   additions included. Accepted deliberately. (Background: "Why additive-only forces a writer
   upgrade".)
2. **A field's name and meaning are fixed forever.** Never repurpose. Renaming is the loud version
   of the same violation.
3. **If a break is genuinely unavoidable, dual-write** the old shape alongside the new for a
   declared window. The danger is a **stale** legacy copy, not a leftover one. (Background: "Why
   dual-write, and its danger".) So: repo-level policy rather than a per-call
   argument, removal as a verb that deletes the copies in the same operation, and the sunset
   recorded inside the legacy file.
4. **`schema_version` is the alarm, not the mechanism.** It exists for when rules 1-3 could not be
   followed. Leaning on it means the guarantee is already gone.

### Stamped always, incremented only on a break

Two separate decisions, routinely confused:

- **Stamp** every manifest and every per-artifact metadata document. It costs nothing (the field is
  in the identity exclusion set, so a stamped file mints no version) and any build can then say what
  shape it holds.
- **Increment** only when a change would break a reader. Breaking: renaming a field or moving it to
  a different parent, removing one, changing what one means or its type, restructuring a container.
  **Not** breaking: adding a field.

The call is made at design time, alongside model-escalation flags -- not at implementation time.
(Background: "Why increment only on a break".)

**Classify by effect on a reader, not by the shape of the edit.** A content-bearing addition is
reader-safe and writer-breaking: the number must not move, and the writer-side stop comes from the
vocabulary check instead.

**Per-file response.** The number moves for both documents on a break and always describes the shape
the file actually has. What differs is the reader's response, because only one file is rebuildable:
a too-new **manifest** makes a reader warn and rebuild; a too-new **per-artifact metadata** document
makes a reader refuse. Writers refuse in both cases. Do not "simplify" this by freezing the manifest's
number. (Background: "Why the manifest's number is not frozen".)

### The writer refusals

Two mechanisms, **complementary, neither sufficient alone.** Document them together or you oversell
whichever you name.

| Change | Caught by |
|---|---|
| field added | **vocabulary check** -- the number does not move |
| field renamed | vocabulary check, and the number too |
| field removed | **the number** -- the old name is still in an append-only vocabulary, so nothing looks unrecognised |
| type or meaning change | **the number** -- no new name appears |
| container restructured | **the number** -- no new name appears |
| policy block for a non-format reason | **the writer floor** only |

**The vocabulary check**: before writing, a build inspects the top-level keys of each datom-owned
document and refuses if it meets one it cannot classify -- neither in its identity list nor on its
documented excluded list. `custom` is opaque and classified as a whole. It is the primary mechanism
because **it cannot be forgotten**. (Background: "Why the vocabulary check is primary".)

**The vocabulary list is append-only, and this is the discipline the rest depends on.** Never stop
recognising a name that has ever existed, including names you no longer write; retire by marking, never
by deleting. (Background: "Why the vocabulary list is append-only".)

**Do not add directional logic to it.** (Background: "Why no directional logic".)

**All write-side refusals bind from 0.2.0 forward only.** 0.1.0 to 0.1.2 have no schema check, no
vocabulary check and no floor read, and none can be added to a released build. When describing these refusals,
separate the population that can be stopped from the one that cannot -- "an older build writing into a
newer repo" hides that distinction.

**A refusal must leave no partial state.** Every forward-compatibility check runs before any hashing,
any local file write, and any commit. Aborting mid-pipeline leaves a half-finished write, which is
worse than the disagreement being prevented.

`schema_version` is the **contract**; `datom_version` is **provenance**. One schema version spans
many releases, so the schema-to-release mapping must be published in the docs -- it is not inferable
from either field, and it is the only question a refusal message raises.

### Which files may break, and which may never

| File | May break? | Why |
|---|---|---|
| `.metadata/manifest.json` | **yes**, with a hatch | **Derived.** Every fact in it also lives in per-artifact metadata or the storage listing, so a build that cannot read it can rebuild one. |
| `{name}/.metadata/metadata.json` | **never** | **Source of truth.** Nothing can rebuild it, and a legacy-shaped copy hashes differently from the recorded version -- change detection recomputes identity from the stored file, so dual-write there helps old readers by making older writers mint a version on every run. |

For per-artifact metadata the four rules are **absolute**: additive only, forever.

### Pitfalls worth knowing before you touch either file

- **Identity hashing must select fields by allowlist, never by exclusion.** Whenever you add a field
  to a metadata builder, classify it -- in the hash list or on the documented excluded list -- and
  there is a test that fails if you do not. (Background: "Why identity hashing uses an
  allowlist".)
- **Classify a field WHEN you start writing it, never earlier.** If you must classify early, say why
  at the site and add the name to the exception list in the classification test, which is what
  forces the decision into the open. (Background: "Why classify a field only when it is
  written".)
- **A field added to any datom-owned document is never destroyed by a build that does not understand
  it.** Preserve unrecognised top-level keys rather than rebuilding the document from scratch, at
  **four** levels: per-artifact metadata, manifest entries, manifest top level, and version-history
  entries. (Background: "Why unknown fields are preserved".)
- **A silent repair is a silent degradation.** If a read path recovers from an unreadable document
  -- by rebuilding a derived file, for instance -- it must say so and point at the upgrade. A
  recovery nobody is told about becomes a permanent invisible fallback, which is the failure the
  schema check exists to remove.

## Commands that change state: a re-run finishes the job

- Order: the data file first (never overwriting a stored one), then the clone's
  files, commit, push, then metadata and manifest to storage. A version exists once
  GitHub has it; it is published once its metadata and manifest are in storage.
  Every publish pushes first, so storage never names a version GitHub lacks.
- No state of its own: a command works out how far an earlier run got from git and
  storage, never from a separate record.
- Unfinished work found before its commit is reset; found after it, finished. A
  write does this only for what it is writing; another artifact's unfinished work
  stops it with a message naming `datom_validate(fix = TRUE)`, which does it for all.
- Act only when certain: a check that is unsure stops the command with a way out.
- Every step is safe to repeat, and every refusal check runs before the first step.
- Each such command has a test that breaks it at each step, re-runs it, and checks
  what a reader sees.
- datom's own files (an artifact's `metadata.json`, `version_history.json` and
  `set.json`, and `.datom/manifest.json`) are written only by datom commands. A hand
  edit is not supported: a write of that artifact, or `datom_validate(fix = TRUE)`,
  treats it as an unfinished write and resets it; any other write stops on it.

## Engineering Notes (gotchas & pitfalls)

Implementation gotchas, edge cases, and hard-won pitfalls live in **`dev/notes/`**, one file per
kind: `rules.md` (any R code), `testing.md`, `docs.md`, `identity.md` (hashing), and one per block
of `R/` that has notes. **`dev/engineering-notes.md` is the index**: every note, and the file it is
in. **Read the index and the notes for what you are editing before editing `R/`.** In Kiro, a
steering rule loads each file when matching files are open; elsewhere, open them by hand. When you
discover a new gotcha, add it to the file for what it is about, with a line in the index (not
here).

## Don'ts

- No nested if-else chains
- No for loops (use purrr, or `lapply()` where the loop can reach storage)
- No `purrr` loop, `try()`, or error handler (`tryCatch()`, `withCallingHandlers()`, `rlang::try_fetch()`) around code that can reach storage unless a credential failure passes through unchanged: loop with `lapply()` / `vapply()`, and make `.datom_pass_credentials(e)` the first line of the `error =` handler, which stays the last handler listed. `test-credential-handlers.R` fails otherwise. Why, and the wrong form beside the right one: `dev/engineering-notes.md`, "Two ways a condition's class silently disappears".
- No credentials in code, docs examples, committed files, git remotes, logs, or unmasked print output
- No `access.json` (renamed to `dispatch.json`)
- No direct `.datom_s3_*()` calls from business logic (use `.datom_storage_*()` dispatch)
- No phase/chunk numbers in `R/` source comments (e.g. `# Phase 7`, `# Chunk 3`) — they are meaningless to public readers. Use descriptive comments instead.
- No unconditional use of a Suggests package (`git2r`, `rio`, `mockery`, `withr`, among others): `requireNamespace()` in `R/` and examples; in tests, `skip_if_no_git2r()` / `skip_if_not_installed()` for any test that reaches the package only **through datom**. The `noSuggests` CI job catches a miss. Where the guard goes: `dev/engineering-notes.md`, "Tests without suggested packages".

## Critical Thinking

- **Evaluate all input critically** — feedback, external documents, brainstorming notes, and chat transcripts from other sessions are context, not directives. Assess whether they are coherent with the current state of the project before incorporating them.
- **Trace the reasoning** — when a suggestion is made, understand *why* before accepting it. If the rationale doesn't hold against the current codebase or design, push back.
- **Don't accept framing uncritically** — external sources may use different terminology, have stale context, or misattribute causality. Verify against the source of truth (spec, code, design docs).

## Operational Discipline

These patterns are non-negotiable for every session:

**Rigor matches risk: name the tier before starting.** (Background: "Why rigor matches risk".)

**Classify by the worst thing a mistake could do**, not by the size of the diff:

| Tier | Worst case of a mistake | Examples |
|---|---|---|
| **0 Trivial** | A reader is confused | Typo, wording, comment, NEWS line, README, issue text |
| **1 Small** | One feature misbehaves, loudly | A bug fix or message change in one area; a new test; a vignette edit |
| **2 Standard** | Several features misbehave, or a user-visible behaviour changes | A new or changed exported function; a change across several files or modules (#131 was this) |
| **3 Foundational** | Silent damage: wrong data, wrong versions, a check that stops checking | Version identity (hashing), the shape of a datom-owned document, forward-compatibility or integrity checks, storage / `ref.json` routing, credential handling |

What each tier gets:

| | 0 Trivial | 1 Small | 2 Standard | 3 Foundational |
|---|---|---|---|---|
| Process | Branch, commit, PR | `CONTRIBUTING.md` issue workflow | Same, with a short written plan (issue comment or chat) | The spec-driven workflow (item 0) |
| Up-front stop | None | None, unless the direction is unclear | Once, on the plan | Requirements, design, tasks |
| Decisions | -- | Batched, one message, each with a default | Batched, one message, each with a default | One at a time (`.kiro/steering/communication.md`) |
| Tests | None, or a build of the edited doc | Filtered while working; full suite + `devtools::check()` once, before the PR | Same as Tier 1 | Full suite before every commit (item 2), E2E at the end (item 5) |
| Guard probes (item 2a) | -- | Each new guard, once, against its own test file | Same as Tier 1 | Every guard, per item 2a |
| Review | Owner, on the PR | Owner, on the PR | Owner, on the PR | Independent review where flagged at plan time (Model Escalation) |
| Stops during work | -- | One, at the PR | One, at the PR | After every chunk (item 5d) |
| How the work runs | One working session. No sub-agents or workflow runs; no report files. Commit messages and the PR are the record | Same | Same | May use separate agents for independent review; the spec is the record |

**Escalate as soon as the evidence changes.** If a Tier 1 or 2 change turns out to touch anything
in Tier 3's row, or grows past about five commits, stop, say which tier it now is and why, and ask
before continuing. De-escalating works the same way.

**Workflow model — spec = phase.** A unit of multi-step work is a **Kiro spec** under
`.kiro/specs/{feature}/`. Its `requirements.md` + `design.md` + `tasks.md` replace the legacy
`dev/phase_{n}_{name}.md` phase doc. All branch, chunk, checkpoint, test, and review
discipline below applies to spec-driven work **unchanged**. Old terms (phase, chunk): see
`dev/README.md`, "Workflow model". **Specs persist — they are NOT deleted
on completion**. This works identically
in Kiro (native specs) and Copilot (read/maintain the same `.kiro/specs/` files).

0a. **Issue resolution workflow**: Every code change starts as a GitHub issue.
   Follow the canonical seven-step workflow in `CONTRIBUTING.md` →
   "Issue resolution workflow". That document is the single source of truth;
   do not duplicate or paraphrase it here.

0. **Follow the dev process for Tier 3 work**: Any Tier 3 task (see "Rigor matches risk" above), and any task the owner asks to run as a spec, **must** follow the spec-driven workflow. Tiers 0-2 follow `CONTRIBUTING.md` instead, even when they span several commits:
   a. Read `dev/README.md` and relevant dev docs (spec, architecture) to understand current state.
   b. Create a feature branch off `dev`: `git checkout -b spec/{feature} dev`.
   c. The plan lives in the spec under `.kiro/specs/{feature}/`: `requirements.md` (goal +
      acceptance criteria), `design.md` (context, design, invariants, correctness
      properties), `tasks.md` (the state block at the top, then the chunk breakdown + status),
      `reviews.md` (review rounds: each finding, whether it was verified, the outcome, and where
      the outcome differs from the review; never in `tasks.md`). If the spec does not yet exist,
      create it (requirements → design → tasks) — do NOT create a `dev/phase_*.md`. Flag any
      tasks that warrant model escalation (see Model Escalation below) at plan time, not
      mid-task. **Cite code by function name** (`.datom_check_schema_version()` in
      `R/utils-validate.R`), not by line number: every edit above a cited line moves it, and
      `dev/check-spec.R` can follow a name but not a line. (Background: "Line-number
      citations in a spec rot".)
   d. Register the spec as active in the `dev/README.md` Active Specs table.
   e. Work through tasks in order (1 task / small related group = 1 chunk = 1 commit).
      Updating status is part of completing each task: mark the task done in `tasks.md` in the
      **same commit** as its code, and update the `dev/README.md` Active Specs status line.
      The spec's `design.md` already holds the "read first" context, invariants, and
      correctness properties; add task-specific notes there when a task spans multiple files
      or carries strict must-never rules. If the task changes the metadata schema, storage
      layout, governance refs, lineage, access control, roles, migration or decommissioning,
      update `dev/datom_pathways.md` or record "no pathway impact".
   f. Complete the Spec Completion Procedure (item 7) when done. PR into `dev`, merge, delete branch.
      (`dev` -> `main` happens only at release time; see `dev/README.md` "Branching and Releases".)
   Never jump straight to coding on multi-step work. The spec is the plan AND the audit trail.
1. **Read before writing**: At the start of each chunk, read the relevant source functions AND their callers before editing. Trace the full call chain — don't edit based on the spec's task description alone.
2. **Full test suite before every commit (Tier 3)**: Run `devtools::test()` (unfiltered) and verify the total count. Report the count in every commit message. If the count drops, something was lost. **Tiers 1-2**: filtered runs (`devtools::test(filter = ...)`) while working, then the unfiltered suite once before the PR; report the count and its delta against `dev` in the PR description and the last commit, and explain any drop.
2a. **A guard's test must fail when that guard ALONE is removed.** Delete the condition, run the suite, and watch. A test that stays green under the deletion is testing a different guarantee than its name claims -- so a green suite is evidence only for the guards whose tests have been watched going red. Where a behaviour is protected by more than one condition, each condition needs a case that isolates it; one break that reddens both proves neither. (Background: "Why guards are probed".) **Do not restate the catalogue here** -- the four instances, the canonical case, and the procedure (run a control; a probe that reddens nothing is ambiguous rather than a pass; a crude probe is not evidence) live in `dev/engineering-notes.md` under "A test can observe a layer that cannot distinguish the two behaviours" and "Probing a guard". Read those before writing a test for a guard whose failure mode you cannot state. **Cost control**: probe a guard once, against its own test file rather than the full suite, and record the result in the commit message; nobody re-runs a recorded probe.
3. **One logical change per commit**: Message format: `{feature}: brief description`. Don't bundle unrelated fixes. Squash related incremental commits before pushing if they tell a cleaner story as one. Scope chunks so this is the natural outcome — if a chunk's scope feels ambiguous before you start, that's a signal to split it.
4. **Simplicity over cleverness**: If a change doesn't alter behavior, don't add it. When in doubt, do less. Actively resist complexity that exists only for marginally better UX or edge-case coverage.
5. **E2E after spec completion**: Unit tests are necessary but not sufficient. Before marking a spec complete, run real end-to-end workflows via `dev/dev-sandbox.R` to catch integration bugs.
5a. **Long text in CLI calls — always use a temp file, first try** (Background: "Long commit messages".): For `gh issue create --body`, `gh pr create --body`, `git commit -F`, or any CLI call that takes multi-line text: write the text to a temp file with `create_file` first, then pass `--body-file /tmp/filename.md` or `git commit -F /tmp/msg.md`. Never attempt the inline heredoc (`<< 'EOF'`) or `--body "..."` form first — shell quoting and terminal emulation always mangle them and risk duplicate side effects (e.g. duplicate issues). For short single-line messages (< 80 chars), inline `--message` / `-m` is fine.
5b. **Check in before implementing**: When the user asks a question (clarifying, exploratory, or directional), answer the question first. Do not implement anything until the user has confirmed the direction. The signal that implementation is wanted is explicit: "go ahead", "do it", "yes", or equivalent — not merely absence of objection.
5d. **Mandatory chunk checkpoint (Tier 3)**: Tiers 0-2 stop once, at the PR, instead. After completing and committing a chunk, STOP. Post a one-paragraph summary of what shipped and any decisions made, then ask: "Ready to proceed to Chunk N: [name]?" Do not start the next chunk until the user replies with an explicit go-ahead. This applies even if the next chunk seems obvious or low-risk. Completing a chunk is not permission to start the next one.
5e. **Approval signals are explicit, not contextual**: The following are NOT approval to proceed: silence, a question about the work just done, a comment about model behavior, a request to "queue" a model switch, or any message that does not directly address the next action. Explicit approval looks like: "go ahead", "yes", "do it", "proceed", "continue", or equivalent affirmatives directed at the next step.
5c. **Before retrying any remote-mutating action, verify remote state first**: Before a second attempt at `gh issue create`, `git push`, `gh pr create`, etc., run a read-only check (`gh issue list`, `git log --remotes`, `gh pr list`) to confirm whether the first attempt already succeeded. Acting on stale local evidence is how duplicates happen.
7. **Spec completion is mandatory**: When all tasks are done, harvest durable learnings (API/design → `dev/datom_specification.md`; lookup/traversal routes → `dev/datom_pathways.md`; gotchas/pitfalls → `dev/engineering-notes.md`; conventions → these instructions; ecosystem → `dev/daapr_architecture.md`; deferrals → `dev/backlog.md`), add a row at the top of `dev/history.md` (date, test count, summary, link to the spec), update the `dev/README.md` Active Specs table, and commit. **Specs persist — do NOT delete them** (this replaces the old "delete the phase doc" rule). Then PR into `dev` + merge + delete the branch (remote and local). Squash or merge, but **a merge commit when the branch's commit ids are cited elsewhere** (a spec's `tasks.md`, `.git-blame-ignore-revs`): a squash or rebase leaves those ids pointing at nothing on `dev`. Do NOT start the next spec until this is done.
7a. **`NEWS.md` states what changed, whether it breaks, and what to do — reasoning goes elsewhere.** One or two lines per change, with the upgrade-critical items first, because a reader who stops after two items must have hit the two that can cost them data or discovery. Detail belongs in roxygen (per-verb behaviour, refusals, return shape) or a vignette (cross-cutting narrative), and NEWS points at it: `?verb`, `vignette("name")`. **Never cite `dev/` or `.kiro/` from NEWS, a vignette, or roxygen** — both are `.Rbuildignore`d, so from an installed package those paths do not exist. (Background: "Why NEWS never cites dev/ or .kiro/".) **Do not delete an explanation that has nowhere to go** — verbose beats lost, so move the destination first and cut second. (Background: "The NEWS slimming precedent", which names the record format to reuse.)

## Model Escalation

Most chunks are routine and suited to a default working model. A few narrow moments are high-leverage enough to justify invoking a more capable model:

- **Design spot-check** before committing to a large or cross-cutting chunk.
- **Purity audit** after a refactor that touched many files, to catch drift the chunk-level review missed.
- **Test coverage review** before spec completion, to sanity-check that unit + E2E coverage actually exercises the new behavior.

When you recognize one of these moments, surface a brief recommendation and STOP. Do not proceed until the user responds. Example: "The final chunk touched 6 files across 3 modules. Consider escalating to a more capable model for a purity audit before the Spec Completion Procedure -- want to do that, or proceed as-is?"

A user message that says "queue a model switch" or "switch for chunk N" means: stop work, note the escalation request, and wait. It is NOT approval to continue on the current model.

Flagging escalation moments is mandatory at spec planning time (item 0c above). If a chunk was flagged at planning, the escalation reminder must appear in the chunk checkpoint message (rule 5d) whether or not you judge it necessary by the time you get there.
