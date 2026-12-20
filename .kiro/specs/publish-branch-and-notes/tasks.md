# Tasks -- the publish-branch rule and reader notes

## Where things stand

**Issues**: [#156](https://github.com/amashadihossein/datom/issues/156) (only the publish branch
writes to storage), [#165](https://github.com/amashadihossein/datom/issues/165) (`datom_read()`
shows notes). Python side: [datom-py#10](https://github.com/amashadihossein/datom-py/issues/10),
after this merges.

**Branch**: `spec/publish-branch-and-notes`, cut from `dev` at `1b2d89b`. One PR into `dev`.

**Tier**: 3. One commit per task. **Full suite before every commit**, count in the message; the
count must not drop unless the message names each removed or changed test and why. Each new guard
is probed once against its own test file (conventions item 2a), result in the commit message.
Every task that adds or changes an argument updates its roxygen and regenerates `man/` in the same
commit. Every task that adds an `R/` file adds its line to `tests/testthat/layering/blocks.txt` and
runs `Rscript dev/map.R` in the same commit; the layering test passes with
`allowed-calls.txt` empty after every task. **Checkpoint after every task**: post what shipped and
wait for the owner's go-ahead.

**Test baseline**: 7685 expectations, 0 failed, 0 skipped (`dev` at `1b2d89b`); re-measured on
this branch at the start of task 1 (2026-12-18), the same.

**Test count**: 9956 expectations, 0 failed, 0 skipped, after task 10.

**Status**: task list drafted 2026-12-17; reviewed by Claude Code at `00ed147`, its points applied
2026-12-18 (`reviews.md`); **approved by the owner on 2026-12-18.** Tasks 1-3 done 2026-12-18, tasks 4-10 on 2026-12-19 (spec complete);
decision 33 folded into tasks 4 and 6. Draft PR [#167](https://github.com/amashadihossein/datom/pull/167) into `dev`
open from task 2 on. **Next task:** none; the owner merges PR #167 (a merge commit).

**Open with the owner:** none.

**Order**: 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7 -> 8 -> 9 -> 10. Every commit leaves the package
working. Tasks 1-3 add nothing that refuses a write; task 3 makes the test fixtures record their
branch so that task 4, which turns the refusal on, changes no fixture. Tasks 6 (the switch) and 7-8
(notes) do not depend on 4-5 and could move, but 4 names `datom_repo_switch()` in its message
before 6 exists; the help link is checked in task 9.

**Tasks known to change existing tests**: 1 (`.datom_folder_remote_state()`'s tests, if any pins
`is_empty()`), 2 (the two `project.yaml` key-set tests in `test-conn.R`, which gain
`publish_branch`), 3 (fixtures that hand-write `project.yaml` and then write storage), 4 (tests that
mock git around a folder that is not a git repo, which now reach the branch check; the
detached-HEAD tests in `test-utils-git.R` and `test-repo.R`, whose "detached" match still passes),
5 (three `test-validate.R` tests that mock the repair in a plain folder, which now reach the
branch check; found by task 3's follow-up survey), 7 (the AC34 history-entry test in
`test-forward-compat.R`, which gains `notes`). Tasks 6, 8, 9 and 10 change none.

**Reviews**: each task gets one review at its checkpoint (Claude Code, owner's practice), against
the scenario table below; findings in one list, each naming its scenario. Recorded in `reviews.md`.

**Model escalation flags (set at planning):**
- **Design spot-check**: done (two design reviews, `reviews.md`).
- **Purity audit after task 5**: tasks 4-5 put the branch check on six commands through four entry
  points and change the order of checks in three of them. Audit every route of R3.4 and every
  uncovered command of R3.5 against the code, not the design.
- **Test coverage review before task 10**: every acceptance criterion against the tests that
  exist, and every guard of R12.12 watched going red.

## The yardstick for every review

A finding names its scenario.

| # | Scenario | How often | What datom does |
|---|---|---|---|
| S1 | A new project, written on its publish branch | Almost always | As before; init records `publish_branch: main` |
| S2 | A write on a feature branch | Common in a product repo | Refused before anything changes, naming `datom_repo_switch(conn, "main")` |
| S3 | A repo made before 0.3.0 (the owner's own repos, on `master`) | Every existing repo | Writes refused on any branch with the ways out; reads, pull, commit, push work |
| S4 | A folder remote made by hand with `git2r::init(bare = TRUE)` (36 examples, 56 test lines, 5 dev scripts) | Every example and most tests | Init points its HEAD at the publish branch; a fresh clone checks it out |
| S5 | A detached HEAD | Rare | Refused with `datom_detached_head`, advice `datom_repo_switch()`; the switch itself works from it |
| S6 | Switching branches with uncommitted work, including files under `input_files/` | Occasional | Non-clashing changes carried; anything that would be changed or removed refused first |
| S7 | Worktrees (the owner uses them) | Regularly for the owner | The branch is per worktree; the switch refuses a branch held by another worktree, from either side |
| S8 | A pull that meets a manifest-only conflict, on a feature branch or in an old repo | Rare | Finishes as today; no branch check |
| S9 | A note on a version-history entry | None yet (planned for GDPR, #164) | One `datom_version_note` message per read, cleaned and capped |
| S10 | datom-py reading the same store | After datom-py#10 | The shared reader cases pin the same lines |

## Tasks

- [x] **1. Branch names, and "empty" means no references** (R1.2, decision 18; design sections 2
  and 5.3; D1, D2)
  - `R/utils-validate.R`: `.datom_is_branch_name()`, git's rules as design section 2 lists them.
  - `R/utils-git.R`: `.datom_folder_remote_state()` classifies a bare repo as `empty_bare` when it
    has no references; `.datom_git_branch()`'s "no commits" check uses the same test.
  - Tests: the probe's table of names (P4), including `@`, `a//b` and `""`; a bare remote whose HEAD
    names a branch other than git's default (made by rewriting HEAD, so it holds on both CI branch
    names) is `empty_bare`, and init accepts it (today it is refused as "already has content").
  - Probes: remove each name rule alone; restore `is_empty()` in each of the two places alone.
  - Acceptance: P4; I8; the defect on `dev` (a hand-made bare remote on a non-default branch
    refused) has a test that fails on `1b2d89b` and passes here.
  - **Done 2026-12-18.** 7685 -> 7735 expectations, 0 failed, 0 skipped.
    - `.datom_is_branch_name()` in `R/utils-validate.R`; `.datom_git_has_no_refs()` in
      `R/utils-git.R`, used by `.datom_folder_remote_state()` and `.datom_git_branch()`. No other
      `git2r::is_empty()` call in `R/`.
    - Tests: the name table and non-string inputs (`test-utils-validate.R`); a bare repo with no
      commits whose HEAD names `datom-test-not-default` is `empty_bare` and is removed by the
      undo, and an unborn non-default HEAD gives "no commits" (`test-utils-git.R`); init accepts
      such a remote (`test-conn.R`). The fixture rewrites HEAD to a name that is git's default
      nowhere, so it holds on both CI branch names.
    - Probes (own test files, failed + errored counted), all red, control green: folder state back
      to `is_empty()` (3 red, including the init test, which is the `dev` behaviour); the
      no-commits check back to `is_empty()` (1); each of the name rules removed alone: type and
      empty (2), `validUTF8()` (1), `HEAD`/`@` (1), the character class (1), `..`/`@{`/`//` (1),
      leading and trailing (1), the part rule (1).
    - The rule matched `research/probe-branch-names.R`'s table under `LC_ALL=C` too.

- [x] **2. Init records the publish branch** (R1, R6, R7; decisions 3, 4, 5, 24; design section 5)
  - `datom_init_repo(..., publish_branch = "main")`: the name check right after
    `.datom_check_init_folder_free()` (`datom_invalid_branch_name`); `publish_branch` in the config
    beside `min_writer_version`; the clone and a created bare remote on that branch; an existing
    empty folder remote's HEAD rewritten as bytes by `.datom_point_bare_head()` just before the
    first push.
  - `DESCRIPTION`: `git2r (>= 0.33.0)`; `.datom_check_git2r()` names the minimum when it refuses.
  - The two key-set tests in `test-conn.R` gain `publish_branch`; `.datom_project_schema` stays 1.
  - Tests: the recorded value (default and another name); the clone's branch; a created folder
    remote's branch; an invalid name refused with nothing created; init on a hand-made bare remote
    whose HEAD names another branch, then a fresh `datom_clone()` on the publish branch with the
    init commit checked out (P3); a failed push after the HEAD rewrite leaves a remote that the undo
    and a re-run see as empty. The HEAD-file test runs on the Windows CI leg.
  - Probes: the name check; the HEAD rewrite; the `branch =` argument on each of the two
    `git2r::init()` calls.
  - **Open a draft PR into `dev`** after this task's push (owner, 2026-12-18). CI runs only on
    pushes to `main`/`master` and on pull requests, so without it the Windows leg would first run
    the HEAD-file test at task 10. From here on every task's push runs CI; its result goes in the
    checkpoint. The PR stays a draft until task 10.
  - Acceptance: AC1, AC2, AC8; P3; the draft PR's CI green on every leg, Windows included.
  - **Done 2026-12-18.** 7735 -> 7764 expectations, 0 failed, 0 skipped.
    - `datom_init_repo(publish_branch = "main")`: checked by `.datom_check_branch_name()` (new, in
      `R/utils-validate.R`, class `datom_invalid_branch_name`, shared with task 6) right after the
      folder check; recorded in `project.yaml`; the clone and a created bare remote made on it;
      an existing empty folder remote pointed at it by `.datom_point_bare_head()` (new, in
      `R/utils-git.R`) where init would otherwise create the bare repo, just before the first
      push.
    - `DESCRIPTION`: `git2r (>= 0.33.0)`. `.datom_check_git2r()` now also refuses an older
      git2r, naming the floor (`.datom_git2r_min_version`); a test keeps the constant equal to
      `DESCRIPTION`. Not in the task text: R lets Suggests load below their stated floor, so
      without the check an older git2r would fail inside init with "unused argument".
    - Key-set tests gain `publish_branch`; `.datom_project_schema` stays 1.
    - Tests (`test-conn.R`, `test-utils-git.R`): default and another name (`release/v1`) recorded,
      on the clone and on a created remote; six invalid values refused with no folder, remote or
      storage written; for `main`, `master` and `trunk`, init on a hand-made remote whose HEAD
      names a branch that is no machine's default, then a fresh clone on the publish branch with
      `project.yaml` checked out (P3); the HEAD file's exact bytes; a push failure after the
      rewrite leaves the remote `empty_bare`, and a re-run succeeds; git2r floor.
    - Probes (own test files; failed + errored), all red, control green: name check removed (1);
      HEAD rewrite removed (5, incl. two existing push tests that clone); clone without
      `branch =` (6); bare without `branch =` (3); key not recorded (4); git2r version part
      dropped (1). The bytes-versus-text difference cannot redden on macOS; the Windows CI leg of
      the draft PR is what checks it.

- [x] **3. Test fixtures record their branch** (R12.8, decision 8; design section 8)
  - `tests/testthat/helper-git.R`: `test_record_publish_branch(repo_dir)`, reading
    `<repo>/.git/HEAD` (works before the first commit) and writing the branch into the fixture's
    `project.yaml` by read-modify-write; `local_no_publish_branch(fx)` for the old-repo tests.
  - Find the fixtures that need it by running the suite once with task 4's check switched on in a
    scratch copy (not committed); apply the helper to each fixture that hand-writes `project.yaml`
    and then writes storage. None hard-codes a branch name.
  - Acceptance: P2 (on the publish branch the existing suite passes, apart from fixtures that now
    record it): the suite passes with this commit alone, and the scratch run with the check on
    shows no failure that a fixture's missing `publish_branch` explains. Count unchanged or up.
  - **Done 2026-12-18.** 7764 expectations, 0 failed, 0 skipped (unchanged); no `R/` change.
    - `helper-git.R`: `test_record_publish_branch(repo_dir)` and `drop_publish_branch(repo_dir)`.
      The second is named for what it does rather than `local_no_publish_branch(fx)` (design 8):
      it does not undo itself, so a `local_` name would mislead, and it takes the repo folder
      like the first.
    - The scratch run (a crude check inside `.datom_check_write_entry()`, in a copy restored
      from a fixed backup; `R/write-steps.R` byte-identical afterwards): 314 tests failed on a
      missing `publish_branch`, all through fixtures built with `write_product_config()` (12
      files) or the hand-made project in `test-sync-set.R`; a second pass that also refused a
      missing `project.yaml` added the real-repo fixtures with no config at all
      (`local_fc_project`, `local_identity_project`, `local_rebuild_project`, and repos made
      inside tests in `test-read-write.R` and `test-hashable.R`). The helper is now called in
      each: 28 fixture or test sites in 15 files.
    - After: no failure from a missing `publish_branch`. **30 left for task 4**, all with no
      `project.yaml` at all and almost all mocking git or the write steps around a folder:
      12 in `test-read-write.R`, 17 in `test-sync.R`, 1 in `test-manifest-conflict.R`
      (list in the task 3 commit message). They are the "mocked-git tests" task 4 already plans
      for: there a missing file refuses (decision 30), so each mocks the branch check or gains
      a config, decided per test in task 4.
    - CI on the draft PR at task 2's commit `251ae9f`: all 11 checks green, Windows included.
  - **Follow-up, 2026-12-18** (owner's choice, from the review of `515e101`): the survey re-run
    with the crude check also at the three places task 5 adds it, where task 5 will put it:
    before `.datom_writer_floor_gate()` in `datom_repo_set_data_store()` and
    `datom_repo_attach_governance()`, and in `datom_validate()` with `fix = TRUE` before its
    read-only checks. The three `R/` files restored from fixed copies, byte-identical.
    - **Counts.** First run: 49 tests errored: the 30 known from the shared check, plus 16 in
      `test-repo.R` (12 through `datom_repo_set_data_store()`, 4 through
      `datom_repo_attach_governance()`, all missing `publish_branch`) and 3 in `test-validate.R`
      (through `datom_validate(fix = TRUE)`, no `project.yaml` at all). After the fixes: 33, the
      30 plus those 3.
    - **Fixed** in `test-repo.R`, each before the fixture's commit, since both commands check for
      uncommitted files before the branch: `write_project_yaml()` records the branch when the
      folder is already a git repo (covers its 12 call sites), and the two fixtures that write
      the config inline (the governance-untouched test and `repoint_from()`).
    - **Left for task 5**: the 3 `test-validate.R` tests ("fix = TRUE calls metadata sync on
      failure", "fix = TRUE names tables it cannot repair", "a stop inside the repair comes
      through datom_validate(fix = TRUE) unchanged"). Each mocks the repair in a plain folder
      that is not a git repo, so no branch can be recorded; like task 4's 30 they mock the
      branch check or gain a config.
    - `test-ref.R` and `test-conn.R`'s hand-built configs, named by the review, were not flagged:
      none of their tests reaches a covered command.
    - Full suite: 7764 expectations, 0 failed, 0 skipped (unchanged).

- [x] **4. The branch check** (R2, R3.1, R3.2, R4, R5; decisions 1, 10, 18, 20, 27, 28, 30, 31, 33;
  design sections 3.1-3.4, 4)
  - New `R/publish-branch.R` (write protocol): `.datom_check_publish_branch(conn, call)`,
    `.datom_recorded_publish_branch()` (a missing file counts as "Found: nothing"), and the two
    stops, `datom_not_publish_branch` and `datom_no_publish_branch`, with their condition fields.
  - `R/write-steps.R`: `.datom_check_write_entry(conn, artifact, call)` becomes floor, branch,
    `.datom_check_write_documents()`; the roxygen's ordered list gains the branch step and why.
  - `R/heal.R`: the manifest-conflict resolver calls the floor and `.datom_check_write_documents()`.
  - `R/utils-git.R`: `.datom_git_branch(path, call, switch_to)`; the detached-HEAD stop reworded,
    class `datom_detached_head`. A branch with no commits yet (`repository_head()` `NULL`, not
    detached) stops saying the current branch has no commits yet, the same stop as a repo with no
    references, with no `datom_detached_head` class and no advice (decision 33).
  - Tests (design section 8): for `datom_write()` (each route), `datom_write_set()` and
    `datom_sync()` on an ordinary repo, each refusal (other branch, no usable value in each of its
    forms, missing file, detached HEAD) leaves clone, refs, remote and storage byte-identical (P1)
    and names the command in the header; another recorded name honoured (AC6); a floor above this
    build wins over the branch check (AC20, first half); `datom_pull()` with a manifest-only
    conflict finishes on another branch and in an old repo (AC5, I4); reads work in an old repo;
    the detached stop's class, advice and header (AC22); on a branch with no commits yet (HEAD
    rewritten to an unborn name in a repo that has a commit) a covered command stops with the
    "no commits yet" wording, not the detached class or advice, with nothing changed (AC25).
    Mocked-git tests mock the branch check.
  - Probes: the call in the shared check; the floor-first order; each refusal case alone; the
    conflict resolver's skip; the missing-file case; the named branch in the detached advice; the
    unborn-HEAD branch of `.datom_git_branch()`.
  - Acceptance: AC3, AC4, AC5, AC6, AC7, AC20 (first half), AC22, AC25 (its first half) for the
    commands this task covers; I1-I4, I9.
  - **Done 2026-12-19.** 7764 -> 8004 expectations, 0 failed, 0 skipped.
    - New `R/publish-branch.R` (write protocol): `.datom_check_publish_branch()`,
      `.datom_recorded_publish_branch()` and the two stops, with condition fields
      `publish_branch`, `current_branch` and `found`. A value that is not one string is shown as
      R prints it (a YAML list reads back as two strings).
    - `.datom_check_write_entry(conn, artifact, call)` is floor, branch,
      `.datom_check_write_documents()`; the conflict resolver calls the floor and the documents
      half. `.datom_git_branch(path, call, switch_to)`: the detached stop names
      `datom_repo_switch()` with class `datom_detached_head`; a repo with no references and a
      branch with no commits yet share one stop. **Not in the design:** that stop has a class,
      `datom_branch_no_commits`, so tests and callers tell it from the detached one by class.
    - Also: `blocks.txt` and the write-protocol notes rule list the new file; `dev/map.md`
      regenerated (0 wrong-way calls).
    - Tests: new `test-publish-branch.R`, each covered command (`datom_write()` on its three
      routes, `datom_sync()`, `datom_write_set()`) refused with HEAD, refs, files, remote and
      storage unchanged and its own name in the header: on another branch; with no
      `publish_branch` on the publish branch and on another; on a detached HEAD; on a branch with
      no commits. Plus four unusable values, a removed `project.yaml` (the `datom_write()` routes
      only: `datom_write_set()` and `datom_sync()` read the config earlier and refuse for their
      own reason), another recorded name, the floor first, reads in an old repo, and
      `datom_pull()` finishing a manifest-only conflict on another branch and in an old repo.
    - The 30 plain-folder tests (task 3): `local_on_publish_branch()`, a new helper in
      `helper-git.R`, mocks the branch check in `test-sync.R`'s two folder fixtures and in 13
      single tests; the `test-manifest-conflict.R` test calls `.datom_check_write_documents()`.
    - Probes (`test-publish-branch.R`; failed + errored), all red, control green: branch call
      removed from the shared check (8); branch before floor (1); header call not passed (6); each
      refusal removed (4, 2); unusable value accepted (1); missing file unhandled (1); HEAD read
      before `project.yaml` (2); conflict resolver back on the full entry check (2); detached
      advice without the publish branch (1); unborn HEAD treated as detached (1); detached class
      dropped (2).
    - The first full run hung in a `test-read-write.R` test and was killed at 15 minutes; the file
      alone and two later full runs passed in about 4 minutes each. Not reproduced.

- [x] **5. The direct calls, and the key surviving rewrites** (R3.3, R3.4, R6.4; decisions 19, 20,
  23; design section 3.5)
  - `datom_repo_set_data_store()` and `datom_repo_attach_governance()`: the merge and uncommitted
    check, then the floor without a pull, then the branch check, then the floor gate.
  - `datom_validate(fix = TRUE)`: floor and branch check before its first read-only check.
  - Tests: each of the three refuses on another branch and in an old repo with nothing changed
    (P1), `datom_validate(fix = TRUE)` before printing any report; a conflicted `project.yaml`
    gets the merge message in the two repo commands (AC20, second half); `publish_branch` survives
    a floor raise and `datom_repo_set_data_store()` (AC21); `datom_repo_commit()`,
    `datom_repo_push()` and the two storage tools work on another branch and in an old repo (AC5).
  - Probes: each direct call alone; the order in each repo command.
  - Acceptance: AC3, AC4 and AC5 complete across all six commands; AC20, AC21. **Then the purity
    audit (escalation flag).**
  - **Done 2026-12-19.** 8004 -> 8091 expectations, 0 failed, 0 skipped.
    - `datom_repo_set_data_store()` and `datom_repo_attach_governance()`: the existing merge and
      uncommitted-files check, then `.datom_check_writer_floor()` (no pull), then
      `.datom_check_publish_branch()`, then the floor gate as before. `datom_validate()` with
      `fix = TRUE` runs the floor and the branch check before its read-only checks; without `fix`
      it reports on any branch.
    - The task 4 review's two nits, folded in here (owner): the "Split in two" paragraph moved
      above the `@param` tags of `.datom_check_write_entry()`; both advice strings quote the
      branch with `encodeString(x, quote = "\"")`, so `a"b` gives `datom_repo_switch(conn,
      "a\"b")`. Test: a project whose publish branch is `a"b`, its advice parsed as R.
    - The 3 `test-validate.R` plain-folder tests use `local_on_publish_branch()`.
    - Tests (`test-publish-branch.R`): each of the three refuses on another branch, with no
      `publish_branch` on either branch, and on a detached HEAD, with clone, refs, remote and
      storage unchanged, its name in the header, and **nothing printed**, so
      `datom_validate(fix = TRUE)` refuses before any report; the floor first off the publish
      branch (AC20); a conflicted `project.yaml` gets `datom_merge_conflict` in the two repo
      commands (AC20); the key survives a floor raise from 0.2.0 and a repoint (AC21);
      `datom_repo_commit()`, `datom_repo_push()`, `datom_storage_copy()` and
      `datom_storage_delete_prefix()` work on another branch and in an old repo (AC5).
    - **One difference from the plan:** on a branch with no commits yet, the two repo commands
      stop at the uncommitted-files check (every tracked file looks uncommitted against an empty
      branch), with `datom_unfinished_work`, before reaching the branch check. Nothing changes,
      which is all decision 33 asks of state made with git directly; `datom_validate(fix = TRUE)`
      gets `datom_branch_no_commits`. The test pins both.
    - Probes (`test-publish-branch.R`; failed + errored), all red, control green: the branch call
      removed from each repo command (3, 3) and from `datom_validate(fix = TRUE)` (3: the repair's
      own check still refuses, but after a report, which the nothing-printed check catches); the
      floor not before the branch in each repo command (1, 1); floor and branch moved above the
      merge check in each (2, 2); each nit-2 quoting reverted (1, 1).
    - **Follow-up on the Windows CI leg** (decision 34, owner 2026-12-19): the test making a
      project whose publish branch is `a"b` failed there, because libgit2 on Windows refuses `"`
      in a branch name. `.datom_is_branch_name()` now also refuses `" < > |`; the refusal message
      names them. A quote can no longer reach the advice through a valid name, so the quoting
      test calls the two stops directly; init's invalid-name test gains `a"b`; the name table
      gains the four. Probe: the four characters removed from the rule, 2 red (the name table, the
      init test), control green.
  - **Purity audit (escalation flag): done 2026-12-19** by Claude Code at the owner's request, at
    `f218029` (`reviews.md`; script in `research/purity-audit.R`). R3.4 and R3.5 hold in the code.
    One finding, decision 36: the two repo commands may finish a pull's manifest-only merge
    before refusing; recorded as an exception and pinned by a test in task 6's commit. Four
    unused storage writers noted, no action in this spec. To re-run after task 6 and at task 10.
  - The task 5 review's two points also land in task 6's commit: AC25 / R2.6 / decision 33
    amended for the two repo commands' earlier stop; decision 35 (a name part ending in `.`).

- [x] **6. `datom_repo_switch()`** (R14; decisions 11-17, 25, 29, 32, 33; design section 6)
  - New `R/repo-switch.R` (repo admin): the export and its steps in design 6.1's order; HEAD read
    with `git2r::is_detached()`, never `.datom_git_branch()`, refusing at step 4 on a branch with
    no commits yet (decision 33); `.datom_switch_files_at_risk()` with
    the prefix rule (6.3); `.datom_branches_in_other_worktrees()` from the common git dir (6.4);
    the classes of 6.5, `datom_merge_in_progress` among them.
  - Roxygen, `man/`, `_pkgdown.yml` beside `datom_repo_push`.
  - Tests: an existing local branch; a remote-only branch (tracking set); `create = TRUE` new;
    each refusal of R14.6 leaving HEAD, refs and the working tree byte-identical (P6), including
    `create = TRUE` on the current branch; already on the branch; from a detached HEAD; from a
    branch with no commits yet, refused with nothing changed (AC25, second half); a
    non-clashing change carried; the files-at-risk rows, with `input_files/` tracked on the other
    branch (AC23), a folder replaced by a file and the reverse (AC24); worktrees from both sides
    (skip without command-line git); after switching to the publish branch a refused write goes
    through with the same `conn` (AC19).
  - Probes: each refusal alone, the unborn-HEAD one included; each row of the files-at-risk rule;
    each direction of the prefix rule; the worktree check from each side.
  - Acceptance: AC17, AC18, AC19, AC23, AC24, AC25 (second half); P6; I7.
  - **Done 2026-12-19.** 8096 -> 8200 expectations, 0 failed, 0 skipped.
    - New `R/repo-switch.R` (repo admin): `datom_repo_switch()`, exported, with
      `.datom_switch_files_at_risk()` (one rule: the HEAD and target blobs differ at the path, or
      the target has it as a parent file or a folder), `.datom_tree_blobs()`,
      `.datom_branches_in_other_worktrees()` and `.datom_stop_switch_would_overwrite()` (names at
      most ten files, with a `files` field). The no-commits stop is now shared,
      `.datom_stop_branch_no_commits()` in `R/utils-git.R`. Classes: `datom_invalid_branch_name`,
      `datom_merge_in_progress`, `datom_branch_no_commits`, `datom_branch_exists`,
      `datom_branch_not_found`, `datom_branch_in_worktree`, `datom_switch_would_overwrite`.
    - **Not in the design:** `create = TRUE` makes the branch with `git2r::branch_create()` from
      the HEAD commit, then checks it out; git2r's own `checkout(create = TRUE)` fails from a
      detached HEAD (it looks up the current branch). The advice in `datom_branch_exists` names
      the call to switch to the branch, quoted with `encodeString()`.
    - `_pkgdown.yml` lists it beside `datom_repo_push`; `blocks.txt`, the repo-admin notes rule
      and `dev/map.md` (0 wrong-way calls) list the file.
    - Tests: new `test-repo-switch.R`, every R14.6 refusal with HEAD, refs and every file
      (ignored ones included) unchanged; create, local and remote-only switches; no fetch or
      pull; a non-clashing change carried; a detached HEAD switched from, by name and with
      `create = TRUE`; already on the branch; AC19 with the same `conn`; an old repo; I7; the
      files-at-risk rows with AC23 and both AC24 shapes; the ten-file cap; worktrees from both
      sides (skipped without command-line git).
    - Folded in (owner): the task 5 review (AC25, R2.6 and decision 33 amended; decision 35,
      a name part ending in `.`, refused, with the name table and refusal message updated), and
      the purity audit (decision 36 recorded in R4.1, I1 and P1 and pinned by a test in
      `test-publish-branch.R`; the four unused storage writers noted). Both recorded in
      `reviews.md`.
    - Probes (`test-repo-switch.R`; failed + errored), all red, control green: name check (1);
      merge refusal (1); unborn refusal (1); create on an existing name (1); remote-only not
      counted (2); already-on return (1); not-found refusal (1); worktree refusal (1); worktree
      `commondir` ignored (1); files at risk skipped (5); its blob rule (4), parent-file rule (1),
      child-path rule (1); ignored files not reported (2); folders not expanded (2); message cap
      (1); `branch_create()` removed (10).
    - **Purity audit re-run** (`research/purity-audit.R`; output in
      `research/purity-audit-after-task-6.txt`): identical to the run at `f218029` but for one
      more export; `datom_repo_switch` reaches neither the branch check nor a storage write, and
      does not push.

- [x] **7. Notes in `datom_read()`** (R8-R10; decisions 6, 21, 22, 26; design sections 7.1-7.2)
  - New `R/version-notes.R` (documents): `.datom_version_note_lines()`, `.datom_clean_note_text()`
    with the `\u` pattern, `.datom_show_version_notes()`.
  - `datom_read()`: the one call after `.datom_resolve_version()`, before the data read.
  - The AC34 test in `test-forward-compat.R` names `notes`.
  - Tests: #165's eight; the header, with and without a version; plain-ASCII notes; every
    cleaning step; U+0020-only collapse and trim (a no-break space kept); the step order; both
    caps; duplicates compared with the marker; arrays versus objects at both levels; the class and
    its `notes` field; P7 over generated values.
  - Probes: each cleaning step; each cap; the array and object checks; the duplicate comparison;
    the call in `datom_read()`.
  - Acceptance: AC9, AC10, AC11, AC12; P5, P7; I5.
  - **Done 2026-12-19.** 8200 -> 9143 expectations, 0 failed, 0 skipped (P7's generated values
    are 800 of them).
    - New `R/version-notes.R` (documents): `.datom_version_note_lines()`,
      `.datom_clean_note_text()` (the `\u` pattern), `.datom_show_version_notes()`, the two caps
      as constants. `datom_read()` calls it once, after `.datom_resolve_version()`, before the
      data read. `blocks.txt`, the documents notes rule and `dev/map.md` list the file.
    - **Not in the design:** the lines function returns `list(notes, more)`, so the "and N more"
      line is built with the header; the message condition's `notes` field holds the note lines.
    - Tests: new `test-version-notes.R` (#165's tests through `datom_read()` on a real project,
      with three versions, two of them on one data file; each cleaning step, the caps, the step
      order, duplicates with the marker, arrays and objects at both levels, history order, the
      header with and without a version, the class and its field, P7). The AC34 test in
      `test-forward-compat.R` names `notes` (R10.2). **One change from the plan:** #165's "a
      later write keeps notes" is that AC34 test only; a note written into storage's copy of the
      history alone does not survive the next write, which uploads the clone's history, so the
      test placing it in storage was dropped.
    - Probes (`test-version-notes.R`; failed + errored), control green: the call in
      `datom_read()` (5); the `data_sha` match (2); `notes` not an array (2); the text not one
      string (1); the `\x{...}` pattern (13); bidi controls kept (2); controls removed rather than
      spaced (3); spaces not collapsed (2); Unicode whitespace trimmed (1); empty notes kept (2);
      no length cap (1); cap without marker (1); no dedupe (3); dedupe before cutting (1); no count
      cap (1); no version in the header (2); the class dropped (6). The "a note is an object"
      check cannot redden anything (an unnamed list has no `text`, so the text check skips it
      too); it stays, with a comment at the site, so the rule reads as other readers apply it.
    - Folded in (owner): the task 6 review. Point 1: the drop-in
      `.datom_switch_files_at_risk()` (folders pruned, set lookups; `.datom_path_parents()`),
      existing tests unchanged, a probe disabling the pruning reddening 4. Point 2, decision 37:
      untracked and ignored paths also compared ignoring case, the pruning too; two tests (a file
      and a folder clash) and three probes (case rule off for files, off in the pruning, and
      applied to tracked files), each red. Recorded in `reviews.md`; the review's scripts in
      `research/task6-review/`.

- [x] **8. Shared reader cases for notes** (R11; decision 9; design section 7.3)
  - `dev/reader-cases/generate.R`: `notes-shown` and `notes-malformed`, as design 7.3 lists them,
    both edited cases. Generated once, with the datom of task 7 installed; never edited after.
  - `tests/testthat/helper-reader-cases.R` and `test-reader-cases.R`: compare the captured
    message's lines with `expect.notes`.
  - The cases README: `expect.notes`, and a "Notes" section with the R and Python classes and
    the rule and steps written out.
  - Acceptance: AC13; I6. A comment on datom-py#10 names the commit to pin.
  - **Done 2026-12-19.** 9143 -> 9951 expectations, 0 failed, 0 skipped (+800 from P7's added
    loop, +2 the NUL test, +6 the two cases).
    - Two new cases, `notes-shown` (dm, current version: nine notes on it, seven on the entry
      before on the same data file, one on the oldest; ten shown, `  ... and 3 more`) and
      `notes-malformed`. `rc_observe()` records the lines of a `datom_version_note` message as
      `notes`, so `expect.notes` is compared with the rest of the result. The cases README gains
      `expect.notes` and a "Notes" section with the rule and steps written out.
    - Folded in from the review of task 7: **decision 38** (a text ends at its first U+0000; R9.3,
      R9.5, R11.1, design 7.1 and 7.3, the README; no code step, a roxygen paragraph; a test
      through `datom_read()` with the escape written into the stored history), and P7 now runs
      `.datom_show_version_notes()`.
    - **Not in the design:** `notes-malformed` reads a new table `nt` written for it (three
      versions on one data file), because the two entry-level shapes and the note-level ones need
      three entries a read gathers, and `dm` has two. P7's random histories never hold a shown
      note (0 of 400), so the review's line alone would not reach the message; the loop also builds
      a well-formed history from generated texts and shows it with a generated version (274 of 400
      build a message, 220 of them with a version that is not text). The generator's zip step
      failed silently on its first run (a relative path after `setwd()`), leaving `case.json`
      without `storage.zip`; the path is now absolute and a failed zip stops and removes the case.
    - Probes (failed plus errored, against each test file): control 0. `test-version-notes.R`: a
      JSON reader turning U+0000 into U+0001 reddens the NUL test; the message builder failing on
      a non-text version reddens P7 and the header test. `test-reader-cases.R`: the helper not
      recording notes, removing duplicates before cutting, U+0000 turned into U+0001, an object
      accepted as `notes`, a non-string `text` accepted, Unicode spaces trimmed, and 11 notes
      shown each redden their case (`notes-shown` or `notes-malformed`). A first trim probe with
      `trimws(x)` changed nothing (R's default does not trim a no-break space either) and was
      re-run with `[\h\v]`.
    - **The datom-py#10 comment was blocked** (Kiro does not post to GitHub from this session);
      its text, naming `605780c`, is ready for the owner to post.

- [x] **9. Documentation** (R13)
  - `NEWS.md`, the breaking change first (design section 9).
  - `NEWS.md`'s existing 0.3.0 line for S3-compatible projects made before 0.3.0 drops its advice to
    add `endpoint:` to `.datom/project.yaml` by hand (owner, 2026-12-18). It says instead: such a
    project is read with a reader connection (a store with no clone), which never compares the
    store with `project.yaml`; like every project made before 0.3.0, it takes writes only from the
    release that made it, or its tables go into a new project. One message, no hand edit, the same
    ways out as R5.3.
  - Roxygen: the shared section "Which branch writes to storage" in `?datom_write`, pointed at from
    the other covered commands; `?datom_init_repo`; `?datom_read`'s "Notes"; the two storage tools.
  - `dev/datom_pathways.md`: the write-entry card and the read card.
  - `dev/notes/`: `git.md` (the `is_empty()` finding; what git2r's checkout does), `documents.md`
    (the notes rule, the `\x{...}` trap), with lines in `dev/engineering-notes.md`.
  - `devtools::document()`; links checked; no `dev/` or `.kiro/` cited from shipped docs.
  - Comment on #166: the shared write check serves both the ordinary writes and the repair, so
    #166 splits them there, and why (R13.4; design section 3.6).
  - Acceptance: AC16; the #166 comment posted.
  - **Done 2026-12-19.** 9951 expectations, 0 failed, 0 skipped (unchanged; documentation only).
    - `NEWS.md`: six items first (the branch rule and old projects, both breaking; the switch;
      `publish_branch =`; notes; git2r 0.33.0); the S3-compatible line now points at a reader
      connection instead of a hand edit.
    - Roxygen: "Which branch writes to storage" in `?datom_write` (two paragraphs); one sentence
      pointing at it in `?datom_write_set`, `?datom_sync`, `?datom_validate`,
      `?datom_repo_set_data_store` and `?datom_repo_attach_governance`; a "Notes" section in
      `?datom_read`; a paragraph in `?datom_storage_copy` and `?datom_storage_delete_prefix`.
      `?datom_init_repo` and `?datom_repo_switch` were written in tasks 2 and 6, and the pkgdown
      entry in task 6. `devtools::document()` without warnings; no `dev/` or `.kiro/` in `man/`
      or `NEWS.md`.
    - `dev/datom_pathways.md`: the read card's step 3a (notes), the write-entry card's step 1a
      (the branch check) and who else runs it or never does.
    - `dev/notes/git.md` ("Branches: what git2r does, and what datom checks itself") and
      `dev/notes/documents.md` ("Notes on version-history entries"), with index lines.
    - **The #166 comment was blocked** (Kiro does not post to GitHub from this session); its text
      is ready for the owner to post.

- [x] **10. End to end, and spec completion** (conventions items 5 and 7)
  - **The test coverage review first (escalation flag).**
  - End to end: `dev/e2e-solo-local.R` (needs a GitHub token; the agent runs it, checks for
    `SOLO_E2E_RESULT: SUCCESS`, the repo deleted at teardown and no token in the log),
    `dev/e2e-sets.R` and `dev/e2e-cv1-identity.R` (offline; the agent runs them; they make bare
    folder remotes by hand, so they exercise S4); `dev/e2e-solo-s3.R` in both credential modes, run
    by the owner with AWS keys.
  - `devtools::check()` 0/0/0.
  - Comment on #143: the detached-HEAD row of its table (`R/utils-git.R`, advice
    `git checkout <branch>`) is done in this spec, and the new advice is
    `datom_repo_switch(conn, "<branch>")` (decision 27).
  - Harvest; a row in `dev/history.md`; the Active Specs table; mark the draft PR from task 2
    ready for review (a merge commit, since task commits are cited here). **Stop: the owner
    merges.**
  - Acceptance: AC14, AC15; every task above ticked.
  - **Done 2026-12-19.** 9951 -> 9956 expectations, 0 failed, 0 skipped (+5, the two decision 39
    tests).
    - Folded in from the review of tasks 8 and 9: **decision 39** (a note not valid UTF-8 once
      read is skipped: `.datom_clean_note_text()` empties it, so a lone low surrogate escape no
      longer fails `datom_read()`; R8.4; the cases README puts unpaired surrogates outside the
      shared rule and says Python skips U+D800-U+DFFF; no shared case). Tests: a read through
      `datom_read()` with `\udc00` in the stored JSON, a latin1 text still shown, an
      invalid-UTF-8 atom in P7. The message header leaves out a version that is not valid UTF-8,
      which only P7 can pass. And the nit: "stop before writing to storage or pushing" in NEWS
      and `?datom_write` (decision 36's exception).
    - Also in this commit, the owner's default from the task 9 checkpoint: the writer-floor text
      no longer says a 0.3.0 write or `datom_repo_set_data_store()` raises an old repo's floor
      (a repo made before 0.3.0 has no publish branch, so 0.3.0 never writes to it); NEWS,
      `?datom_write`, `?datom_write_set`, `?datom_sync`, `?datom_repo_set_data_store`. Code
      unchanged.
    - Probes: control 0; the UTF-8 check removed reddens the surrogate test and P7; the check
      moved before the conversion reddens the latin1 test.
    - **Test coverage review** (escalation flag), done in this session on a more capable model:
      every AC has a named test among the 87 added or renamed on this branch, except AC14-AC16
      (probes recorded in each task's commit, the layering test, the docs) and AC8 and AC12,
      whose tests are the `project.yaml` key-set tests and the renamed AC34 forward-compatibility
      test. P1, P3, P4, P6, P7 and I7 are named in tests; P2 is the whole suite, P5 and I6 the
      reader cases. No gap found.
    - **Purity audit** rerun (`research/purity-audit-task-10.txt`): identical to the run after
      task 6.
    - End to end: `dev/e2e-solo-local.R` `SOLO_E2E_RESULT: SUCCESS`, its GitHub repo deleted, no
      token in the log. `dev/e2e-sets.R` and `dev/e2e-cv1-identity.R` first stopped with
      `datom_no_publish_branch`: they write `project.yaml` by hand (cv1 wrote none), so they
      looked like a repo made before 0.3.0. Both now record the branch they are on; "All claims
      held". `dev/e2e-solo-s3.R`, both credential modes: with the owner.
    - `devtools::check()`: 0 errors, 0 warnings, 0 notes.
    - Harvest: `dev/datom_specification.md` (init's argument, the publish branch,
      `datom_repo_switch()`, notes, `project.yaml`'s key, the `notes` field); `dev/history.md`;
      Active Specs. Pathways and notes were done in task 9. No backlog entry: #166 (a branch's own
      store) and #164 (the feature that writes notes) are issues.
    - Comments posted 2026-12-19, once the owner allowed `gh` issue comments: #143 (the
      detached-HEAD row done), #166 (the split point), datom-py#10 (the cases, the U+0000 step,
      the surrogate note; pin the merge commit or `1f6a79a` or later). Marking PR #167 ready was
      blocked; with the owner.
