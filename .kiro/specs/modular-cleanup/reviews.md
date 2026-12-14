# Reviews -- modular cleanup

Review rounds for this spec (R1.5). Newest last.

## Review of the requirements at `bf8be6c` (2026-12-08)

By Claude Code, from the handoff `claudecode_office/inbox-kiro/2026-12-09-review-requirements/`
(dated in UTC). It also confirmed that `90a1934` is byte-identical to the README patch it handed
over. Each factual claim was checked against the code at `bf8be6c`; points 1 and 5 were decided with
the owner, and the rest applied as proposed with the owner's ok.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | Moving push with pull, unchanged, removes the "push calls pull" exception and the loop between the git and write protocol blocks | Yes: push's five callers (`datom_init_repo()`, `.datom_heal_publish()`, `.datom_publish_artifacts()`, `.datom_push_naming_unpublished()`, `.datom_commit_and_publish()`) are in blocks 5 and 6; push calls `.datom_check_git2r()`, `.datom_git_branch()`, `.datom_git_credentials()`, `.datom_stop_push_rejected()` (all `utils-git.R`) and `.datom_git_pull()` | R4.6, decision 4: both move to `pull-push.R` (owner) | No; the owner picked the review's alternative name |
| 2 | The layering test learns a function's file from source references, absent on CRAN and in a plain local `R CMD check` | Yes: `R_KEEP_PKG_SOURCE: yes` in both R CMD check jobs of `R-CMD-check.yaml`; `test-credential-handlers.R` calls `skip_on_cran()` and `skip_on_covr()` | R3.3: skip on CRAN and without source references, fail if fewer functions are matched than exist, check under covr | No |
| 3 | Comparing code does not catch a function copied into two files, since R keeps one of two identical copies | Yes, and the draft's R4.2 claimed it did. Parsing `R/`: 471 top-level names, none in two files | R4.2: compare every namespace object, and check each top-level name is defined in one file | No |
| 4 | "The allowed list is shorter" is a low bar | Yes | AC6: every remaining call named with why it stays; R3.5: measure again at the end | No |
| 5 | The lineage block would hold one of four lineage functions | Yes: `datom_get_lineage()` and `datom_get_parents()` in `query.R` call only foundation and storage helpers; `datom_lineage_union()` is called by `datom_write()` | R4.5, R4.9, decision 1: the block holds the three lineage commands, in `lineage-commands.R`; the union helper stays in foundation (owner) | The review offered moving the getters "if they only call down"; checked, they do. The union helper cannot move, because `datom_write()` sits below lineage |
| 6 | Missing checks: a file absent from the block list, `.git-blame-ignore-revs`, the file-order check | Yes | R2.2 and AC4 (file absent from the list), AC10, AC11 | No |
| 7 | The spec is not registered in Active Specs; confirm what Kiro's file matching accepts | Yes; Kiro's steering docs allow a list of patterns under `fileMatchPattern` | `dev/README.md` Active Specs row; R1.3 notes the list form | No |

## Review of the requirements at `d85443e` (2026-12-08)

By Claude Code, from `claudecode_office/inbox-kiro/2026-12-09-review-requirements-2/`. It confirmed
the first round was applied as agreed, and checked two claims: the lineage moves add no wrong-way
call (the two mentions of `datom_parent()` in lower blocks are inside message text), and every
function in the namespace has a source reference to match. Both points below were applied with the
owner's ok, and the owner then approved the requirements.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | R4.2's "records are identical" would fail on every move, and cannot see roxygen | Partly. A probe (`research/identical-probe.R`: two parses of one function at different files and lines, and one with a comment edited inside the body): `identical()` returns `TRUE` for the moved copy, because it ignores source references by default, and also `TRUE` for the edited comment. `serialize()` differs for the moved copy. The namespace holds three datom environments and three that R and devtools add | R4.2: record each function's code and source text, other values as they are, datom's environments by contents, and from parsing `R/` each definition with its roxygen and comments; equal except for moved definitions' files | The review said a plain `identical()` reports a moved function as changed; it does not. The real gap is the reverse (it misses an edited comment), which the review's fix closes anyway. Added: leave out the objects R and devtools add to a namespace |
| 2 | R2.2 should also fail when the list names a file that no longer exists | Not needed | R2.2 | No |

## Review of the design at `d71942e` (2026-12-08)

By Claude Code, from `claudecode_office/inbox-kiro/2026-12-10-review-design/` (dated in UTC). It
read the scripts rather than ran them (no R where it works), and checked the move table against the
code: 57 moves, every function where the table says, `datom-package.R` the only file without a
function, no help page shared between a moved and an unmoved function. Each point was verified at
`d71942e` and taken with the owner one at a time.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | The move order adds a wrong-way call at three moves | Yes: `research/move-order.R`, run commit by commit on the measured graph, shows the draft's moves 2, 4 and 7 each add one; the review's order (1, 3, 5, 6, 8, 9, 10, 2, 7, 11, 12, 4) adds none and ends at 0 | Section 5 renumbered in that order; the rule (a caller moves up before or with its callee) and the script are cited | No |
| 2 | `.git-blame-ignore-revs` needs the move commits on `dev` unchanged; the README allows squash | Yes (`dev/README.md`, branch roles) | Section 5: this PR merges with a merge commit, as #161 did (owner) | No |
| 3 | Two top-level `NULL`s would share a key in the source record | Yes: `datom-package.R` and `utils-validate.R`, each anchoring a help page | Section 4: non-assignments keyed by text plus the comment lines above | No |
| 4 | `**/tests/**` also matches datom-py's Python tests | Yes: `../datom-py/tests` exists; datom-py has no `.R` files and no `testthat` folder | Section 6.2: `**/tests/testthat/**`, rather than the review's `datom/tests/testthat/**`, which depends on whether Kiro counts paths from the shared workspace or from `datom/`; the owner's IDE check covers a datom-py test | Pattern differs, for the reason given |
| 5 | Section headers would be left over emptied sections | Partly: `research/orphan-headers.R` finds four (`conn.R`, `lineage.R`, `sync.R`, `utils-validate.R`); of the review's two, `read_write.R`'s "Read infrastructure" keeps one of its three functions, so it is not orphaned | Section 4 and 5: a header moves, unchanged, with its section; the move check compares loose comments across files and lists any that changed file (owner, option a) | Four headers, not two |
| 6 | Calls inside cli or glue strings are invisible to `codetools` | Yes: 4, all in `store.R` calling `.datom_mask_secret()` in `store.R` | Section 3's list of calls the test cannot see | No |
| 7 | The probe script is not in the commit; the file-order result is not in the design | Partly: `research/identical-probe.R` was added in `60e1dbd`, before the reviewed range | Section 5 gains the load-order result | The probe was already on the branch |

