# Reviews -- publish-branch-and-notes

## Review of `d8ecf83` (requirements)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-16-review-publish-branch-requirements/README.md` (dated
2026-12-16 in the folder name; picked up and decided with the owner on 2026-12-17). Checked against
`dev` at `1b2d89b`.

**Verdict of the review**: strong; decision 1 (the check inside the shared write check) right;
`datom_repo_switch()` worth its size (dpackr's dependency list already asks datom for a branch
create/switch command). Eight points.

**Each claim checked** against the code before deciding:

- Point 1: `.datom_check_writer_floor()` refuses an unparsable `project.yaml`
  (`datom_project_config_unreadable`) and checks its format number. Confirmed. In
  `datom_repo_set_data_store()` and `datom_repo_attach_governance()`, `.datom_check_before_commit()`
  runs before `.datom_writer_floor_gate()`, and a code comment in the first says it is placed
  ahead of any read of `project.yaml` on purpose: a conflicted file would otherwise fail with a
  parser error instead of the merge message. The review's proposed order for those two (floor
  first) would have put a read ahead of it.
- Point 2: probed (`research/probe-ansi.R`): `cli::ansi_strip()` leaves U+009B in place; removing
  `Cc` characters alone is safe and leaves the rest of each sequence as visible text.
- Point 3: `datom_get_set()` does not call `datom_read()`; a table member is read through
  `datom_read()` by its fetch link (`.datom_member_link()`, behind `datom_fetch_member()`). The
  review's "one `datom_get_set()` call can print several note messages" is wrong; a loop over
  `datom_fetch_member()` does print several, so the point stands.
- Point 5: only `datom_init_repo()`, `.datom_write_floor_local()` and `datom_repo_set_data_store()`
  write `project.yaml`, the last two editing the parsed file in place. Confirmed.
- "Checked and holding" list: not re-derived beyond the above.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | Writer floor before the branch check | Decision 20: floor first in the shared write check (R3.1). In the two repo commands: the existing merge check, then the floor without a pull, then the branch check, then the floor gate (R3.3); R4.2 reworded; test R12.6 | **Yes**: the merge check stays first in the two repo commands, for the parser-error reason above |
| 2 | Note cleaning precise enough for datom-py | Decision 21: one rule (every `Cc` and bidi control becomes a space, spaces collapse, ends trimmed); no ANSI step; steps clean, skip empty, cut to 500 code points, dedupe, show 10; a "Notes" entry in the cases README (R9.3, R9.5, R11.3) | **Yes**: no ANSI step at all, rather than writing down `ansi_strip()`'s patterns. Bidi controls stripped (the review left it to the owner) |
| 3 | Name the table and version in the header | Decision 22: `Notes on dm, version 3f2a9c1e:`, notes after `  - `, ASCII markers (R9.4) | **Partly**: the reason is a loop over `datom_fetch_member()`, not one `datom_get_set()` call |
| 4 | R3.3 contradicts R4.2 on the merge check | Folded into point 1 | No |
| 5 | `publish_branch` survives each rewrite of `project.yaml` | Decision 23: R6.4, R12.7 | No |
| 6 | Write the remote's HEAD as bytes | Decision 24: R1.5; the R12.5 test runs on the Windows leg | No |
| 7 | Probe git2r's checkout before designing the switch | R14.9: the design waits on the probe | No |
| 8 | `create = TRUE` with the current branch's name | Decision 25: refuse (R14.6) | No |

## Review of `7d9f30d` (requirements, second round)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-18-review-publish-branch-requirements-2/README.md` (dated
2026-12-18 UTC; decided with the owner on 2026-12-17 local). Checked against `dev` at `1b2d89b`.

**Verdict of the review**: the first round's eight points applied well; ready for design once
points 1 and 2 are fixed. It withdrew three of its first-round claims: the floor-first order in the
two repo commands, "one `datom_get_set()` call prints several notes", and writing down
`ansi_strip()`'s patterns.

