# datom Releasing: Release, Hotfix, CRAN Submission

> Moved out of `dev/README.md` on 2026-12-08 so the always-loaded hub stays small. Read it when preparing a release or a CRAN fix. The branch roles and day-to-day branching stay in `dev/README.md` ("Branching and Releases").

(Steps 2-5 below were numbered under "Workflow" in `dev/README.md`; step 1, general development, stays there.)

The README section these came from was called "Branching During CRAN Submission" until 2026-10-03;
older specs cite it by that name. The temporary-`dev` freeze model it used to describe was retired
after 0.2.0 shipped.

## Release workflow

2. **Release.**
   - Release-prep branch off `dev` (version bump, `NEWS.md`, `cran-comments.md`), PR into `dev`.
   - Pre-submission checks. `devtools::check_win_devel()` uploads the built source to
     win-builder.r-project.org and emails the maintainer: **ask the maintainer before each upload.**
     GitHub's Windows runners set `core.autocrlf=true` while CRAN's and win-builder's do not, so
     `R-CMD-check.yaml` pins `core.autocrlf false` on its Windows leg; before that pin, the 0.2.0
     win-builder run caught 3 test failures CI had hidden.
   - Also run the tests in a Latin-1 session, as CRAN runs them (`locale -a` gives the exact name):
     `LC_ALL=en_US.ISO8859-15 NOT_CRAN=false Rscript -e 'devtools::test()'`. No CI leg has such a
     session, and a test that expects a lone `e9` byte to be unreadable is wrong there.
   - PR `dev` -> `main`, merged with a **merge commit, not a squash**. A squash leaves `main` with a
     commit `dev` lacks, so the next `dev` -> `main` PR shows hundreds of already-merged commits as
     new.
   - **Close the gap at once.** After the merge, `main` is one merge commit ahead of `dev` with
     identical files. Fast-forward `dev` to it, so "`main` is never ahead of `dev`" holds literally:
     `git fetch origin && git push origin origin/main:dev` (done for 0.2.0 on 2026-10-03).
   - Submit from `main` (see "Submitting" below).