## Look at the approved design, `d71942e...b39ce02` (2026-12-08)

By Claude Code, from `claudecode_office/inbox-kiro/2026-12-10-review-design-approved/`. Nothing
blocking. It agreed with the two places the outcome differed from its earlier review (the probe was
already on the branch; "Read infrastructure" is not orphaned) and with `**/tests/testthat/**`. Two
notes, folded in while writing `tasks.md` at the owner's request.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | Comparing loose comments as a set would let one of two identical comments be deleted | Yes: `# --- datom_store_s3: S3 component constructor ---` is the only loose comment in `R/` that appears twice, both in `store.R`; the first heads an empty section | Design section 4 counts repeats; M4's deletion removes one copy; the stray header is noted under "Not part of this spec" in `tasks.md` | No |
| 2 | Say which move carries the "Parent constructor" header | Yes: its functions leave in moves 11 and 12 | Design section 5 and task 4: move 11, with `datom_parent()` | No |

## Review of the notes sorting list at `1567e8d` (2026-12-09)

By Claude Code, from `claudecode_office/inbox-kiro/2026-12-10-review-notes-sorting/` (dated in UTC).
Each claim was checked against the files at `1567e8d`; the points were taken with the owner one at a
time.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | Four workspace notes are not about R code, so `rules.md` (loaded only with `.R` files) is the wrong home | Yes: item 5a and "cite code by function name" are in the always-loaded instructions; `dev/releasing.md` pointed at the notes for the worktree list | Long commit messages and line-number citations go to `dev/conventions-background.md` with pointers from 5a and 0c; the worktree note to `dev/releasing.md`, whose pointer now names its own section; "do not pin a branch head" to the top of the index (owner) | No |
| 2 | The two identity notes (15.7 KB) would load for every foundation file | Yes: the cv1 note cites `hashable.R`, `hashable-set.R` and `utils-sha.R` | A notes file may cover part of a block: `dev/notes/identity.md`, loaded for those three files (owner, option a) | No |
| 3 | Three notes break the list's own rule | Yes: `datom_clone()` in `conn.R`, `datom_pull()` in `sync.R`; the closure note is about R, not sets | `datom_pull()` to sync (also write protocol); the closure note to rules (also sets). The clone note stays in repo admin, because point 4's move put `datom_clone()` there | The clone note's block: the review's "connection" was right for the code as it was, and point 4 changed the code |
| 4 | Block 12 is described as holding init and clone, but both are in `conn.R` | Yes; and nothing calls them, and they call only lower blocks | A 13th move: `datom_init_repo()`, `datom_clone()` and the three helpers only they use to `repo.R` (`0d513e0`, every check passed, suite 7683); the init notes follow to repo admin (owner, option b) | The review offered describing the block as it was, or a follow-up issue; the owner chose the move, which the tooling made cheap |
| 5 | The size comparison leaves out the index | Yes | Measured after the split: the index is 12,335 characters, recorded with the totals in `tasks.md` | No |

## Review of the branch at `eb6a354` (2026-12-13)

By Claude Code, pasted by the owner. Approved for the PR after a docs-only cleanup. It checked
independently that the non-blank lines of `R/` are identical on `dev` and the branch (24,175 each;
only 49 blank lines differ), that each move commit removes exactly what it adds apart from `man/`
source lines, block-list entries and cleared allowed-list lines, that no name is defined in two
files, that every man page names its defining file, and that all 14 commits are in
`.git-blame-ignore-revs`.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | Living docs cite moved functions with their old file | Yes, by `research/stale-citations.R` over every living doc: the review's 8, plus `.datom_check_write_entry()` in `dev/datom_pathways.md`, plus `datom_projects()` in `dev/datomanager_scope.md` (already wrong on `dev`: it has always been in `projects.R`) | All ten fixed; the scan is clean | Two more than listed |
| 2 | R1.2 and AC1 still say "about half" | Yes | Reworded to the accepted result; amendment noted in the requirements' status | No |
| 3 | The README's Active Specs line repeats itself | Yes | Tidied | No |
| Optional | Check that each block's notes rule lists exactly its files | -- | Added to `test-layering.R` (owner's default), with a refusal test on made-up files. It skips where `.kiro/` is absent (R CMD check, CI), so it runs under `devtools::test()`. Probe: an extra file in `notes-sync.md` reddened exactly that test; the control passed | No |
