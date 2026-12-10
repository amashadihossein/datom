# datom Development Hub

This file is loaded into every session, so it holds only what every session needs. History and
reference material live in their own files and are read on demand:

| File | Holds | Read it when |
|---|---|---|
| `dev/history.md` | Completed specs and legacy phases: date, test count, what shipped | you need what an earlier spec did or why |
| `dev/backlog.md` | Deferred features, with the reasoning, and the backlog rules | starting or planning a spec; deferring something |
| `dev/releasing.md` | Release, hotfix, CRAN submission and acceptance steps; the `CRAN-SUBMISSION` record | preparing a release or a CRAN fix |
| `dev/tooling.md` | What `dev/check-spec.R`, `dev/e2e-cv1-identity.R` and `dev/dev-sandbox.R` do, and their limits | running or changing a dev script |

(These sections were moved out on 2026-12-08. An older doc or closed spec that cites "Completed
Phases", "Backlog", "Developer Tooling", "`CRAN-SUBMISSION`" or the release steps in this file
means the matching file above.)

## Workflow model (read first): spec = phase

A unit of multi-step work is a **Kiro spec** under `.kiro/specs/{feature}/`:
`requirements.md` (goal + acceptance), `design.md` (context, invariants, correctness
properties), `tasks.md` (the chunk breakdown + status). **The spec replaces the legacy
`dev/phase_{n}_{name}.md` phase doc.** Older docs and commit messages say "phase", "phase doc",
"Chunks table" or "Progress Log": read them as the spec, its `tasks.md` and the commit history.
**Specs persist -- never deleted.**

A "chunk" = one task (or a small related group) in `tasks.md` = one commit. Works the same in Kiro
(native specs) and Copilot (read/maintain the same `.kiro/specs/` files).

## Documentation Hierarchy

This folder contains all development documentation following a hierarchical chain:

```
.github/copilot-instructions.md     ← Entry point for AI/developers
         ↓
dev/README.md                       ← This file: navigation hub
         ↓
dev/datom_specification.md           ← Design spec (authoritative, evolves slowly)
dev/datom_pathways.md               ← Canonical route map across metadata/gov/storage/access
dev/daapr_architecture.md           ← Ecosystem context
dev/datomanager_scope.md             ← datomanager companion package scope (gov lifecycle + migration)
dev/datomanager_overview.md          ← datomanager access enforcement design (roles, grants, IAM; forward-looking)
         ↓
.kiro/specs/{feature}/              ← Active work: requirements.md, design.md, tasks.md
```

## Documentation Lifecycle

### Units of Work (Specs)

A unit of work is a **Kiro spec** under `.kiro/specs/{feature}/` (see Workflow model at top):

1. **Created** when starting a feature (requirements → design → tasks)
2. **Updated continuously** as development proceeds (task status in `tasks.md`)
3. **Completed** when all tasks are checked off and acceptance criteria met
4. **Persists**: the spec stays as durable documentation; additional durable learnings → spec/architecture docs and `dev/engineering-notes.md`

### What Goes Where

| Content Type | Location | Lifecycle |
|--------------|----------|-----------|
| Coding style, conventions | `.github/copilot-instructions.md` | Permanent |
| Architecture, API design | `dev/datom_specification.md` | Permanent, evolves |
| Canonical lookup/traversal routes | `dev/datom_pathways.md` | Permanent, evolves with schema/routing changes |
| Ecosystem context | `dev/daapr_architecture.md` | Permanent |
| Current work, tasks, decisions | `.kiro/specs/{feature}/` | Persists |
| Implementation gotchas discovered | `dev/engineering-notes.md` | Persists |
| Completed specs (date, tests, summary) | `dev/history.md` | Append at spec completion |
| Deferred features | `dev/backlog.md` | Until promoted or abandoned |
| Release and CRAN steps | `dev/releasing.md` | Permanent, evolves |

## Branching and Releases

Two long-lived branches. **`main` is never ahead of `dev`.**

### Branch roles

| Branch | What it is | What merges into it |
|--------|-----------|---------------------|
| `main` | Matches what is on CRAN. pkgdown deploys from it; `install_github()` installs from it. Changes only when a release is prepared or CRAN needs a fix. | PRs only: `dev` -> `main` (merge commit) for a release, or a hotfix branch when `dev` is ahead (see Hotfix in `dev/releasing.md`). |
| `dev` | Permanent. The latest work, for beta testing. Every change goes through it. Not protected. | Feature, spec and release-prep branches, by PR (squash or merge). And `main` itself: fast-forwarded to `main` after every release, `main` merged in after a hotfix made while `dev` was ahead. |
| `issue-{N}-*` / `spec/*` / release-prep | Short-lived working branches. | Branch off `dev`, PR into `dev`, delete after merge. Sole exception: the hotfix made while `dev` is ahead branches off `main` (see Hotfix in `dev/releasing.md`). |

**`main` is protected and takes only PRs**, enforced for admins, with `ubuntu-latest (release)` and
`pkgdown` as required status checks (strict). So nothing is ever committed directly on `main`; even a
hotfix goes through a short-lived branch and a PR.

