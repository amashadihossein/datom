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
properties), `tasks.md` (the state block, then the chunk breakdown + status), and, from
`modular-cleanup` on, `reviews.md` (review rounds). Read a spec in parts, in the order the Quick
Start of `.github/copilot-instructions.md` gives. **The spec replaces the legacy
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
dev/engineering-notes.md            ← Index of the gotcha notes in dev/notes/ (read before editing R/)
dev/conventions-background.md       ← Why the conventions are as they are (on demand)
         ↓
.kiro/specs/{feature}/              ← Active work: requirements.md, design.md, tasks.md, reviews.md
```

## Documentation Lifecycle

### What Goes Where

| Content Type | Location | Lifecycle |
|--------------|----------|-----------|
| Coding style, conventions, working rules | `.github/copilot-instructions.md` | Permanent |
| Why those rules exist, and their history | `dev/conventions-background.md` | Permanent, evolves |
| Architecture, API design | `dev/datom_specification.md` | Permanent, evolves |
| Canonical lookup/traversal routes | `dev/datom_pathways.md` | Permanent, evolves with schema/routing changes |
| Ecosystem context | `dev/daapr_architecture.md` | Permanent |
| Current work, tasks, decisions | `.kiro/specs/{feature}/` | Persists |
| Implementation gotchas discovered | `dev/notes/` by kind, listed in the index `dev/engineering-notes.md` | Persists |
| Completed specs (date, tests, summary) | `dev/history.md` | Append at spec completion |
| Deferred features | `dev/backlog.md` | Until promoted or abandoned |
| Release and CRAN steps | `dev/releasing.md` | Permanent, evolves |

## Branching and Releases

Two long-lived branches. **`main` is never ahead of `dev`.**

### Branch roles

| Branch | What it is | What merges into it |
|--------|-----------|---------------------|
| `main` | Matches what is on CRAN. pkgdown deploys from it; `install_github()` installs from it. Changes only when a release is prepared or CRAN needs a fix. | PRs only: `dev` -> `main` (merge commit) for a release, or a hotfix branch when `dev` is ahead (see Hotfix in `dev/releasing.md`). |
| `dev` | Permanent. The latest work, for beta testing. Every change goes through it. Not protected. | Feature, spec and release-prep branches, by PR (squash or merge; a merge commit when the branch's commit ids are cited elsewhere). And `main` itself: fast-forwarded to `main` after every release, `main` merged in after a hotfix made while `dev` was ahead. |
| `issue-{N}-*` / `spec/*` / release-prep | Short-lived working branches. | Branch off `dev`, PR into `dev`, delete after merge. Sole exception: the hotfix made while `dev` is ahead branches off `main` (see Hotfix in `dev/releasing.md`). |

**`main` is protected and takes only PRs**, enforced for admins, with `ubuntu-latest (release)` and
`pkgdown` as required status checks (strict). So nothing is ever committed directly on `main`; even a
hotfix goes through a short-lived branch and a PR.

### Workflow

1. **General development.** Branch off `dev`, PR into `dev`, repeat. Squash or merge, but a merge
   commit when the branch's commit ids are cited elsewhere (a spec's `tasks.md`,
   `.git-blame-ignore-revs`). The working rules for a session (quick start, tiers, commits, spec
   completion) are in `.github/copilot-instructions.md`.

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
| `modular-cleanup` | `spec/modular-cleanup` | Requirements, design and task list approved 2026-12-08; tasks 1-4 done (62 functions moved in 13 commits, no wrong-way call left); task 5 (notes split by kind) done; next: task 6 (the map). Previously: `s3-credential-function` completed 2026-12-07 (in `dev/history.md`), merged into `dev` 2026-12-08 ([#161](https://github.com/amashadihossein/datom/pull/161)). |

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

## Maintenance Rules

1. **Keep `tasks.md` current** as you work (status, decisions, blockers)
2. **Split large specs** when scope exceeds a few sessions
3. **Never let the spec go stale** — if context changes, update requirements/design immediately
4. **Specs persist** — do not delete them on completion (they are durable documentation)
5. **Update this README** when spec status changes
6. **Capture deferrals immediately** — when you skip something, add it to `dev/backlog.md`
7. **Review the backlog** (`dev/backlog.md`) before starting each spec
8. **Keep the code map current** -- after moving functions or adding an `R/` file, run `Rscript dev/map.R` (it rewrites `dev/map.md`; a new file also needs its line in `tests/testthat/layering/blocks.txt`)
9. **Keep pathway map current** — schema/routing changes must update `dev/datom_pathways.md` or record "no pathway impact"
10. **Keep this file lean** — it is loaded into every session. Anything a session needs only
   sometimes (history, reference tables, long rationale) goes in one of the on-demand files listed
   at the top, with a pointer here