**Claims checked**: R6's items did read 1, 2, 4, 3. `.datom_check_writer_floor()`'s stop does
advise `git checkout -- .datom/project.yaml`. #165 already carried a comment (2026-12-18 UTC)
giving the new cleaning rule, step order and header; #143's table already lists the
`project.yaml` message. The datom-py issue had not been filed (Kiro blocked the create).

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | Which spaces collapse and trim; how duplicates compare | Decision 26: U+0020 only, calls named for R and Python; duplicates compare printed lines, marker included; both in the shared case (R9.3, R9.5, R11.1) | No |
| 2 | R6's items out of order | Fixed | No |
| 3 | Update #165 and the datom-py issue | #165: already done, no change. datom-py issue: filed after this commit, with decision 26 in its text | No |
| 4 | A conflicted `project.yaml` gets advice git refuses | Already listed in #143; left there | No |
| Ours | The detached-HEAD stop of `.datom_git_branch()` advises `git checkout <branch>`, and the branch check sends every covered command through it (found in #143's table while checking point 4) | Decision 27: its advice names `datom_repo_switch()` (R2.6, AC22); the one exception to "messages naming git are #143's" | -- |

## Third look, at `18f93ff` and `4e97092` (requirements)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-18-review-publish-branch-requirements-3/README.md` (dated
2026-12-18 UTC; decided with the owner on 2026-12-17 local).

**Verdict of the review**: ready for design; decisions 26 and 27 right. Three notes for the design,
none changing the requirements.

| # | Note | Outcome | Differs from the review |
|---|---|---|---|
| 1 | `datom_repo_switch()` must read HEAD itself (`git2r::is_detached()`, then the branch name), not through `.datom_git_branch()`, which refuses the detached HEAD the switch exists to fix | Carried into the design; AC18's detached-HEAD test runs the real function | No |
| 2 | The branch helper reads `publish_branch` before the current branch, so a detached HEAD in a repo with no usable `publish_branch` gets `datom_no_publish_branch` | Carried into the design; a case in the R12.2 tests | No |
| 3 | Give the detached-HEAD stop a class | Decision 28: `datom_detached_head` (R2.6, AC22) | No |

The owner approved the requirements on 2026-12-17 after this round.

## Review of `91b8a41` (design)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-18-review-publish-branch-design/README.md` (dated
2026-12-18 UTC; decided with the owner on 2026-12-17 local). The reviewer ran R this time:
`probe-design-review.R` on R 4.3.3, git2r 0.33.0, libgit2 1.7.2, under `LC_ALL=C.UTF-8` and
`LC_ALL=C`.

**Re-run here** on R 4.5.2, git2r 0.36.2, libgit2 1.9.2, under both locales: every result matched
the review's. The probe is copied to `research/probe-design-review.R`.

**Claims checked against the code**: init always ignores `input_files/` (`datom_init_repo()`,
`ignore_lines`); both JSON readers use `simplifyVector = FALSE` (`R/utils-local.R`,
`R/utils-s3.R`); `.datom_check_writer_floor()` returns quietly when `project.yaml` is missing.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | The cleaning pattern's `\x{202A}` fails to compile on plain-ASCII text, so `datom_read()` would error on most notes | Pattern written with R's `\u` escapes; a plain-ASCII unit test and case note; P7, a generated-values test that the notes code never errors (design 7.1) | **Partly**: no `tryCatch()` safety net around the notes step (owner, 2026-12-17). Dropping notes silently would hide the change they report; P7 covers the risk instead |
| 2 | A JSON object under `notes` passes "is a list" in R, not in Python | Array is `is.list(x) && is.null(names(x))`, a note is a named list; `{"k": {"text": "a"}}` and `["a"]` in `notes-malformed` (design 7.1, 7.3) | No (the note-level check is ours) |
| 3 | The switch silently overwrites an ignored file the target tracks | Decision 29: one check before the checkout for every file whose content is not committed on this branch, modified, untracked or ignored (design 6.3; R14.3, R14.6, AC23) | **Yes, wider**: one rule for all three kinds, replacing recognition of libgit2's conflict message; that residual risk is gone from design section 10 |
| 4 | From a linked worktree the worktree check reads the wrong folder | Common git dir from `commondir`; all HEAD files from there minus the clone's own; tests from both sides (design 6.4) | No |
| 5 | A missing `project.yaml` gives a raw file error | Decision 30: counts as "Found: nothing" (design 3.1, R2.3) | No |
| 6 | The detached-HEAD stop's header names an internal function | Decision 31: `call` threaded through `.datom_git_branch()`; with the branch check, advice names the publish branch (design 3.3, R2.6, AC22) | No (the optional named branch taken) |

