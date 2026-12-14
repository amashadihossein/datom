# datom Developer Tooling

> Moved out of `dev/README.md` on 2026-12-08 so the always-loaded hub stays small. Read it when you need what a dev script checks, how to run it, or its limits.

**dev/check-spec.R**: Mechanical consistency checks for a Kiro spec

- `Rscript dev/check-spec.R [spec-dir]` (defaults to `.kiro/specs/datom-sets`). Base R only, no
  package dependencies. Exit 0 clean, 1 on any failure, so it works as a gate.
- Nine checks, each one derived from a defect that actually shipped into a spec and had to be
  caught by a human reader. (This list read "six" until 2026-08-23, having missed two additions --
  which is the same staleness class the checks exist to catch, in the document describing them.)

  | Check | Catches |
  |---|---|
  | dangling references | an `R*`/`I*`/`P*`/`AC*` token that resolves to nothing after renumbering |
  | orphaned criteria | an AC / invariant / property defined but referenced by no task -- i.e. unimplemented |
  | task numbering | task numbers not contiguous from 0 |
  | task acceptance coverage | a task with no `Acceptance:` clause |
  | code citations | a `R/file.R:NNN` **or `tests/testthat/test-file.R:NNN`** reference pointing outside the file, or resolving to nothing (every line in the cited range blank). Test files were added 2026-09-09, because Task 22 has to name the individual assertions it flips and the nine it must not touch, and a stale number there sends the reader to the wrong assertion in a file of a thousand lines. It found three stale citations on the round that added it, and was verified by planting a wrong number and confirming a FAIL. |
  | superseded wording | retired phrasing surviving as a **live instruction** rather than marked historical |
  | duplicated content agrees | the same fact stated in several files with the copies disagreeing, or one copy deleted; plus any hardcoded AC upper bound; plus **the execution order** (`18 -> 19 -> ...`), which is written out three times -- the spec's state block, Phase E's preamble, and the status cell in this file. Added 2026-09-10 after adding Task 23 swept one copy and left two saying the order ended at Task 7, caught by a reader. Copies are compared against each other, never against an expected sequence, since the order changes legitimately. This is the one clause that reads `dev/README.md`, because that is where the third copy lives. Verified by reintroducing the exact defect. |
  | ascii | non-ASCII that will trip `R CMD check` once the prose is copied into roxygen or NEWS |
  | task cross-references | a `Task N` mention with no such task -- the usual cause is a half-swept renumber |

- **When to run it**: at each chunk checkpoint, next to reporting the test count. A `PostFileSave`
  hook would fire constantly mid-draft and train you to ignore it.
- `SPEC_CHECK_SHOW_CITATIONS=1` prints every cited code line so a reviewer can confirm it says what
  the spec claims. **The citation check catches the blatant half only, and the split is worth
  knowing**: a citation whose whole range is blank now **fails** the run (added 2026-08-28, after an
  insertion into `R/utils-sha.R` staled five citations while all nine checks passed -- two had drifted
  onto blank lines and were reported only in the verbose output, without failing). A citation that
  drifted onto a **real but unrelated** line still passes, because no mechanical check can tell that a
  comment is not the constant the spec claims. So after any insertion into `R/`, re-derive by content
  with the verbose flag; a green run is not evidence. Two exemptions, both deliberate: a range whose
  *first* line is blank but which spans real content is fine, and a citation appearing only inside a
  dated Decisions row is exempt, since those are frozen and some exist to record a number that was
  already wrong.
- **Maintenance rule**: the `retired` denylist is the only part that needs upkeep. When a design
  decision is reversed, add its old phrasing there -- that is what turns "we removed this" into
  "and it cannot come back silently".
- **What it cannot do**: reasoning defects. In the review round that prompted it, these checks would
  have caught about half the findings; the rest were things like "a required payload field has no
  public parameter" and "the integrity gate has no acceptance criterion". It reduces review load, it
  does not replace review. The script says so on every run.

**dev/e2e-cv1-identity.R**: Offline `datom-cv1` identity walkthrough and smoke test

- `Rscript dev/e2e-cv1-identity.R` -- **no GitHub PAT, no AWS, no network**. Builds a real git
  repo with a local bare remote plus a real `backend = "local"` store in `tempdir()`.
- Three sections: the table contract (`datom_check_hashable()` on a clean and an offending
  table), what is and is not identity (container class, storage type, factor levels, tzone,
  NaN/`-0`, `NA_real_`, row/column order, NFC vs NFD, last-bit doubles -- each line labelled
  with its expected verdict), and a real project walking full -> metadata_only re-export ->
  skipped re-scan -> new content -> revert (no duplicate version, no re-upload) -> a flipped
  byte (read refuses) -> an unhashable table refused with no state left behind.
- Every claim is asserted (22 of them); the script exits non-zero on any mismatch, so it
  doubles as a smoke test.
- **Caveat**: the conn is assembled directly rather than via `datom_init_repo()` /
  `datom_get_conn()` (that is what removes the PAT requirement), so `project.yaml`, GitHub repo
  creation, and ref resolution are NOT exercised. Use `dev/e2e-solo-local.R` for those -- it
  goes through the public entry points and does need a PAT.

**dev/dev-sandbox.R**: Automated setup/teardown for testing workflows

- `sandbox_up()`: Creates GitHub repo + runs `datom_init_repo()` + populates with example data
- `sandbox_down()`: Wipes S3 namespace + deletes GitHub repo + removes local directory
- `sandbox_reset()`: Full teardown + setup in one call
- Replaces manual 5-step workflow (create repo, walk vignette, delete S3, delete repo, delete local)
- Requires `gh` CLI, AWS credentials, `GITHUB_PAT`

## Moving functions between files, and the layering test

Added by the modular-cleanup spec.

- **`tests/testthat/test-layering.R`** (helpers in `helper-layering.R`): every R/ file belongs to a
  block in `tests/testthat/layering/blocks.txt`, listed bottom to top; a function may call its own
  block and earlier ones. The test fails on a call to a later block not in
  `tests/testthat/layering/allowed-calls.txt` (empty since the moves), on an allowed line that no
  longer holds, and on a file with functions missing from `blocks.txt` or listed without any. A new
  R/ file therefore needs a line in `blocks.txt`. It reads each function's file from its source
  reference, so it skips on CRAN and wherever source is not kept; it skips without `codetools`.
- **`dev/move-check.R`**: `Rscript dev/move-check.R record <file.rds>` before moving functions,
  `compare <file.rds>` after. Passes only if no definition, roxygen block, comment or value changed
  and each name is defined in one file; lists what changed file. Blank lines are not compared.
- **`dev/doc-move-check.R <old-commit> <file> [<new-commit>]`**: lines removed from a doc that
  reappear in no changed file, for checking that a docs move lost nothing.
- **`.git-blame-ignore-revs`** lists move-only commits. GitHub's blame view reads it; for local
  `git blame`, run once: `git config blame.ignoreRevsFile .git-blame-ignore-revs`. Such commits must
  reach `dev` unchanged, so their PR merges with a merge commit.
- **What the layering test cannot see**: a call by a name built as a string (`do.call("f")`), S3
  dispatch, a call inside a cli or glue message string, and code under a literal `if (FALSE)`
  (`codetools` skips it). A probe that plants a call needs a condition that can run.
- **Kiro steering patterns**: `fileMatchPattern: '*.R'` matches only files at the workspace root,
  not `R/heal.R`; use `'**/*.R'`. To check which notes load for a file, read the file in a Kiro
  session and look at the steering rules Kiro adds.
