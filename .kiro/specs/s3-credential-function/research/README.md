# Research scripts for the s3-credential-function spec

Throwaway probes run on 2026-10-27 (paws.common 0.8.8, paws.storage 0.9.0). Fake keys only; no
request goes to AWS. Each script does its work inside `main()`, because `on.exit()` at the top level
of `Rscript` never fires. Findings and how to rerun them: `../design.md`, "Proven mechanisms", and
`../requirements.md`, "Research".

- `paws-credentials/`: how paws picks the keys and the address a request uses. `capture_server.py`
  is a local stand-in for S3 that logs which access key signed each request.
- `saved-session/`: whether a saved R session writes a package's private memory. `credprobe` is a
  minimal package used only for this.
- `condition-handling/probe.R` (added 2026-11-10, purrr 1.2.1, rlang 1.1.7, testthat 3.3.2): how a
  credential failure fares on its way to the caller: a second handler beside `error =`, the
  catch-all's first line, `purrr` loops against `lapply()`, `expect_error(class =)` with and without
  `inherit = FALSE`, an rlang error's message text, and a function using a global in a fresh R. Run
  with `Rscript condition-handling/probe.R` from this folder; it prints each result.
- `condition-handling/exported_reach.R` (added 2026-11-19, for the task list): lists the exported
  functions that can reach a storage request, from datom's call graph by `purrr_loops.R`'s method,
  with two roots that must agree (S3 client uses; the storage dispatch functions). It reads
  `R/utils-storage.R` to find the dispatch functions, which is fine for a script run from the repo
  root; task 9's test finds them in the loaded namespace instead. 34 of 52 on 2026-11-19; only `datom_store_s3()` differs between the roots (its bucket check builds a client
  without the dispatch). Task 9's sweep runs the other 33. Run from the datom repo root:
  `Rscript .kiro/specs/s3-credential-function/research/condition-handling/exported_reach.R`.
- `writer-floor-0.2.0/probe.R` (added 2026-11-12, review 10): runs datom 0.2.0's own code (its
  release commit `1581240`, checked out as a throwaway worktree) on a project with a folder git
  remote and a local store, while a teammate pushes a raised `min_writer_version`. Shows which 0.2.0
  connections keep writing. How to run it is in the script's header.
- `condition-handling/purrr_loops.R` (added 2026-11-10): walks datom's call graph and lists every
  `purrr` loop whose mapped function can reach a storage request (nine on `dev` at `c539516`). The
  method the code-reading test of R5.7 follows. Uses `findGlobals(merge = TRUE)` since 2026-11-11, so
  a function passed by name is followed (136 of 421 functions reach storage; 135 before). Run from the datom repo root:
  `Rscript .kiro/specs/s3-credential-function/research/condition-handling/purrr_loops.R`.

## Guard probes

`coverage_review_probes.R` is the probe template: each probe applies one deliberate edit to a file
under `R/`, runs one test file in a fresh R process, prints what reddened, and restores the files
from a backup taken once; a control edit (a comment) must redden nothing. Copy it and change only
the file list and the `probes` list, check that each edit's text matches exactly once, and never run
it while the full suite runs. The per-task scripts this spec used were removed once their results
were in the commit messages; each is in the commit that added it (`tasks.md` names the commit).

The draft of the datom-py follow-up issue was filed as
[amashadihossein/datom-py#9](https://github.com/amashadihossein/datom-py/issues/9) and deleted.