Requirements amended by decisions 29-31 (owner's "default" on each point).

## Second review of the design, at `393b524`

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-18-review-publish-branch-design-2/README.md` (dated
2026-12-18 UTC; decided by the owner on 2026-12-17 local). Probe `probe-files-at-risk.R` first run
on git2r 0.33.0 / libgit2 1.7.2.

**Re-run here** on git2r 0.36.2 / libgit2 1.9.2: the same results. Case Y (an ignored
`input_files/` folder holding `mine.csv`, the other branch tracking a file named `input_files`):
the exact-path rule finds nothing, `checkout()` switches with no error, and `mine.csv` is gone.
Case X (an ignored file `out`, the other branch tracking `out/file.txt`): the exact-path rule finds
nothing and libgit2 refuses with its raw conflict message. The prefix rule finds
`input_files/mine.csv` and `out`. Copied to `research/probe-files-at-risk.R`.

**Verdict of the review**: the six points of the first design review applied well; one finding.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | Design 6.3's "files at risk" compares exact paths, so it misses a path that is a file on one branch and a folder on the other | Decision 32 (owner): compare by prefix both ways; an untracked or ignored file is at risk when the target tree has that path, a parent of it as a file, or a path under it (design 6.3, R14.3, AC24) | No. Ours: the tracked-and-modified row needs no prefix form, because a path that is a folder on the other branch is absent from that branch's tree, so the trees already differ at it (`research/probe-tracked-prefix.R`) |

**Why the owner kept it** (2026-12-17): the guard exists against a mistake, a branch tracking files
under `input_files/`, which datom ignores on purpose, not against a workflow. The folder-versus-file
case is unlikely, but the check is three comparisons per file, and without it the promise
"switching never silently destroys an uncommitted file" would hold only for the common shapes.

## Review of `b8bf744` and `00ed147` (the second design fix, and the task list)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-tasks/README.md` (commit
`c31cba0`; dated 2026-12-19 UTC; decided with the owner on 2026-12-18 local).

**Verdict of the review**: `b8bf744` right (it re-ran `research/probe-tracked-prefix.R` on git2r
0.33.0 / libgit2 1.7.2 with the same result); the task list solid, every AC1-AC24 in a task; no
existing test hard-codes `master`. Three gaps in work outside the code, one CI timing point, a
nit.

**Claims checked**: `.github/workflows/R-CMD-check.yaml` runs on pushes to `main`/`master` and on
pull requests only. `NEWS.md` on `dev` tells a pre-0.3.0 S3-compatible project to add `endpoint:` to
`.datom/project.yaml` by hand. The "Store/config mismatch" stop is raised only on the developer
path (`.datom_check_store_matches_config()`, called from `.datom_get_conn_developer()`), so a reader
connection never meets it.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | No task posts the spec note for #166 (R13.4) | Task 9 comments on #166 | No |
| 2 | No task marks #143's detached-HEAD row done (decision 27) | Task 10 comments on #143 | No |
| 3 | NEWS's endpoint line tells users to hand-edit `project.yaml`, then the new rule refuses the write | Owner (2026-12-18): **drop the hand-edit advice**. Task 9 rewrites the line: read with a reader connection; written only by the release that made it, or replaced by a new project | **Yes**: the review offered keeping the edit with a caveat; the owner chose to drop it, since with writes refused the edit only buys a developer connection that cannot write, and every 0.3.0 message stays free of hand edits |
| 4 | The Windows CI leg first runs task 2's HEAD-file test at task 10's PR | Owner (2026-12-18): **a draft PR into `dev` after task 2**; every later push runs CI; task 10 marks it ready | No (the review's first option) |
| Nit | P2 named nowhere | Task 3's acceptance names P2 | No |

## Review of `4f90414` and `8aa2f08` (the task-list fixes, and task 1)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-task-1/README.md`, with
`probe-unborn-head.R`; the owner's answer in `inbox-kiro/2026-12-19-owner-decision-direct-git/`.
Both dated 2026-12-19 UTC; recorded here on 2026-12-18 local.

**Verdict of the review**: `4f90414` right (it re-checked that only the developer path meets the
"Store/config mismatch" stop). Task 1 right: `.datom_is_branch_name()` agreed with
`git check-ref-format --branch` (git 2.43) on 4,285 generated names except `@`, by design; "no
references" never says less than `is_empty()` did, since `is_empty()` also requires no references.
The reviewer did not run the suite (no R test dependencies in its container).

**Re-run here** (git2r 0.36.2 / libgit2 1.9.2): `probe-unborn-head.R` gives the review's results in
both cases (HEAD rewritten; `git checkout --orphan gh-pages`): `is_detached()` `FALSE`,
`repository_head()` `NULL`, `.datom_git_branch()` says "HEAD is detached", design 6.1 step 7 as
written is an R error, and `git2r::checkout()` back to the old branch is refused with libgit2's raw
conflict message. Copied to `research/probe-unborn-head.R`.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A branch with no commits yet (unborn HEAD) reaches tasks 4 and 6 unhandled: called "detached", sent to a switch that then fails | Owner: refuse, as a **general principle, decision 33**: state made by using git directly is not supported; datom refuses cleanly before changing anything and offers no way out. R2.6 and R14.6 amended, AC25 added; design 3.3 and 6.1 step 4; folded into tasks 4 and 6 | No. Ours: the new stop is one stop for both "no references" and "current branch has no commits", rather than a second message |

## Review of `92d0d7f` and `251ae9f` (decision 33, and task 2)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-task-2/`
(2026-12-19 UTC; read 2026-12-18 local). **Verdict: both right, no findings.** It checked R1 and
R7 against the code (the HEAD rewrite is reachable only in the `empty_bare` state), rendered the
invalid-name refusal for eleven values, read the Windows CI log (the HEAD-bytes test ran there;
the two Windows skips are existing read-only-folder tests), and timed the git2r floor check at
about 0.2 ms. No outcome to record.

## Review of `515e101` (task 3)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-task-3/`
(2026-12-19 UTC; decided by the owner on 2026-12-18 local). It did not run R.

**Verdict of the review**: right for what it surveyed: no hard-coded branch name,
`write_product_config()` keeps the key, no test relied on `project.yaml` being absent, tests that
overwrite the file still meet the floor first. One gap: the survey turned the check on only in the
shared write check, so task 5's three direct calls would meet hand-built fixtures, contrary to the
task list's "Tasks 5, 6, 8, 9 and 10 change none". It named `test-repo.R`'s `write_project_yaml()`
and warned that the branch must be recorded before a fixture's commit, since both repo commands
check for uncommitted files first.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | Task 5's direct calls reach fixtures task 3 did not record | Owner: the follow-up before task 4. Survey re-run with the check also at the three task-5 places: 49 errored, then 33 after fixes (the 30 known plus 3). `test-repo.R` fixed in `write_project_yaml()` and the two inline configs, each before its commit. The 3 left are `test-validate.R` tests mocking the repair in a plain folder (no git repo, so nothing to record); they go to task 5, and the "change none" line now names them | **Partly**: the run found fewer than the review's file list suggested. `test-ref.R` and `test-conn.R` reach no covered command, and the other files it listed use `datom_init_repo()`, which records the branch |

## Review of `09b6719` (task 3 follow-up)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-task-3-followup/` (2026-12-19 UTC;
read 2026-12-18 local). **Verdict: right, no findings.** It checked that the survey placed the
check where task 5 will, that the counts add up (49 = 30 + 16 + 3; 33 = 30 + 3), that every fixture
records the branch before its commit, that `write_project_yaml()` recording only when `.git/HEAD`
exists leaves nothing out, and that CI on `09b6719` was 11 of 11 green. It withdrew its own naming
of `test-ref.R` and `test-conn.R`. No outcome to record.

## Review of `6b640c5` and `5bd3f20` (task 4)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-19-review-publish-branch-task-4/`
(2026-12-19). **Verdict: right; two nits.** It checked the order of the checks, that every
write-check call sits before the pull so a refusal has not pulled, the command names in the
headers, decision 33's stop, and that the old-repo advice ("install the release it was made
with") holds: only `datom_write()`, `datom_write_set()` and `datom_repo_set_data_store()` raise
the writer floor, and the branch check refuses all three in an old repo (the third from task 5).
CI on `5bd3f20` 11 of 11 green; no new test skips; the local hang did not occur on CI.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| Nit 1 | The "Split in two" paragraph sat after `@param artifact`, so roxygen put it in that parameter (and `.datom_check_write_documents()` inherits it) | Owner: fixed in task 5's commit; the paragraph moved above the tags | No |
| Nit 2 | git and `.datom_is_branch_name()` accept `a"b`, and both advice strings put the name in hand-placed quotes, giving `datom_repo_switch(conn, "a"b")` | Owner: fixed in task 5's commit with `encodeString(x, quote = "\"")` in both stops, and a test with `a"b` | No |

## Review of `bdbafc4` and `f218029` (task 5, and decision 34)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-20-review-publish-branch-task-5/`
(2026-12-20). **Verdict: both right.** It checked the order in the two repo commands against
design 3.5, the nothing-printed check in `datom_validate(fix = TRUE)`, AC21, both task 4 nits,
and decision 34 (CI 11 of 11 green on `f218029`). It noted its own task 4 nit 2 had assumed `a"b`
works everywhere.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | AC25 and decision 33 / R2.6 still claimed the no-commits stop for every covered command, though the two repo commands stop first at their uncommitted-files check | Owner: amend. AC25, R2.6 and decision 33's text now say the two repo commands may stop earlier there, with nothing changed (in task 6's commit) | No |
| 2 | Optional: a name part ending in `.` (`v1./x`), which git accepts and Windows may not round-trip | Owner: **decision 35**, refuse it, without first probing Windows; name table and refusal message updated (in task 6's commit) | No (the review's preferred option) |