### Workflow

1. **General development.** Branch off `dev`, PR into `dev` (squash or merge is fine), repeat.

Releases, hotfixes, CRAN submission and acceptance (steps 2-5), the branch constraints, and the
`CRAN-SUBMISSION` rules and record are in `dev/releasing.md`. Two rules from there worth knowing
in any session: **submit to CRAN only from the primary `datom` clone, never a worktree**, and
**ask the maintainer before each `devtools::check_win_devel()` upload**.

---

## Current Development State

### Active Specs

Units of work are **Kiro specs** under `.kiro/specs/{feature}/` (see Workflow model at top).


| Spec | Branch | Status |
|---|---|---|
| `modular-cleanup` | `spec/modular-cleanup` | Requirements, design and task list approved 2026-12-08; task 1 (layering test, move check) done 2026-12-08; next: task 2. Previously: `s3-credential-function` completed 2026-12-07 (in `dev/history.md`), merged into `dev` 2026-12-08 ([#161](https://github.com/amashadihossein/datom/pull/161)). |

In the sibling repo `datom-py` (the Python reader, #129 part 2): 0.1.0 is on PyPI (released
2026-10-20), with S3 as a preview. Its spec `s3-reader` still has three hardening tasks open
(pickling, guard probes, CI on the newest botocore). Its specs live in
`datom-py/.kiro/specs/`; see "Working beside datom-py" in `.github/copilot-instructions.md`.

Completed specs, newest first, are in `dev/history.md`; their full requirements, design and task
records stay on disk under `.kiro/specs/`.

**If you are picking datom up cold**, the shortest route into the newest surface is
`vignette("citable-sets")` for what a set is and how to build one, then
`dev/datom_specification.md` ("Set Identity = data_sha", "Set Operations") for the contract, then the
set route cards in `dev/datom_pathways.md` (writing a set, resolving its members, syncing it against
its sources).

### Drafts (queued, not active)

| Draft | Doc | Captured | Notes |
|-------|-----|----------|-------|
| datomanager Phase 19: gov_migrate_data() | [draft_managed_migration.md](draft_managed_migration.md) | 2026-05-02 | Governed migration verb. Requires gov; atomic copy + `ref.json` switch + `migration_history.json` record; cross-backend s3<->local. datom Phase 22 (storage extension API) shipped 2026-06-10 -- the six `datom_storage_*` / `datom_repo_*` exports are the stable platform surface Phase 19 calls into. datomanager package scaffold is the remaining prerequisite. See draft for Phase 19 spec and acceptance criteria. |

## Quick Context for New Sessions

When starting a new development session:

1. Check the **Active Specs** table above
2. Open the active spec under `.kiro/specs/{feature}/` (requirements, design, tasks)
3. **Read the state block at the top of `tasks.md`** -- an active spec carries its branch, its PR
   target, the current test count, the next task, and anything still open with the owner there. Then
   find the next unchecked task.
4. Continue from where we left off

If a spec touches `R/`, read `dev/engineering-notes.md` before editing. If it has a
`check-spec.R`-able structure, run `Rscript dev/check-spec.R` as part of each chunk (step 3a of the
Chunk Delivery Checklist; what it checks and cannot check: `dev/tooling.md`). Before starting a
new spec, review `dev/backlog.md`.

---

## Collaborative Development Workflow

Within each spec, we work in **chunks** — small, testable units of work (each chunk = one task, or a small related group, in `tasks.md`).

### Chunk Lifecycle

```
1. DESIGN    → Propose scope, functions, acceptance criteria
                 ↓
              User approves or adjusts
                 ↓
2. DEVELOP   → Implement code + tests
                 ↓
              User reviews, runs tests, QA
                 ↓
3. FEEDBACK  → User confirms or requests changes
                 ↓
              Iterate until approved
                 ↓
4. COMPLETE  → Mark chunk done, pick next chunk
```

### Chunk Size Guidelines

- **1-3 functions** per chunk (testable in one session)
- **Clear boundary** — chunk should work independently
- **User can QA** — real tests they can run

### Communication Pattern

At each stage, I will:

| Stage | I Provide | You Provide |
|-------|-----------|-------------|
| DESIGN | Proposed functions, signatures, tests | Approval or adjustments |
| DEVELOP | Implementation + test file + debug snippet | Run tests, step through, try it out |
| FEEDBACK | Respond to issues | Confirm done or request changes |

### Chunk Delivery Checklist

After each chunk is implemented, I deliver **five things in order**:

1. **Write tests** — full test coverage for the chunk's functions
2. **Run tests** — execute and fix until all pass (green suite)
3. **Minimalist walkthrough snippet** — a clean, self-contained R snippet for you to paste into the console and step through interactively (use `debugonce()` to drop into any function)
3a. **Run `Rscript dev/check-spec.R`** — alongside reporting the test count. Structural
   consistency of the spec itself: dangling references, orphaned criteria, tasks with no acceptance
   clause, code citations pointing outside the file, and retired wording surviving as a live
   instruction. It is a gate (exit 1 on failure), and it is not a substitute for reading.
4. **Update the spec as part of the same commit** — every chunk, no exceptions:
   - Check off the completed task(s) in `tasks.md`
   - If the chunk changes metadata schema, storage layout, governance refs, lineage, access control, role resolution, migration, or decommissioning, update `dev/datom_pathways.md` or explicitly record "no pathway impact"
   Also update the `dev/README.md` Active Specs table status line. `tasks.md` + commit history are the audit trail; if they're not updated, the chunk isn't done.
5. **Commit after walkthrough** — once you've kicked the tires and confirmed it works, I commit (code + `tasks.md` status together) with a concise message, then you push

> **`tasks.md` is the at-a-glance dashboard.** Task checkboxes show status at a glance; a fresh session reads `tasks.md` first to find the next unchecked task. Commit history is the detailed audit trail.

### QA Methods

- **Run tests**: `devtools::test(filter = "chunk_name")`
- **Debug walkthrough**: Step through with breakpoints or `browser()`
- **Try interactively**: Playground snippets provided with each chunk

### Code Style for Debuggability

To support step-through debugging:

- **Meaningful intermediates**: Avoid long pipe chains; use named variables
- **Small functions**: Each does one thing, easy to step into
- **Playground snippets**: Each chunk includes copy-paste code to try interactively

### Branch Workflow

Every spec gets its own feature branch:

1. **Create branch**: `git checkout -b spec/{feature} dev` (from `dev`)
2. **Develop on branch**: All commits for the spec go here
3. **PR when complete**: Open a pull request into `dev` (releases reach `main` separately; see "Branching and Releases")
4. **Merge + delete**: Squash-merge or merge, then delete the branch

The spec is created/edited *on the branch* (not on `dev` or `main`). Specs persist after merge — the
Spec Completion Procedure does **not** delete them (this replaces the old phase-doc deletion).

### Git Commit Cadence

Within chunks (on the spec branch):

- **Commit frequently**: After each logical unit (function + test, fix, etc.)
- **Push at milestones**: Task complete, spec complete, or good stopping point
- **Message format**: `{feature}: brief description` (optionally reference the task)

Example:
```bash
# Start the spec branch (off dev)
git checkout -b spec/store-relocate dev

# Within the first task
git add R/remotes.R tests/testthat/test-remotes.R
git commit -m "store-relocate: datom_remotes_s3 constructor + validation"

# More work...
git commit -m "store-relocate: .datom_install_remotes + env var bridge"

# Spec complete — PR into dev
git push -u origin spec/store-relocate
# Open PR into dev, merge, delete branch
```

## Maintenance Rules

1. **Keep `tasks.md` current** as you work (status, decisions, blockers)
2. **Split large specs** when scope exceeds a few sessions
3. **Never let the spec go stale** — if context changes, update requirements/design immediately
4. **Specs persist** — do not delete them on completion (they are durable documentation)
5. **Update this README** when spec status changes
6. **Capture deferrals immediately** — when you skip something, add it to `dev/backlog.md`
7. **Review the backlog** (`dev/backlog.md`) before starting each spec
8. **Keep pathway map current** — schema/routing changes must update `dev/datom_pathways.md` or record "no pathway impact"
9. **Keep this file lean** — it is loaded into every session. Anything a session needs only
   sometimes (history, reference tables, long rationale) goes in one of the on-demand files listed
   at the top, with a pointer here

## Spec Completion Procedure (formerly Phase Completion)

When all of a spec's tasks are done, perform these steps **in order before starting the next spec**:

1. **Harvest persistent content** from the spec:
   - Design decisions that affect the overall API → migrate to `dev/datom_specification.md`
   - Canonical lookup/traversal route changes → migrate to `dev/datom_pathways.md`
   - Coding patterns/conventions discovered → migrate to `.github/copilot-instructions.md`
   - Ecosystem learnings → migrate to `dev/daapr_architecture.md`
   - Deferred items → add to `dev/backlog.md`

2. **Record completion**:
   - Add a row at the top of the Completed Specs table in `dev/history.md` (date, test count,
     summary, link to the spec)
   - Update the Active Specs table in this README
   - Update `dev/backlog.md` if needed

3. **Specs persist — do NOT delete them.** (Replaces the old "delete the phase doc" step.)
   The spec under `.kiro/specs/{feature}/` is durable documentation: mark its tasks complete
   and leave it in place. Harvest only *additional* durable learnings into the permanent docs
   per step 1.

4. **PR + merge + delete branch**:
   - Open a PR from the spec branch (`spec/{feature}`; legacy `phase/{n}-{name}`) into `dev`
   - Merge (squash or regular)
   - Delete the feature branch (remote and local)

**Rule**: Kiro specs persist as durable documentation — do not delete them. (Legacy
`dev/phase_*.md` files, if any are ever created, still must not survive past completion —
migrate their content and remove them.)