3. **Hotfix** (e.g. CRAN asks for a fix). A released version cannot be resubmitted, so a fix after
   acceptance needs a patch bump (the 0.1.2 precedent: test fixtures hardcoded
   `refs/heads/master`, [#106](https://github.com/amashadihossein/datom/issues/106),
   [#108](https://github.com/amashadihossein/datom/issues/108)).
   - **`dev` and `main` in sync:** branch off `dev`, fix, PR into `dev`, then PR `dev` -> `main`
     (merge commit), fast-forward `dev`, submit -- the same as a release.
   - **`dev` ahead of `main`:** branch off **`main`**, fix, PR into `main`, submit, then **merge
     `main` into `dev`** so `dev` is never behind (done after 0.1.2: `17a84ce`, "Merge branch 'main'
     into dev"). This is the one case where work branches off `main`.
   - **Interrupted mid-feature?** Commit the work in progress on its feature branch (push it if you
     like), or `git stash -u`, then `git switch main` in `datom`. The hotfix gets its own branch, so
     a second working folder is not needed -- and one breaks submitting (see "Why the primary
     clone" below). The 0.1.2 fix used `../datom-cran-fix` although `datom` had a clean tree at the
     time; no reason was recorded, and switching would have worked.

4. **Submitting.** **Only from the primary `datom` clone, never from a git worktree** (see "Why the
   primary clone" below). `devtools::submit_cran()` asks questions that cannot be answered under
   `Rscript`, so the maintainer runs it in an interactive R session.
   - In `datom`: `git switch main`; the tree must be clean and match `origin/main`.
   - Make sure no stale `CRAN-SUBMISSION` is lying in the folder from an earlier release (see the
     section below); `submit_cran()` overwrites it, but only if it gets as far as writing one.
   - `devtools::submit_cran()`, then click the confirmation link in CRAN's email.
   - Confirm the record: `read.dcf("CRAN-SUBMISSION")` must show the new version and `main`'s SHA
     (`git rev-parse main`). Add a row to the record table below.
   - `git switch dev`. The file is gitignored and `.Rbuildignore`d, so it stays in the folder across
     the switch until the release step consumes it.

5. **Acceptance.** In the same `datom` folder:
   - `git switch main`, then `usethis::use_github_release()`. It reads `CRAN-SUBMISSION`, creates the
     tag and GitHub release through the GitHub API at the recorded SHA with the `NEWS.md` section as
     notes, and deletes `CRAN-SUBMISSION`. It first runs `git push` of the current branch whenever
     local is not behind the remote; with `main` identical to `origin/main` that push has nothing to
     send, and it was not blocked by branch protection on 2026-10-03.
   - If `dev` is not already level with `main`, fast-forward it (`git push origin origin/main:dev`),
     then `git switch dev`.

**Why the primary clone.** `devtools::submit_cran()` (devtools 2.4.6) writes `CRAN-SUBMISSION` only
if `.git` is a **directory**: the writing step, `devtools:::flag_release()`, begins
`if (!uses_git(pkg$path)) return(invisible())`, and `uses_git()` is
`dir_exists(path(path, ".git"))`. In a worktree `.git` is a file, so the step exits silently -- no
record, and no "don't forget to tag this release" reminder either, since that message sits one line
above the write. The upload itself is unaffected. This happened for **both 0.1.2 and 0.2.0** (both
submitted from `../datom-cran-fix`), and both records were rewritten by hand. Other tools that
misbehave in a worktree are listed at the end of this file, "In a git worktree, `.git` is a file".

## Constraints

- **pkgdown** always deploys from `main`. Vignette previews of `dev` work need a local build
  (`pkgdown::build_site()`).
- **GitHub default branch** stays `main` -- this is what `install_github()` resolves and what new
  clones check out.
- **Workflow files can be pushed from the command line.** The branch for #123, which edits
  `.github/workflows/R-CMD-check.yaml`, was pushed with plain `git push` on 2026-10-03 and accepted.
  (An earlier note here said such pushes needed GitHub's web editor; #109 did land that way, but the
  restriction did not hold on 2026-10-03.)
- **`CRAN-SUBMISSION`** is an untracked, transient artifact that has never been committed on any
  branch -- see the next section.

## `CRAN-SUBMISSION`

**What it is.** `devtools::submit_cran()` writes it next to `DESCRIPTION`, recording the version,
the submission timestamp, and the SHA of the commit that was submitted. It is a **handoff
artifact**, not a record meant to live in the repo: `usethis::use_github_release()` reads it to
populate the release and **deletes it on success**. The durable record of a submission is
therefore the **GitHub release and its tag**, which point at the submitted commit.

**Rules.**

- **Never committed.** It is in `.gitignore` (and `.Rbuildignore`), so no branch can sweep it into
  a commit via `git add .`. Nothing is lost by that, because the release is the real record.
  Deliberate exception if one is ever wanted: `git add -f`.
- **Written only by `devtools::submit_cran()` run from `main` in the primary clone**, which is the
  only branch whose tree matches what CRAN received. Not hand-edited, except to repair a record that
  `submit_cran()` failed to write (as for 0.1.2 and 0.2.0); never regenerated from a feature branch.
- **Never deleted by hand** while a submission is pending -- `use_github_release()` removes it as
  part of publishing.

**Two hazards, both silent.**

1. **Absent file means "HEAD is the submitted state".** With no `CRAN-SUBMISSION` present,
   `use_github_release()` assumes the current SHA, version, and `NEWS.md` *are* the submitted ones.
   Under this model `main` is merged before submission and does not move until the next release, so
   running it on `main` with the file missing still tags the right commit -- but only if `main` has
   not moved since submission and you are actually on `main`. Run it from `dev`, or after a later
   merge into `main`, and it tags the wrong commit. If the file is missing, check `git rev-parse main`
   against the record table below before running it.
2. **A stale file is worse than a missing one.** The artifact lives in whichever folder
   `submit_cran()` ran in, and it survives branch switches. If an earlier release's file is still
   there (because a later `submit_cran()` ran elsewhere and wrote nothing here),
   `use_github_release()` tags the **old** version's SHA. Before running it, `read.dcf("CRAN-SUBMISSION")`
   must show the version being released.

**Record of submissions** (belt to the artifact's braces, since the artifact is untracked by design
and this file is not). Add a row at each submission. All three below are **historical**: each
artifact has been consumed and the tag is the durable record.

| Version | Submitted (UTC) | SHA | Artifact |
|---|---|---|---|
| 0.1.1 | 2026-08-21 23:39:19 | `1eaee2660f9d4d19d0d5fec979bba4617a1bc776` (`main` head, "Declare Depends: R (>= 4.1.0) explicitly (#99)") | consumed 2026-09-07 by `use_github_release()`; tag `v0.1.1` |
| 0.1.2 | 2026-09-08 04:11:41 | `cb60007f59c5274b8f816c6422ee5ca86e0ac5f3` (`main` head, "Correct the check-results section of cran-comments for 0.1.2 (#110)") | **hand-written** (submitted from the `../datom-cran-fix` worktree); tag `v0.1.2` |
| 0.2.0 | 2026-10-03 19:29 (CRAN incoming 21:29 Vienna) | `6da9a64b8d8f32e2720cc4629100781de7ea0d0b` (`main` head, "Merge pull request #124 from amashadihossein/dev") | **hand-written** (submitted from the `../datom-cran-fix` worktree); accepted and on CRAN 2026-10-03; tag `v0.2.0` created by `use_github_release()` at that SHA |

How the 0.1.2 record was rebuilt, for the next time one goes missing: from `main`'s head (verified
unmoved and level with `origin/main`) and the built tarball's mtime in the R temp directory, then
confirmed parseable by `usethis:::get_release_data()`.

## In a git worktree, `.git` is a file

Moved from `dev/engineering-notes.md` (modular-cleanup task 5).

**In a git worktree, `.git` is a FILE, and three tools silently misbehave because of it.** Any
tool that decides "is this a git repo?" with a *directory* test gets the wrong answer in a
worktree, and none of the three says so. All bit during the 0.1.2 CRAN fix, worked from
`../datom-cran-fix`:

| Tool | What happens | Status |
|---|---|---|
| `R CMD build` | its built-in exclusion covers a `.git` *directory*, so the pointer file lands in the tarball as `datom/.git`, and `--as-cran` raises "hidden files ... most likely included in error" | fixed -- `^\.git$` added to `.Rbuildignore`, which covers any checkout shape |
| `devtools::submit_cran()` | `devtools:::flag_release()` opens with `if (!uses_git(pkg$path)) return(invisible())` and `uses_git()` is `dir_exists(path(path, ".git"))`, so **no `CRAN-SUBMISSION` is written** -- and the "don't forget to tag this release" reminder, one line above the write, never prints either | not fixable here; **submit only from the primary clone** (`dev/releasing.md`, "Why the primary clone"); this bit again for 0.2.0 |
| `.gitignore` for `CRAN-SUBMISSION` | the rule was added on `spec/datom-sets` only (`9600db0`), so on the 0.1.2-era `main` checkout the artifact was untracked **and unignored** | fixed -- the rule reached `main` with 0.2.0 |

The common shape: a green run is not evidence, because each failure is a step that quietly did
not happen. The submission itself is unaffected in every case -- only local bookkeeping is
skipped, which is exactly why it goes unnoticed. Recovery for the middle one is mechanical:
rebuild the record from `main`'s head (confirm it has not moved) plus the built tarball's mtime
in the R temp directory, then check `usethis:::get_release_data()` parses it.
