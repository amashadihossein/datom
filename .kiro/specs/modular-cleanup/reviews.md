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