## Purity audit after task 5, at `f218029` (escalation flag)

**Auditor**: Claude Code, at the owner's request, handoff
`claudecode_office/inbox-kiro/2026-12-20-purity-audit-after-task-5/` (2026-12-20). Method: a static
call graph from `R/` and `NAMESPACE` (`purity-audit.R`, copied to `research/purity-audit.R`),
listing each export that can reach a storage write, whether it can reach
`.datom_check_publish_branch()`, and the order of statements in each that can; every flagged body
read by hand; no calls by string (`do.call`, `match.fun`, `get`) found. It did not run the suite;
the mutation half is the probes of tasks 4 and 5. **Discharges the flag set at planning.**

**What holds**: exactly six exports reach the branch check, R3.4's list; none of R3.5's do. Every
export that can write storage is covered or uncovered by design (`datom_init_repo`, the two storage
tools). Only `datom_init_repo`, `datom_repo_commit` and `datom_repo_push` push without the check.
In each covered command the check precedes the first statement that can change anything.

| # | Point | Outcome | Differs from the audit |
|---|---|---|---|
| Finding | The two repo commands' merge check can finish an in-progress manifest-only merge (a local commit) before the branch check refuses, so R4/P1's "refs unchanged" does not hold in that state | Owner: **decision 36**, option (a): an exception recorded in R4.1, I1 and P1; a test pins it (a pull's merge left in progress on a non-publish branch; each command refuses, the merge is committed locally, remote and storage unchanged). No code change | No |
| Note | Four storage writers no command calls (`.datom_storage_upload()`, `.datom_write_metadata()`, `.datom_sync_governance_json()`, `.datom_storage_delete_governance_json()`); a future caller would bypass the rule unless it goes through the shared write check | Owner: no action in this spec; recorded here | No |
| Looked at | A hand-edited `publish_branch` on a feature branch lets that branch write | A hand edit, outside what datom supports (decision 33's principle); no action | No |

The audit is to be re-run after task 6 (`datom_repo_switch()` should reach neither the check nor a
storage write) and at task 10.

## Review of `54cdce2` (task 6)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-20-review-publish-branch-task-6/`
(2026-12-20). **Verdict: right.** It checked design 6.1's order (every refusal before the
checkout), `create = TRUE` from a detached HEAD, each stop's header, the files-at-risk rule
against 6.3, the worktree reading, everything folded in from task 5's review and the audit, and
that its `purity-audit.R` and output match ours.

**Re-run here**: the review's `check-same-answers.R` (0 mismatches in 300 cases, 223 with files at
risk) and `check-speed.R` (20.3 s at `54cdce2`, 0.1 s with the drop-in; the review measured
24.1 s); and again with our final function, which adds decision 37: still 0 mismatches and 0.1 s.
Scripts copied to `research/task6-review/`.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | The files-at-risk check is files x tracked paths, slow with a large ignored folder (`renv/library/`) | Owner: the drop-in, same rule, folders pruned, set lookups; existing tests unchanged; a probe disabling the pruning reddens the four tests with an ignored folder the target touches (in task 7's commit) | No |
| 2 | Optional: case-insensitive disks, an ignored `input_files/Mine.csv` against a target `input_files/mine.csv` | Owner: **decision 37**, compare untracked and ignored paths ignoring case, the pruning too; tracked exactly. Two tests (a file, and a folder) refuse on any disk. Probes: case rule off for files, off in the pruning, and applied to tracked files, each red | No. Found writing the folder test: on macOS, when a folder of that name already exists, git records a new file under the existing folder's case, so the first fixture held `input_files/a.csv` and could not fail; the test now uses a folder no fixture creates and asserts the recorded case |
| Looked at | A rebase or cherry-pick in progress is not refused by the switch | Nothing is lost (`git rebase --abort` still restores); state made with git directly (decision 33); no action | No |
## Review of `3481304` (task 7)
**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-20-review-publish-branch-task-7/`
(2026-12-20). **Verdict: right.** It checked the notes code against R8-R9 step by step, that the
notes call sits once in `datom_read()` before the only call of `.datom_read_parquet()` (so set
members are covered through the member link), edge inputs in a UTF-8 and a C locale, a history
with invalid UTF-8 bytes (refused at the metadata parse, as for every field), the switch's
drop-in plus decision 37 (0 mismatches in 300 cases; 24.7 s to 0.1 s), and CI 11 of 11 green on
`3481304`.
**Re-run here**: `probe-nul.R` (jsonlite 2.0.0 here, 1.8.8 in the review; both read
`"Rows erased"`), `probe-nul.py` (Python keeps the whole text), and `probe-notes-edges.R` against
`R/version-notes.R` (output matches the review). Scripts copied to `research/task7-review/`.
| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A note holding an escaped U+0000 reads differently: R (jsonlite) ends the string there, Python keeps it and the rule as written makes it a space | Owner: **decision 38**, option (a), pin it. R9.3 and R9.5 gain a first step, "a text ends at its first U+0000" (Python: `s.split("\x00", 1)[0]`); no code step in R, which cannot hold the character; a test through `datom_read()` writes the escape into the stored history; `notes-shown` holds one such note (in task 8's commit) | No |
| Nit | P7's loop did not call `.datom_show_version_notes()` | Fixed in task 8's commit: the loop builds the message for each generated history, with the generated value as the version | No |
## Review of `605780c` and `46a5808` (tasks 8 and 9)
**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-20-review-publish-branch-tasks-8-9/`
(2026-12-20). **Verdict: right, with one bug to fix.** It wrote a Python notes reader from the cases
README alone and ran it on both cases (it matches `expect.notes`), checked `notes-shown` line by
line, decision 38 and the P7 nit, the generator's zip fix, task 9's docs against the code and its
purity audit, and `dev/notes/`. CI 11 of 11 green on both commits.
**Re-run here**: `probe-surrogate.R` (jsonlite 2.0.0 here, 1.8.8 in the review; the same six
results, and the notes code stops with "input string 2 is invalid UTF-8"), and
`py-reader-from-readme.py` on both cases (both match). Scripts copied to `research/tasks8-9-review/`.
| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A note holding an unpaired low surrogate escape (`\udc00`, or a reversed pair) is read by jsonlite as invalid UTF-8, and the cleaning step's `gsub(perl = TRUE)` then fails, so `datom_read()` fails on every read of that data file (breaks R8.4) | Fixed in task 10's commit: `.datom_version_note_lines()` converts the texts to UTF-8 and drops any that is not valid; R8.4 gains the case; a test through `datom_read()` and an invalid-UTF-8 atom in P7. Owner, on the other reader: **decision 39**, the recommendation. A text holding an unpaired surrogate is outside the shared rule, since JSON leaves it undefined; the cases README says R skips a text that is not valid UTF-8 once read and Python should skip one holding any code point in U+D800-U+DFFF; no shared case | No |
| 2 | Nit: NEWS and `?datom_write` say the six commands "stop before changing anything" off the publish branch, but decision 36 lets the two repo commands first finish a pull's manifest-only merge | Fixed in task 10's commit: "stop before writing to storage or pushing" | No |
| For task 10 | Re-run the purity audit; the #166 and datom-py#10 comments are with the owner | Done in task 10 | No |

## Review of `1f6a79a` (task 10)

**Reviewer**: Claude Code, handoff `claudecode_office/inbox-kiro/2026-12-20-review-publish-branch-task-10/`
(2026-12-20). **Verdict: right, nothing to fix.** It checked decision 39 (the UTF-8 check sits in
`.datom_clean_note_text()`, after `enc2utf8()`, rather than in `.datom_version_note_lines()` as the
review of tasks 8 and 9 suggested and as row 1 above records; the cleaner then cannot fail on any
input), its probes of tasks 7-9 in a UTF-8 and a C locale, the cases README sentence on unpaired
surrogates, the NEWS and `?datom_write` wording, the writer-floor text (0.3.0 never writes to a
repo made before it, so it never raises that repo's floor; `.datom_floor_raised()` stays for the
next raise), the two end-to-end scripts' hand-written `project.yaml`, the harvest into
`dev/datom_specification.md`, and that #164 already records why notes must be committed to git.
CI 11 of 11 green on `1f6a79a`.

**Re-run here** (2026-12-23, on `dev` at `4932cd9`, whose code matches `1f6a79a`): the purity
audit, `research/purity-audit.R`; its output is byte-identical to `purity-audit-task-10.txt`.

**Recorded late**: the review asked for this record to ride in the next commit needed anyway. None
came on this branch: PR #167 was merged into `dev` on 2026-12-20 with a merge commit (`4932cd9`),
so the record rides in the first commit of `spec/version-id`. The review's "with the owner before
merge" list (`dev/e2e-solo-s3.R` in both credential modes; the comments on #143, #166 and
datom-py#10; marking the PR ready) was with the owner; the comments are recorded as posted in
`395c18b`.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| -- | No findings | -- | No |
