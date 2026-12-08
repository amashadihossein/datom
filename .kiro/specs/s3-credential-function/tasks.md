# Tasks -- S3 credential function

**Issue**: [#134](https://github.com/amashadihossein/datom/issues/134), part 3b.
**Branch**: `spec/s3-credential-function`, cut from `dev` at `347a403`; `dev` merged in at `c539516`
(still `dev`'s tip on 2026-11-19). PRs into `dev`.
**Tier**: 3. One commit per task. **Full suite before every commit**, count in the message. The count
must not drop unless the commit message names each removed or changed test and why. Tasks known to
change existing tests: 1 (the endpoint argument of `datom_get_conn()`), 2 (location handling,
what `.datom_parse_ref()` returns, and three `test-conn.R` tests named in the task), 3 (the
`.datom_check_ref_current()` tests in `test-ref.R` and `test-conn.R`, which go with it, and the
"disagree after git pull" stop in `test-ref.R`, which becomes a warning), 4 (the two pinned
`project.yaml` key sets in `test-conn.R`, which gain `min_writer_version`), 5 (any test that pins
the files a write commits) and 7 (any test of `new_datom_conn()`'s fields). Task 6 changes none.
Each new guard is probed once against its own test file (conventions item 2a), result in the commit
message.
Every task that adds or removes an argument updates its roxygen and regenerates `man/` in the same
commit. **Checkpoint after every task**: post what shipped and wait for the owner's go-ahead.
**Test baseline**: 6354 expectations, 0 failed, 0 skipped (`devtools::test()` after merging `dev` at
`c539516`, 2026-11-10). Re-measured at the start of task 1.
**Order**: 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7 -> 8 -> 9 -> 10 -> 11. Tasks 1-5 change code that exists
today; tasks 6-9 build on one another. Every commit leaves the package working: task 6 routes every
client through one function before task 7 gives function-built connections a way through it.
**Model escalation flags (set at planning; design section 12):**
- **Design spot-check**: done, review 10 (design section 14).
- **Purity audit after task 8**: tasks 6-8 touch 19 client uses, 9 loops, and every error handler
  the code-reading test finds (31 in 16 files counted on 2026-11-10, plus any tasks 1-7 add).
- **Test coverage review before task 11**: every guarded row of R4b against the tests that exist,
  and every guard watched going red.

## The yardstick for every review

A finding names its scenario.

| # | Scenario | How often | What datom does |
|---|---|---|---|
| S1 | Keys passed directly, standard AWS, no governance | Almost always | Nothing new to notice, apart from the four breaking changes of R1.2 |
| S2 | AWS settings on the machine: `AWS_*` variables, `~/.aws/credentials`, `~/.aws/config` | Common on developers' machines | Ignored: they never sign a request or choose its server. `AWS_ENDPOINT_URL*` with no `endpoint` on the store is refused (R3) |
| S3 | A credential function (single sign-on, the keychain), over a long session | Regularly | Keys renewed before they expire, silently (R2.3) |
| S4 | The single sign-on login expires partway through a command | Occasionally | The credential error, naming the log-in; the same command re-run finishes (R2.7, R4a) |
| S5 | An S3-compatible server (MinIO), or a region outside AWS's standard and GovCloud ones | Occasionally | `endpoint =` on the store; refused without it (R3.4) |
| S6 | Governance attached and the data moved (`ref.json` changed) | Rarely | The connection follows `ref.json`'s whole location; writes stop until `project.yaml` agrees; one approve command (R3.4, R3.6, DD1) |
| S7 | A saved session, a cache, a fresh-process parallel worker | Occasionally | No key in the saved bytes for the function form; a worker calls the function once (R4) |
| S8 | A teammate on an older datom | Rarely | The writer floor, as R3.8's table says |

## Where things stand

Requirements approved 2026-10-27 and amended through 2026-11-12. Design approved by the owner on
2026-11-12 and amended on 2026-11-19 (design section 14, "Found while planning the tasks"). **Task
list drafted 2026-11-19, reviewed twice the same day and three times on 2026-11-30 (below), and
approved by the owner on 2026-11-30.** Tasks 1, 2 and 3 done 2026-11-30, tasks 4 and 5 on 2026-12-01, task 6 on
2026-12-02, tasks 7 and 8 on 2026-12-03, the purity audit after task 8 on 2026-12-06,
tasks 9 and 10 on 2026-12-06 (their entries below); the test coverage review flagged before
task 11 on 2026-12-06; task 11 and spec completion on 2026-12-07. **All tasks done.**

**What is left (for a new session, 2026-12-07):** nothing to build. PR
[#161](https://github.com/amashadihossein/datom/pull/161) into `dev` is open, approved by the
independent review. At `af3cfac` the coverage, pkgdown and cv1-parity workflows passed and R CMD
check was still running; check `gh pr checks 161` (the commit below changes only `.kiro/` and
`dev/`).
1. The owner merges #161 with a **merge commit, not a squash**: this file cites commits by id and
   keeps probe results in their messages. Then delete the branch (`spec/s3-credential-function`,
   local and remote) and fast-forward the local `dev`. "Closes" is not in the PR, so #134 stays open
   for its other parts.
2. The datom-py follow-up issue, drafted in `research/datom-py-parity-issue-draft.md`: file it in
   `amashadihossein/datom-py` only with the owner's ok, then delete the draft.
3. Deferred, each with its own issue: messages that tell the user to run git (#143, "Deferred:
   telling the user to run git" below); the exports datomanager needs (#160).

### Deferred: telling the user to run git (#143)

Recorded 2026-12-01, from task 4's checkpoint review. **The owner's principle:** git is datom's
internal tool, and a user is never told to run git, from the command line or through git2r. Not
fixed in this spec. #143 already plans the list of every place datom tells the user to run git, but
its remedy ("the git2r equivalent, or show both") falls short of the principle; the remedy becomes
"a datom command, or a step datom runs itself". #105 covers the merge-recovery part. A comment for
#143 stating this is drafted and posted only with the owner's OK.

This spec adds two cases to that list: decision F's way out (R1.2 and task 10's `NEWS.md` line:
add `endpoint` to `project.yaml`, then commit and push; no datom command can commit it, because
connecting stops on the mismatch), and `datom_repo_commit()` now reaching the "pull blocked" stop,
which gives `git stash` steps.

**For the rest of this spec, no new message or doc line tells the user to run git.** If one seems
needed, it is raised at the task's checkpoint.

### Review of the task list, of `b1d5bea` (2026-11-19)

By another agent (Claude Code), reading the task list against the requirements, the design and the
code, without running R. Each finding was verified (in R where it turned on behaviour); the two
decisions were taken with the owner.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | `.datom_parse_ref()` gives every location a region and drops `type`, so once the comparer checks region every governed local project looks moved | Yes, in R: a local store's `ref.json` parses to `region = "us-east-1"` and no `type` | Task 2: the parse returns the record shape, with a test that it equals `.datom_location_record()` for a local and an S3 store | No |
| 2 | Task 2's rebuild builds only S3; a local-to-local move works today only through the copy task 2 removes | Yes, by reading `.datom_get_conn_developer()` | The rebuild builds what `ref.json`'s `type` names, and stops when the store has no credentials for it (owner, decision A; DD1) | No |
| 3 | FM5's source test and task 9's list check read files under `R/`, absent under `R CMD check`, so both would skip in CI | Yes: P12 in `test-hashable-set.R` skips when its file is missing | Both walk the functions of the loaded namespace (tasks 6 and 9; design section 8) | No |
| 4 | Task 3 makes the entry check read storage, and heal calls it inside a handler with a path-only connection | Yes, by reading heal's merge finish in `R/heal.R` | Task 3 decides "governance attached" from `conn$gov_root`; task 8 and the purity-audit flag count handlers as the code-reading test finds them | No |
| 5 | The always-loaded conventions say "No for loops (use purrr)", "`purrr::` for iteration", and show `purrr::map(tables, .datom_sync_one)` | Yes | Task 10 amends all three | No |
| 6 | The sandbox reads keys from `AWS_ACCESS_KEY_ID`, where the plan plants a wrong one, and its wipe builds a client from the store's key fields | Yes | Task 11 lists `dev/dev-sandbox.R` (owner, decision B) | The wipe stops ("cleanup failed", objects left) rather than signing with the planted key: `.datom_s3_client()` refuses an empty key. The pre-clean runs before init, with no connection, so the wipe goes through datom's client function on a storage-only connection rather than `datom_storage_delete_prefix(conn)`. The wrong key is planted in both modes. The owner shortened the expiry to 15 minutes 10 seconds |
| 7 | The header's list of tasks that change tests is incomplete | Yes: 5 `.datom_check_ref_current()` tests and the "disagree after git pull" one in `test-ref.R`, 1 in `test-conn.R`; 2 pinned key sets in `test-conn.R` | Header corrected | No |
| 8 | A fresh-process test under `devtools::test()` loads the installed datom | Yes: the installed datom here is 0.2.0 | Task 7 says how the subprocess loads this build; `callr` in Suggests; skipped on CRAN | No |
| 9 | Task 7's wording on ids | Yes | Reworded | No |
| 10 | Connect-time cases with an endpoint from `ref.json` can only exist from task 2 | Yes | Moved to task 2; task 1 says both address checks run at connect with no endpoint | No |
| 11 | Task 3's test matrix, about 72 setups | Yes | The full matrix on one route, one case on each other route | No |
| 12 | The sweep's runtime and skips | Measured 2026-11-19: a test project in about 0.1 s, a write in about 0.1 s with 9 storage calls | Task 9: about 1-2 minutes, skipped on CRAN; the list check skips without `codetools` | No |
| 13 | `paws.common` is not declared, and task 7 mocks its `issue()` | Yes | Task 7 adds it to Suggests | No |
| 14 | Dates | Yes: the commits since `29c1ae9` are dated 2026-11-19 | Corrected in the spec, `dev/README.md`, `dev/datomanager_scope.md` and `research/README.md` | No |

### Review of the task list, of `cd8aa6e` (2026-11-19)

The same agent, the same method. Its two decisions arrived already taken with the owner (dated
2026-11-20 in the review, the UTC date; recorded here as 2026-11-19, the local date the commits
carry); each claim was verified before applying.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | Task 2 makes the developer's store check compare every field, which a credentials-only store, naming no location, always fails. Today its prefix is already compared, and `.datom_resolve_data_location()` returns early for it with no comparison and no pull, so R3.6's "reconnect, which pulls" is false for these developers | Yes, by reading `.datom_get_conn_developer()` and `.datom_resolve_data_location()`; `setup_creds_dev_env()` passes only because its `project.yaml` has no prefix | **Decision C** (owner): no store check for a credentials-only store; move detection compares `ref.json` with `project.yaml`, pulls on a difference, compares again, and warns (R3.6). Tasks 2 and 3; design section 3 and DD1 | No |
| 2 | The store check runs before `ref.json` is read, so after a proper move a developer whose store names the old location connects once and is refused on the next connect; decision A's reason held for readers only | Yes, by reading: the second connect compares the store with the pulled `project.yaml` first | **Decision D** (owner): the check covers the location the connection uses. With `ref.json` read, it is the location, with the store's credentials; the store check runs only on the fallback (no governance, or `ref.json` unreadable), over every field. R3.7 unchanged. Tasks 2 and 3; design sections 3, 6 ("One rule with governance") and 10, DD1. No requirement changed: R3.4 already says `ref.json` wins, and R3.6's "reconnect, which pulls" now holds for every store | Added while checking: the two mismatch tests in `test-conn.R` pass a governance store to a project with no governance attached, so they keep their stop but now meet the "has no governance attached" warning first (task 2). The write check's stop when `ref.json` cannot be read, kept from `.datom_check_ref_current()`, is now written into design section 3 and task 3, since decision D's fallback connection relies on it |
| 3 | The fresh-process test calls `pkgload::load_all()`, not declared | Yes: Suggests has neither `pkgload` nor `callr` | Task 7 adds both | No |
| 4 | `dev/e2e-sets-s3.R` relies on `sandbox_store()`'s environment defaults, and `sandbox_store()` has no `session_token` | Yes | Task 11 keeps the defaults, adds `session_token`, passes the keys explicitly from `dev/e2e-solo-s3.R`, and reads `AWS_SESSION_TOKEN` before planting | No |
| 5 | Task 2 should name the credentials-only developer test it changes | Yes: it stages a `type: local` `ref.json` and expects backend `"s3"` and a region; its `project.yaml` lacks `ref.json`'s prefix | Named in task 2, with what becomes of it | No |
| 6 | Leftovers: "31 error handlers" in design sections 3 and 12; `dev/README.md` says the design was amended "the same day" as its approval | Yes | Reworded as the code-reading test finds them; the README line dated 2026-11-19 | No |

### Review of the task list, of `a47e7be` (2026-11-30)

The same agent, the same method; it found all six points of the second review applied. Each claim
was verified before applying; decision E was taken with the owner.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | `.datom_get_conn_developer()` passes the whole store to `.datom_resolve_data_location()`, which looks up `ref.json` whenever the store has a governance part, even for a project with no `governance.json`. Under decision D the lookup comes before the store check, so the two mismatch tests in `test-conn.R` would make the lookup first | Yes, by reading: the function already works out `effective_gov_store` but does not pass it on | Task 2 and design section 3: the governance part is passed only when governance is attached; a test that a project with no `governance.json` never looks up `ref.json`, with its guard probe; the second review's record corrected | The review said the two tests would send real requests to AWS. They would not: the suite's egress guard (`tests/testthat/setup.R`) blocks every S3 client, and the lookup's handler turns that block into a "Could not resolve ref.json" warning, so the tests would pass over a blocked network call. The fix stands on the gap that exists today: a project with no governance can follow another governance's `ref.json` |
| 2 | A developer's connect reads `ref.json` from the governance clone, the write check from governance storage; datom cannot update the clone, so a clone that is behind leaves the connection at the old location while every write stops, and neither way out works | Yes, by reading: `use_clone` in `.datom_resolve_data_location()`; `datom_pull()` touches only the data repo; `datom_clone()` makes a governance clone whenever the store has `gov_repo_url` | **Decision E** (owner, option a): connect reads `ref.json` from governance storage first, the clone only when storage cannot be read. Tasks 2 and 3; design sections 3 and 6. No requirement changed: R3.6's "reconnect" now works for every developer | No. Found while checking: two existing tests in `test-ref.R` assume the clone is read first, and change direction (task 2) |

### Review of the task list, of `661db94` (2026-11-30)

The same agent, the same method; it found both findings of the third review applied, and its
correction about the egress guard right. Both points verified against the code; no decision needed.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | `.datom_s3_client()` must stay the one place a paws S3 client is built, since `setup.R`'s egress guard replaces only that function; tests that need a real paws client restore it from `.datom_s3_client_orig` | Yes: `.datom_validate_s3_store()` in `R/store.R` calls `paws.storage::s3()` itself today, the only other place under `R/` that does, so the bucket check bypasses the guard; `setup.R` keeps the real factory as `.datom_s3_client_orig` | Task 7 and design section 3: `.datom_s3_get_client()` builds through `.datom_s3_client()`, never `paws.storage::s3()`; task 1 and design section 3 note that routing the bucket check through it brings it under the guard; tasks 1 and 7 say how their real-client tests restore the factory, and task 7 keeps its "assert `issue()` was reached" rule explicit, naming the blocked-call trap | No. One detail for the tests: `.datom_s3_client_orig` exists only while the guard is on (it is assigned inside `setup.R`'s `if`); with `DATOM_ALLOW_REAL_NETWORK` set the real factory is already in place, so the restore is not needed there |
| 2 | Decision E's fallback warning says "Proceeding with store-configured data location", false when the clone's `ref.json` is used | Yes: the one warning in `.datom_resolve_data_location()` | Task 2 and design section 3: a warning of its own for the clone (storage unreadable; writes stop until it can be read); the store's-location wording kept for the last fallback; the clone-behind test checks the text | No |

### Review of the task list, of `f1b54d7` (2026-11-30)

The same agent; both points of the fourth review found applied. Docs only.

| # | Finding | Verified | Outcome | Differs from the review |
|---|---|---|---|---|
| 1 | The restore `local_mocked_bindings(.datom_s3_client = .datom_s3_client_orig)` fails with "object not found" when `DATOM_ALLOW_REAL_NETWORK` is set | Yes: `setup.R` assigns `.datom_s3_client_orig` inside its `if (!nzchar(Sys.getenv("DATOM_ALLOW_REAL_NETWORK")))` | Tasks 1 and 7: a helper in `helper-mock.R` restores the factory only when the copy exists | No |
| 2 | Design section 3's row for `.datom_check_location_agrees()` names only the store's location as a fallback that can read but not write | Yes | It names the governance clone too, as task 3 does | No |

## Tasks

- [x] **1. The endpoint on the store, and an explicit address for every client** (R1.1's
  `endpoint`, R1.2, R3.4, R3.5; decisions 2, 10, 12; design sections 3 and 6)
  - **Done 2026-11-30.** Suite 6354 -> 6452 expectations, 0 failed, 0 skipped. All nine
    guards probed red against `utils-s3`, `store`, `conn` and `utils-path`, with a control that
    reddened nothing (`research/task1_guard_probes.R` (removed; in commit `eeb7244`); commit message). Differences from the list
    below:
    - `.datom_build_init_conn()` loses its `endpoint` argument and reads each component's own
      (`data_store$endpoint`, `gov_store$endpoint`), so init, connect and the governance view all
      take the address from one place. `.datom_get_conn_developer()`,
      `.datom_get_conn_reader()` and `.datom_resolve_data_location()` lose theirs too.
    - The connect-time check is a small helper, `.datom_check_ref_address()` in `R/conn.R`, run
      by both connection builders before their first request. The credentials-only path is also
      checked inside the `datom_store_s3()` its rebuild calls; the helper is what checks a keys
      store whose location `ref.json` moved, and its probe reddens exactly that test.
    - `endpoint` must be a single URL starting with `http://` or `https://`.
    - `tests/testthat/setup.R` unsets `AWS_ENDPOINT_URL_S3` and `AWS_ENDPOINT_URL` for the suite,
      so a developer who keeps one set for other tools does not see every S3 store refuse.
    - The two test helpers tasks 1 and 7 share, `local_real_s3_client_factory()` and
      `local_capture_s3_requests()`, are in `helper-mock.R` now, and `paws.common` is in Suggests
      now rather than in task 7, since task 1's request tests use it.
    - Tests changed: "datom_get_conn forwards endpoint to developer path" and "... to reader path"
      became tests of the store's endpoint reaching the connection; the three
      `.datom_validate_s3_store()` tests and "datom_store_s3() with validate = TRUE calls
      validation" were rewritten for its new signature (a client and a bucket); the no-endpoint
      half of ".datom_s3_client passes endpoint to paws config" now expects the standard address.
      None removed.
    - **Checkpoint review** (Claude Code, of `eeb7244`, 2026-11-30): approved, with three points,
      all verified and taken in task 2's commit. (1) At connect the address refusals named
      `datom_store_s3(endpoint = )`, which does not help for a location from `ref.json`: they are
      now worded by source (R3.4 amended; the owner's ok asked at task 2's checkpoint). (2) Four
      guards outside the two files the probe script edited were probed, each against its own test
      file, with a control that reddened nothing (`research/task1_extra_probes.R` (removed; in commit `97c1de6`)):
      `datom_store_s3()`'s call to the address checks, 4 failed; its endpoint URL check, 2 failed;
      the bucket check built with the store's endpoint, 1 failed; the governance lookup reading its
      own component's endpoint, 3 failed. (3) The comment on `.datom_check_ref_address()` said a
      location from `ref.json` never passes a store constructor's checks; the credentials-only
      rebuild does. Rewritten when task 2 reshaped the helper.
  - `R/store.R`: `datom_store_s3()` gains `endpoint` after `validate` (task 7 adds `credentials`
    after it), calls `.datom_s3_check_address()` before anything else that needs the address, and
    checks the bucket at the store's address. `.datom_validate_s3_store()` takes a client built by
    `.datom_s3_client()` instead of building its own with `paws.storage::s3()`; a gain on the side:
    the bucket check then comes under the suite's egress guard (`tests/testthat/setup.R`), which
    replaces only `.datom_s3_client()`, and which it bypasses today. `print.datom_store_s3()` shows
    the endpoint when there is one.
  - `R/utils-s3.R`: new `.datom_s3_check_address(region, endpoint)` (the region rule; the
    `AWS_ENDPOINT_URL_S3` / `AWS_ENDPOINT_URL` refusal when there is no `endpoint`) and
    `.datom_s3_standard_address(region)`. `.datom_s3_client()` always passes an address: the
    `endpoint` without `s3_virtual_address`, otherwise the standard address with
    `s3_virtual_address = TRUE`. It does not re-check the environment.
  - `R/conn.R`: `datom_get_conn()` loses `endpoint`, with no stub; its documentation moves to
    `?datom_store_s3`. `new_datom_conn()` gains `gov_endpoint`. `.datom_build_init_conn()` reads
    each component's own endpoint. `.datom_conn_for()` gives the governance view `gov_endpoint` as
    its `endpoint`. `print.datom_conn()` shows the governance endpoint when it differs.
    `datom_init_repo()` uses the store's endpoint for the namespace check and the manifest upload.
  - `R/ref.R`: `.datom_build_gov_resolve_conn()` carries the governance store's endpoint. A location
    from `ref.json` goes through `.datom_s3_check_address()` at connect: both checks run, with no
    endpoint until task 2 parses one.
  - `R/utils-path.R`: the README snippet shows `endpoint =` when the store has one.
  - Tests: both address branches and the virtual-host flag; at the store, each region group
    accepted or refused, with and without `endpoint`, and each variable refused without an
    `endpoint` and ignored with one; at connect, for a location from `ref.json` (no endpoint yet),
    the region rule and the variable refusal (the cases with an endpoint are task 2's);
    `endpoint_url` in a stand-in `~/.aws/config` loses to the explicit address (through paws's own
    resolver, as `research/paws-credentials/probe.R` case H, nothing sent; the test needs a real
    paws client, so it restores the factory past the egress guard, and builds the client without
    sending a request); a new helper in `helper-mock.R` does the restore: it mocks
    `.datom_s3_client` with `.datom_s3_client_orig`, the copy `setup.R` keeps, only when that copy
    exists, since `setup.R` makes it only while the guard is on (with `DATOM_ALLOW_REAL_NETWORK`
    set the real factory is already in place, and a bare reference would fail with "object not
    found");
    `datom_get_conn(endpoint = )` stops with R's "unused argument"; data and governance components
    with different endpoints each get their own; init with an `endpoint` store. The endpoint tests
    in `test-conn.R` move to the store.
  - Guards to probe: the region rule, the variable refusal, the explicit address, the virtual-host
    flag only for the standard address.
  - Acceptance: AC7; correctness property 2 for a location the store gives.

- [x] **2. One shape for a location record; `ref.json` records the endpoint; the connection takes
  `ref.json`'s whole location** (R3.4, R3.9; decisions 13, 17; DD1; design sections 3 and 6)
  - **Done 2026-11-30.** Suite 6452 -> 6548 expectations, 0 failed, 0 skipped, 0 warnings.
    Fourteen guards probed red against `conn`, `ref` and `repo`, with a control that reddened
    nothing (`research/task2_guard_probes.R` (removed; in commit `97c1de6`); commit message). One probe reddened nothing at
    first: removing "the governance part only when attached" left the never-looked-up test green,
    because its stand-in lookup raised an error, which datom's own handler turned into a warning
    -- the blocked-call trap of the task list's third review. The stand-in now counts calls; with
    it the probe reddens the test. Differences from the list below:
    - The connect-time address check runs on `ref.json`'s location before anything is built from
      it, worded for that source (task 1's checkpoint review, point 1), so the credentials-only
      rebuild's own `datom_store_s3()` check never gives the store's wording.
    - Split out, for one job each: `.datom_read_ref_location()` (storage first, then the clone,
      decision E), `.datom_follow_ref_in_clone()` (a developer's comparison with `project.yaml`
      and the pull, decision C), `.datom_data_component_for()` (decision A and DD1),
      `.datom_check_store_matches_config()` (decision D), `.datom_location_normalize()` (the one
      record shape the builder, the parse and the comparer share) and `.datom_location_diff()`
      (the differing fields, for messages).
    - A `ref.json` with no `type` reads as S3, the only backend before `type` was written.
    - A credentials-only developer whose project has no `governance.json` now stops at connect
      with its own message (no location to use); it used to follow whatever `ref.json` the store's
      governance part held.
    - The reader keeps its "Data has been migrated" warning when its store names another location,
      compared now over every field.
    - Tests changed: the parse battery's local case (no region); "reader creds-only" and
      "developer creds-only: conn has root/prefix/region from ref.json" now expect a local
      connection for a local `ref.json` (decision A), each with an S3 twin; the developer
      creds-only fixture writes `project.yaml` to match `ref.json` by default; "developer with
      gov_local_path reads ref from clone (no storage call)" inverted to storage first;
      "developer falls back to storage when clone ref.json missing" renamed; the migration-pull
      format check starts its clone at the old location; the two mismatch tests absorb the
      no-governance warning; the three connect-time address tests use an S3 `ref.json` and check
      the message text. None removed.
    - **Checkpoint review** (Claude Code, of `97c1de6`, 2026-11-30): approved; the owner OK'd the
      R3.4 amendment. **Decision F (owner):** no code for a project on an S3-compatible service
      made before 0.3.0. Its `project.yaml` has no `endpoint` (0.2.0's `datom_init_repo()` took
      none, checked at `1581240`), so after the upgrade a developer's store with the endpoint
      stops at connect with "Store/config mismatch", naming the endpoint and both values. Rare in
      the experimental phase; the way out is a line in `NEWS.md` (task 10) and R1.2: add
      `endpoint: <url>` under `storage.data`, commit and push. This is a hand edit of
      `project.yaml`, which datom otherwise avoids recommending; the command that writes the field,
      `datom_repo_set_data_store()`, needs a connection, which the stop prevents. Two small points
      went into task 3: the reader's "Data has been migrated" warning names every differing field
      (it named only the root, so a move of the region or endpoint alone printed the same bucket
      twice), and task 10 corrects NEWS's pointer to `endpoint` in `?datom_get_conn`.
  - `R/ref.R`: new `.datom_location_fields`, `.datom_location_record(store)` and
    `.datom_location_same(a, b)` (a missing field and an empty one equal, through
    `.datom_normalize_prefix()`). `.datom_create_ref()` builds `current` with the record builder;
    `.datom_parse_ref()` returns the same record shape (R3.9): `type`, `root`, `prefix`, and for
    S3 `region` (`"us-east-1"` when absent, as today) and `endpoint` when present; a local location
    gets no region (today every location gets `"us-east-1"` and no `type`, so once the comparer
    checks region every governed local project would look moved).
    `.datom_resolve_data_location()` returns the endpoint. For a developer, move detection compares
    `ref.json` with `project.yaml`, not with the store, by `.datom_location_same()`, for every kind
    of store, the credentials-only one included (decision C, owner, 2026-11-19; today it compares
    with the store's bucket and prefix, and returns early for a credentials-only store with no
    comparison and no pull). On a difference it pulls and compares again; if they still differ it
    stops as today, now over every field, until task 3 makes that a warning. A move of the endpoint
    or region alone is therefore seen and pulled for.
  - `R/conn.R`: `datom_init_repo()` writes `storage.data` with `.datom_location_record()`. In
    `.datom_get_conn_developer()` and `.datom_get_conn_reader()`, when `ref.json`'s location differs
    from the store's on any field, the connection and its client are built from `ref.json`'s
    location, as the component its `type` names (decision A, owner, 2026-11-19; DD1): a local
    folder with `datom_store_local()`, needing no credentials; S3 with the store's keys (task 7 adds
    the function). When `ref.json` names S3 and the store has no S3 credentials (a local store),
    `datom_get_conn()` stops before connecting, naming the location and saying to connect with an
    S3 store for it. Today only the credentials-only store is rebuilt, always as S3; the copy of
    root, prefix and region onto a built connection goes.
  - `R/conn.R`, the developer's check of the store against `project.yaml` (decision D, owner,
    2026-11-19): it checks the location the connection uses. It moves from the top of
    `.datom_get_conn_developer()` to after the `ref.json` lookup, and runs only when the location
    comes from the store (no governance attached, or `ref.json` could not be read and the store's
    location is used instead); it then compares every field with `.datom_location_same()` and stops
    on a difference. With `ref.json` read it does not run: the store's location is not used, and a
    credentials-only store names none (decision C; today its prefix is compared, so a
    credentials-only developer whose `project.yaml` has a prefix is refused). The reader message
    rule of R3.7 is unchanged.
  - `R/ref.R`, where a developer's connect reads `ref.json` (decision E, owner, 2026-11-30):
    `.datom_resolve_data_location()` reads it from governance storage first, as a reader's connect
    and the write check do, and reads the governance clone only when storage cannot be read, with
    a warning of its own: the location came from the governance clone because governance storage
    could not be read, and writes stop until it can. Today's "Proceeding with store-configured data
    location" stays for the last fallback, the store's own location, when the clone cannot be read
    either (fourth review). Today it reads the clone first whenever one exists, and datom cannot
    update that clone, so a clone that is behind left the connection at the old location while
    every write stopped.
  - "No governance attached" means no `governance.json` in the clone, not a store without a
    governance part (third review, finding 1). `.datom_get_conn_developer()` already works this out
    (`effective_gov_store`), but passes the whole store to `.datom_resolve_data_location()`, which
    looks up `ref.json` whenever the store has a governance part. It now passes the governance part
    only when governance is attached, so a project with no `governance.json` never looks up
    `ref.json`. Today such a project, connected with a store that has a governance part, follows
    that governance's `ref.json` when one is readable under its project name; in the test suite the
    lookup instead meets the egress guard of `tests/testthat/setup.R`, whose error the lookup's
    handler turns into a "Could not resolve ref.json" warning.
  - `R/repo.R`: `datom_repo_set_data_store()` removes every name in `.datom_location_fields` from
    `storage.data`, then adds `.datom_location_record(new_store)`, keeping any other key (it merged
    with `utils::modifyList()`).
  - Tests: for the same store, the record from `.datom_create_ref()`, from init and from a repoint
    compare equal; the parse of a created `ref.json` equals `.datom_location_record(store)`, for a
    local and an S3 store; a move off MinIO and a move from S3 to a local folder leave no stale
    `endpoint` or `region`; an unknown `storage.data` key survives a repoint; for a keys-form store
    that names a bucket, a `ref.json` differing in endpoint alone (same bucket name), in region
    alone, and in bucket: the connection carries `ref.json`'s location and its client is built at
    that address (design section 10, the DD1 row; the function-form half is task 7's); an S3 store
    with `ref.json` naming a local folder connects to the folder; a local store with `ref.json`
    naming a bucket stops before connecting; a move from one local folder to another, which today
    works only through the copy that goes; at connect, a location from `ref.json` with an endpoint:
    a region outside the standard groups accepted, `AWS_ENDPOINT_URL*` not refused.
  - Tests for decisions C and D: a credentials-only developer whose `project.yaml` has a prefix
    connects; a credentials-only developer after a move not yet pulled: connecting pulls and
    connects, with no warning; a keys or function store naming the old location, after a move that
    has been pulled: the second connect succeeds, at `ref.json`'s location; governed, with
    `ref.json` unreadable: a store that differs from `project.yaml` stops, and one that matches
    warns ("Could not resolve ref.json") and proceeds.
  - Existing tests that change: "developer creds-only: conn has root/prefix/region from ref.json"
    in `test-conn.R` stages a `type: local` `ref.json` and expects backend `"s3"` and region
    `"ap-southeast-1"`; under decision A it becomes a local connection with no region. Its
    `project.yaml` has no prefix while its `ref.json` has `"myproj/"`, so it stops after the pull
    in this task and warns from task 3; its setup gets the prefix in `project.yaml` too, and the
    disagreement gets its own case. The root and prefix mismatch tests in `test-conn.R` ("developer
    path cross-checks root mismatch" and "... prefix mismatch (#74 H)") keep their stop, since their
    project has no governance attached. They pass a store with a governance part, so the check now
    runs after the "has no governance attached" warning, which they absorb; with the governance
    part no longer passed on, they look up no `ref.json` (corrected by the third review: the second
    review's record said only that they absorb the warning).
  - Tests for decision E: a governance clone behind storage (storage names the new location, the
    clone the old): the connection follows storage; with storage unreadable, the connection uses
    the clone and warns that the location came from the governance clone because governance
    storage could not be read, and that writes stop until it can (the test checks that text). The
    existing test "developer with gov_local_path reads ref from clone (no storage call)" in
    `test-ref.R` inverts: storage is read first, and the clone only when storage
    fails ("developer falls back to storage when clone ref.json missing" likewise changes
    direction).
  - Tests for "no governance attached": a project with no `governance.json`, connected with a store
    that has a governance part, never looks up `ref.json` (a mocked lookup fails the test if
    called) and gets the store check; the two mismatch tests keep their stop with no lookup made.
  - Guards to probe: the replacement as a set, missing equals empty, move detection by every field,
    the widened rebuild branch, the stop for a store with no credentials for the type, the parse's
    shape (a local location with a region); the store check only on the fallback (remove its
    condition: the second-connect test reddens); the pull for a credentials-only store (remove it:
    the not-yet-pulled test reddens); the governance part passed only when attached (pass the
    whole store again: the never-looked-up test reddens); storage read before the clone (put the
    clone first again: the clone-behind test reddens).
  - Acceptance: AC16's record half (the approved moves are task 3's), correctness property 13,
    correctness property 2 for a location from `ref.json`.

- [x] **3. Writes need governance and the data repo to agree; connecting warns; readers are told**
  (R3.6, R3.7; decision 14; FM17, FM18; design section 6)
  - **Done 2026-11-30.** Suite 6548 -> 6624 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `location-agrees`, `conn` and `ref`, with a control
    (`research/task3_guard_probes.R` (removed; in commit `2c2f5f5`); commit message). Differences from the list below:
    - Four condition classes: `datom_location_disagrees` (the write stop),
      `datom_location_unverified` (`ref.json` unreadable at a write),
      `datom_location_disagrees_at_connect` (the connect warning) and
      `datom_location_from_governance` (the message). A small `.datom_conn_location()` turns a
      connection into a location record for the comparer.
    - The message for a location that is not standard AWS is shown at every connect that read
      `ref.json`, a developer's as well as a reader's, as design section 6 has it ("at
      `datom_get_conn()`").
    - A failed pull at connect, after `ref.json` and `project.yaml` were seen to differ, still
      stops: R3.6's loosening is about a disagreement, not about git being unreachable.
    - The end-to-end field matrix (`test-location-agrees.R`, a governed local project from the new
      `local_governed_project()`) covers root and prefix, each record the odd one out; region and
      endpoint do not exist for a local folder, so their cases are the unit tests of
      `.datom_check_location_agrees()` in `test-ref.R`. The moves of R5.9 that involve S3 (off
      MinIO, S3 to a local folder, onto MinIO) are checked at the write check after the approve
      command, since a full S3 write needs a fake S3 service; a local move carries a real write
      through, as does a proper move (both records moved) with no approval.
    - The reader's "Data has been migrated" warning names every differing field (task 2's
      checkpoint review, point 1).
    - Tests changed: `.datom_check_ref_current()`'s six unit tests in `test-ref.R` became four of
      `.datom_check_location_agrees()` (the root and prefix cases joined a loop over the four
      fields; the two unreadable-`ref.json` cases became one checking both texts); its no-gov test
      in `test-conn.R` now checks that the entry check never reaches the location check; the two
      stop-after-pull tests (`test-ref.R`, `test-conn.R`) expect the warning.
  - `R/ref.R`: new `.datom_check_location_agrees(conn)`: re-reads `ref.json` from governance
    storage and the clone's `project.yaml`, and stops when either disagrees with the connection, by
    `.datom_location_same()`, naming the locations, reconnecting, and
    `datom_repo_set_data_store(conn, <store for the new location>)`. It replaces
    `.datom_check_ref_current()`, which goes. `.datom_resolve_data_location()` warns instead of
    stopping when `ref.json` and `project.yaml` disagree after its pull. New
    `.datom_note_location_source(location)`: the message, class `datom_location_from_governance`,
    for a location from `ref.json` that is not standard AWS S3.
  - `R/forward-compat.R`: `.datom_check_write_entry()` calls the agreement check when governance is
    attached, decided from the connection (`conn$gov_root`), as `.datom_check_ref_current()` decides
    today. So heal's merge finish, which calls the entry check with a path-only connection inside a
    handler (`R/heal.R`), skips it and reads no storage. `R/read_write.R`, `R/set.R`:
    `datom_write()` and `datom_write_set()` drop their own `.datom_check_ref_current()` call.
  - Tests (R5.8): `datom_write()` with a data frame stops before changing anything (snapshot helpers
    of `helper-interrupt.R`) on a disagreement in each of bucket, prefix, region and endpoint, with
    each of the three records as the odd one out. Every other write route (a name only, the mirror
    of everything, `datom_write_set()`, `datom_sync()` and the publish at its start,
    `datom_validate(fix = TRUE)`) stops on one such case: the check lives in the entry check, so one
    case per route shows the route passes through it. Connecting warns and connects; after
    `datom_repo_set_data_store()` the next write goes through; the moves of R5.9 (off MinIO, S3 to
    a local folder, onto MinIO), each approved once, then a write; the reader message for an
    `endpoint` location and a local one from `ref.json`, and none for the caller's own store or
    standard AWS. A credentials-only developer after a change to `ref.json` alone (decision C):
    connecting pulls, warns and connects; the approve command works; the next write goes through.
    The write check stops when `ref.json` cannot be read, as `.datom_check_ref_current()` does
    today, so a connection that fell back to the store's location, or to the governance clone, can
    read but not write. A developer whose governance clone is behind storage (decision E): connect,
    then write, goes through; the stop's first way out, reconnecting, therefore always works.
  - Guards to probe: the call in the entry check, the warning in place of the stop, the reader
    message's rule.
  - Acceptance: AC12, AC13, AC16, correctness property 11.

- [x] **4. The writer floor: a fixed `0.3.0`, written at init and by the repoint, checked by every
  command that commits or pushes** (R3.8, R6.7's comment; decisions 16, 18, 19; design section 6)
  - **Done 2026-12-01.** Suite 6624 -> 6666 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `writer-floor` and `conn`, with a control
    (`research/task4_guard_probes.R` (removed; in commit `f089cfe`); commit message). Differences from the list below:
    - The tests are in a new file, `tests/testthat/test-writer-floor.R`; task 5 adds the write
      routes' cases there.
    - Init writes the constant itself rather than through `.datom_floor_raised()`: a new file has
      no floor to keep. Design section 3's row says so.
    - "Keeps a higher floor" is tested through the repoint with the constant lowered to `"0.1.0"`
      for the test and a floor of `"0.2.0"`. The installed datom equals the constant, so any floor
      above it makes the command refuse before it raises anything. `.datom_floor_raised()` is also
      tested directly, with `"9.0.0"`, an equal floor and one that will not parse.
    - Two tests beyond the list: a floor a teammate pushed stops all four commands, which shows
      the gate pulls first; and `datom_repo_commit(push = FALSE)` commits on the clone's own HEAD
      under a teammate's `"99.0.0"`, which shows it does not pull.
    - Existing tests changed because the four commands now pull: the `test-repo.R` fixtures gained
      an empty folder remote (`add_bare_remote()`), and the `test-repo-unfinished.R` test of a
      conflicted `project.yaml` has the other clone push after this clone's interrupted repoint.
      Pushed before it, the gate's pull merged it cleanly and no conflict arose.
    - The constant's pointer to the engineering note is a plain code comment, since roxygen must
      not cite `dev/`. The note itself ("The writer floor") is task 10's.
    - **Checkpoint review** (Claude Code, of `f089cfe`, 2026-12-01): approved, nothing to change in
      task 4. Two additions to task 10 (its entry) and one deferral ("Deferred: telling the user to
      run git", above).
  - `DESCRIPTION`: `Version: 0.3.0`.
  - `R/forward-compat.R`: new `.datom_min_writer_version <- "0.3.0"`, with a comment pointing at the
    engineering note task 10 writes; new `.datom_floor_raised(cfg)` (raises an absent or lower
    floor, never lowers one); new `.datom_writer_floor_gate(conn, pull = TRUE)`.
  - `R/conn.R`: `datom_init_repo()` writes `min_writer_version` into the first `project.yaml`.
    `R/repo.R`: `datom_repo_set_data_store()` sets it inside its own commit through
    `.datom_floor_raised()`; it, `datom_repo_attach_governance()`, `datom_repo_commit()` and
    `datom_repo_push()` call the gate before anything changes; `datom_repo_commit(push = FALSE)`
    checks without a pull.
  - Tests (R5.10, first two bullets): each `datom_repo_*` command with a floor of `"99.0.0"` refuses
    before changing anything; init writes the constant (the two pinned `project.yaml` key sets in
    `test-conn.R` gain `min_writer_version`); the repoint raises an absent and a lower
    floor and keeps a higher one; `datom_repo_commit()`, `datom_repo_attach_governance()` and
    `datom_repo_push()` do not raise; `datom_repo_commit()` with staged files commits exactly them.
  - Guards to probe: each of the four gate calls, the never-lower rule, init's write.
  - Acceptance: AC15 for init, the repoint and the four commands.

- [x] **5. Writes raise the floor in their own commit; a leftover floor edit is restored at every
  pull** (R3.8, R5.10; decision 19; design sections 6 and 7)
  - **Done 2026-12-01.** Suite 6666 -> 6742 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `writer-floor` and `utils-git`, with a control
    (`research/task5_guard_probes.R` (removed; in commit `5b86b11`); commit message). No new message or doc line tells the user to
    run git. Differences from the list below:
    - In `datom_write()` the floor is raised at a new step 6a, after the clone's metadata and
      manifest row and before the commit (step 2 in #155's numbering), so a break at the commit
      leaves it uncommitted, and a break in the upload or earlier touches nothing.
    - `.datom_reset_floor_leftover()` returns whether it restored the file, restores a staged copy
      too (through heal's `.datom_restore_files()`), and also leaves the file alone when its staged
      and working copies differ, since one of them is then not datom's. Design section 3's row
      says so.
    - The reset's place after the merge check is tested with a merge of a local branch left open
      while the floor edit is in the clone. The listed case, `project.yaml` conflicted, is tested
      too, but cannot tell the order apart: a file with conflict markers does not parse, so the
      reset does nothing to it on either side of the check.
    - After the break, `datom_repo_set_data_store()` raises the floor in its own commit, as task 4
      made it; `datom_repo_commit()` and `datom_pull()` put the leftover back. None of the three
      touches the stopped write's other files.
    - **Checkpoint review** (Claude Code, of `5b86b11`, 2026-12-01): approved. One edge case: a
      user can make the same floor edit by hand, uncommitted, and the next pull puts it back.
      Owner chose to say so (option a): the reset now gives a message, class
      `datom_floor_leftover_reset`, with no git instruction; tested, and probed against
      `writer-floor` (removing the message reddens the reset's unit test). Suite 6742 -> 6744.
  - `R/forward-compat.R`: new `.datom_write_floor_local(conn)` and
    `.datom_reset_floor_leftover(path)`.
  - `R/read_write.R`, `R/set.R`: `datom_write()` and `datom_write_set()` call
    `.datom_write_floor_local()` at step 2 and add what it returns to the files
    `.datom_commit_and_publish()` commits.
  - `R/utils-git.R`: `.datom_git_pull()` calls `.datom_reset_floor_leftover()` right after
    `.datom_check_merge()` and before the fetch.
  - Tests (R5.10, the other bullets): a write in a repo with no floor puts it in its own commit, with
    no separate commit and the user's staged files as today; a first `datom_sync()` whose first
    table's upload fails goes on, and the first table that commits carries the floor; #155's
    break-at-each-step test with a break after step 2, a teammate's `project.yaml` change pushed
    before the re-run, and the floor landing in that write's own commit; a `project.yaml` with any
    other difference is not reset; after that break `datom_repo_set_data_store()`,
    `datom_repo_commit()` and `datom_pull()` run, no message names an artifact `.datom`, and
    `datom_sync()`'s "failed partway" is unchanged; a pull during a merge with `project.yaml`
    conflicted gives the merge stop and leaves the file alone; an unparsable `project.yaml` is left
    alone.
  - Guards to probe: the call in each write command, the reset's "only the raise differs" condition,
    its place after the merge check, its tolerance of a file that does not parse.
  - Acceptance: AC15 for writes, correctness property 14.

- [x] **6. One way to get an S3 client** (decision 1; FM5; design sections 1, 3 and 5's mechanism 2)
  - **Done 2026-12-02.** Suite 6744 -> 6770 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `credentials`, with a control (`research/task6_guard_probes.R` (removed; in commit `0fb819b`); commit
    message). Differences from the list below:
    - The tests are in a new file, `tests/testthat/test-credentials.R`, beside the new
      `R/credentials.R`. The source test's walker is tested too, on each spelling of a direct read
      (`$`, `[[`, inside a nested function, in an argument default), so a walker that silently
      finds nothing cannot pass.
    - The line count was 18, not 19: 11 in `R/utils-s3.R`, 5 in `R/storage.R`, 2 in `R/ref.R`.
      `R/conn.R`'s one read is inside `.datom_conn_for()`, which is allowed.
    - The order tests match the error class with `inherit = FALSE`. A handler that rewords a
      failure keeps it as the new error's parent, and testthat matches a parent's class by
      default, so without it the probe that moves the client inside a handler stayed green.
    - **Checkpoint review** (Claude Code, of `0fb819b` and `7cc017f`, 2026-12-02): approved. One
      point, taken into task 7 (its entry): the listing and the prefix delete get their client once,
      before a loop of many requests, so from task 7 a long one could outlive its keys.
  - `R/credentials.R` (new file): `.datom_s3_get_client(conn)`. In this task it returns
    `conn$client` (keys form, and the tests' fake clients); task 7 adds the function form. Nothing
    changes for users.
  - Every use of a stored client goes through it: the 19 lines in `R/utils-s3.R`, `R/storage.R` and
    `R/ref.R`. The 9 S3 wrappers in `R/utils-s3.R`, `.datom_copy_one()` and
    `.datom_check_data_reachable()` get their client **before** their `tryCatch()`. The
    reachability check's early return stays only for a connection whose client is not a paws client.
    `.datom_storage_byte_size()` and `.datom_storage_content_hash()` go through it.
  - Tests: FM5's source test: it walks the call tree of every function in the loaded namespace,
    not the files under `R/` (absent under `R CMD check`, where a file-reading test would skip
    unseen; comments and roxygen never match), and fails if `$client` or `$gov_client` appears
    outside the accessor, `new_datom_conn()`, `.datom_build_init_conn()` and `.datom_conn_for()`
    (design section 8); with a fake
    client, each wrapper, the reachability check and the copy fetch their client before their
    handler.
  - Guards to probe: the source test (one direct use put back), the order in one wrapper and in the
    reachability check.
  - Acceptance: correctness property 9; the suite passes unchanged apart from the source test.

- [x] **7. The credential function** (R1.1, R1.3, R2.1-R2.6, R3.1-R3.3, R4; decisions 1, 3-6, 9;
  design sections 1-4)
  - **Done 2026-12-03.** Suite 6770 -> 6952 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `credentials`, with a control (`research/task7_guard_probes.R` (removed; in commit `0bccafb`); commit
    message). No new message or doc line tells the user to run git. Differences from the list
    below:
    - **A test helper did nothing, and task 1's tests did not notice.** `local_real_s3_client_factory()`
      in `helper-mock.R` looked up the saved factory from its own frame, where `setup.R`'s objects
      are not visible, so it found nothing and returned quietly: the egress guard stayed on for every
      client datom builds internally. Task 1's tests passed only because they call the factory by
      name from the test's own frame. It now looks from the calling test's frame and stops when it
      finds nothing (unless `DATOM_ALLOW_REAL_NETWORK` is set).
    - New internals beside the listed ones: `.datom_cred_renew_secs` (the 15-minute margin, one
      number the probe can move), `.datom_cred_due()`, `.datom_cred_expiration()` (reads
      `expiration`), `.datom_check_cred_form()` (the either/or rule, class
      `datom_store_credentials_form`, shared by both constructors), `.datom_check_store_keys()`,
      `.datom_print_store_credentials()`.
    - The rebuild at `ref.json`'s location (`.datom_data_component_for()`) builds the store with
      `datom_store_s3(credentials = , validate = FALSE)` and then sets the original store's id on
      it. The constructor makes an id of its own first, which is never used and holds no keys.
    - `.datom_render_readme()` takes the data component (`data =`) and uses
      `.datom_store_constructor_snippet()` for it, so the README shows `credentials = <your
      function>` and the endpoint; the text for a keys-form store without an endpoint is unchanged.
    - The probe of the "missing key" check stayed green at first, since the next check refuses a
      missing key too; the test now pins the "is missing" wording, and the probe reddens it.
    - The fresh-process test runs `pkgload::load_all()` when the package under test is a dev
      package, else `loadNamespace("datom")` through the inherited library paths, and first asserts
      that the loaded `datom_store_s3()` has `credentials`.
    - **Checkpoint review** (Claude Code, of `0bccafb`, 2026-12-03): approved, with three points, all
      verified and taken in their own commit. (1) The failure message now has design section 5's
      wording: "The credential function failed.", then log in again (for example `aws sso login`)
      and re-run, a re-run finishing whatever this one left unfinished; the test pins it, without
      the cause's text and without git. (2) `.datom_check_cred_result()` reads every field with
      `[[`, since `$` matches a partial name on a list (`session_token_v2` was taken as the token);
      a test, probed for both fields. (3) A function-form connection rebuilt at `ref.json`'s
      location builds its client at `ref.json`'s region and endpoint (DD1). Suite 6952 -> 6959.
      The review's reminder: task 8 carries the purity-audit flag, raised at its checkpoint.
  - `R/credentials.R`: `.datom_cred_registry`, `.datom_cred_new_id()`, `.datom_cred_keys()`,
    `.datom_cred_call()`, `.datom_check_cred_result()`; `.datom_s3_get_client()` gains the function
    form (renew when 15 minutes or less are left, build a client per request from `conn$region` and
    `conn$endpoint`). It builds that client through `.datom_s3_client()`, with the registry's keys
    and no expiry, never through `paws.storage::s3()` directly: `.datom_s3_client()` stays the one
    place a paws S3 client is built, so the suite's egress guard covers every request. Conditions
    `datom_credentials_failed` and `datom_credentials_invalid`, both also `datom_credentials_error`.
  - `R/store.R`: `datom_store_s3()` gains `credentials` after `endpoint` and the either/or rule.
    Every function-form store gets an id when it is built; the function is first called there only
    with `validate = TRUE`, before the bucket check's handler. `datom_store_s3_creds()` gains
    `credentials` and makes an id without calling it. Both print methods say "Credentials: from a
    function".
  - `R/conn.R`: `new_datom_conn()` gains `cred_id`, `credentials`, `gov_cred_id`, `gov_credentials`.
    `.datom_build_init_conn()` gives a function-form component its id and function and no client;
    `.datom_conn_for()` carries the governance ones. A connection rebuilt from `ref.json` (task 2)
    keeps the store's id and function and never makes a new id, though the rebuild calls
    `datom_store_s3(validate = FALSE)`. `R/ref.R`: `.datom_build_gov_resolve_conn()` likewise.
    `R/utils-path.R`: the README snippet shows `credentials = <your function>`.
  - Tests: each refusal of R2.4 and R2.5; the first call at construction with `validate = TRUE`, not
    again for the first request, none with `validate = FALSE` or for `datom_store_s3_creds()`;
    renewal at 15 minutes left and not before (R5.4); R5.2 for both forms and every client (data,
    governance, the bucket check, the governance lookup) with wrong keys in the environment and in
    stand-in `~/.aws` files; the requests are seen at paws's HTTP step (`issue()` in paws.common,
    replaced with `local_mocked_bindings(.package = "paws.common")`, checked 2026-11-19: it receives
    the signed request and nothing is sent); these tests need a real paws client, so they restore
    the factory past the egress guard through task 1's helper in `helper-mock.R`. Each first
    asserts that
    `issue()` was reached, so neither a change in paws nor a call the guard blocked can let it pass:
    a blocked call raises an error that a handler can turn into a warning, which is how the
    mismatch tests of the third review would have passed over one; `paws.common` added to
    Suggests, since the tests name it; serialised and saved (`.RData`) stores and connections hold
    no key after requests (a marker built at run time); a fresh R and a fresh-process worker call
    the function once; the function form of the DD1 row.
  - The fresh-process tests run in a `callr` subprocess (`callr` and `pkgload` added to Suggests,
    since the test names both; skipped on CRAN and without either), which must load **this**
    build, not the datom installed in the user's library (0.2.0 on 2026-11-19): under
    `devtools::test()` the subprocess runs
    `pkgload::load_all()` on the source; under `R CMD check` it loads the build the check installed,
    found through the inherited `.libPaths()`. Before anything else it asserts that the loaded
    `datom_store_s3()` has a `credentials` argument, so loading the wrong build fails the test.
  - Added by task 6's checkpoint review: `.datom_s3_list_objects()` and
    `.datom_s3_delete_prefix()` get their client inside each loop, per page and per batch, not once
    before it. A large prefix delete (about 1000 keys a batch) can outlive the keys, and its later
    requests would be refused by AWS as an ordinary storage error instead of renewed. Neither loop
    has a handler around it. Test: a listing whose pages span the 15-minute mark calls the function
    again partway; the same for the delete's batches.
  - Guards to probe: each check in `.datom_check_cred_result()`, the renewal margin, the either/or
    rule, the id lookup, no expiry ever given to paws, the client fetched inside each of the two
    loops.
  - Acceptance: AC1, AC2, AC3, AC4, AC5 and AC6; correctness properties 1, 3, 4, 5, 8 and 10.

- [x] **8. A credential failure reaches the caller as itself** (R2.7, R4a.2, R5.7, R6.6's comments;
  decisions 8, 11, 15; design section 5)
  - **Done 2026-12-03.** Suite 6959 -> 6984 expectations, 0 failed, 0 skipped, 0 warnings.
    Guards probed against `credential-handlers`, with a control (`research/task8_guard_probes.R` (removed; in commit `8a93630`);
    commit message). No new message or doc line tells the user to run git. Differences from the
    list below:
    - **33 handlers in 17 files**, not 31 in 16: the count of 2026-11-10 plus those tasks 1-7 added
      (`ref.json`'s two reads in `.datom_read_ref_location()`, the clone's pull in
      `.datom_follow_ref_in_clone()`, the write check in `.datom_check_location_agrees()`). The
      nine loops are design section 5's nine. Heal's merge finish (`R/heal.R`,
      `.datom_resolve_manifest_conflict()`) is on the list, as the entry says.
    - The pass-on line was inserted by a script that finds each handler with R's parser
      (`research/task8_insert_pass.R` (removed; in commit `8a93630`), run once; the code-reading test is the lasting record of
      where the line must be). A handler written on one line, such as `error = function(e) NULL`,
      became a braced one.
    - The code-reading test (`tests/testthat/test-credential-handlers.R`) also fails on a `try()`
      around such code (none found), and when `error =` is not the last handler of its
      `tryCatch()`. `reduce()`, `accumulate()`, `detect()` and `some()` are not counted as loops:
      they pass an error through unchanged (checked on purrr 1.2.1).
    - `datom_sync()`'s report is `.datom_inform_sync_credentials()` (message class
      `datom_sync_credentials_stopped`), run by `.datom_pass_credentials(e, on_pass = )`, so the
      handler's first line is still the pass-on call: "Stopped the sync at <table>: the credential
      function failed.", then the tables synced and the ones not attempted.
    - **Checkpoint review** (Claude Code, of `8a93630` and `2538c25`, 2026-12-03): approved. The
      code-reading test was made fail-closed before the purity audit: it flags any `purrr::` call
      around code that can reach the function except the four verbs checked to pass an error
      through (`reduce`, `accumulate`, `detect`, `some`), instead of listing unsafe verbs (the list
      missed `map_if`, `map_at`, `pwalk`, `map2_dbl`, `pmap_chr`); it holds a handler for any class
      a credential failure carries (taken from a real one) to the rule; and it checks
      `withCallingHandlers()` and `rlang::try_fetch()` as well as `tryCatch()`. None of these forms
      exists in datom. Probed with one planted function per form (`research/task8_planted_probes.R` (removed; in commit `b90790c`)):
      `map_if`, `pwalk`, `safely`, `possibly`, `quietly`, a `tryCatch()` handler for `rlang_error`
      and one for `datom_credentials_error`, `withCallingHandlers()` with `error` and with
      `condition`, `rlang::try_fetch()`: each red; the control, with no catching form, green.
    - **Purity audit** (Claude Code, the whole branch against `dev` at `8a93630`, fixes 2026-12-06): no
      blocking bug; the accessor is the only reader of a stored client, every handler around code
      that can reach the function passes the failure on, the nine loops are converted. Six points,
      each verified against the code. (1) The fail-closed code-reading test: already done in
      `b90790c`, after the previous review. The other five in one commit, each probed
      (`research/audit_guard_probes.R` (removed; in commit `3e32666`)): (2) the "Data was migrated from ..." warning fired on every
      write of a governed project, through the write check's read of `ref.json`; that read now
      passes `warn_migrated = FALSE` to `.datom_resolve_ref()` and `.datom_parse_ref()`, and connect
      still warns. (3) A credential function with an argument that has no default was accepted and
      failed at the first request as a login failure; it is refused when the store is built (`...`
      is allowed). (4) The README placeholder `credentials = <your function>` did not parse; it is
      `credentials = my_credentials`, and the snippet test parses the function form too. (5)
      `.datom_git_pull()` ran the floor reset before its remote check; it now runs just after it,
      still before the fetch, so a pull that cannot run changes nothing. (6) A connection's print
      says which component's credentials come from a function: `Credentials (data)`,
      `(governance)` or `(data and governance)`. Suite 6984 -> 7000.
  - `R/credentials.R`: `.datom_pass_credentials(e)`, with its comment: the first line of the
    catch-all, and `error =` stays the last handler.
  - Every error handler the code-reading test finds wrapping code that can reach the credential
    function gains it as the first line of its catch-all: the 31 in 16 files of design section 5
    (counted 2026-11-10), plus any tasks 1-7 add. One is known: from task 3 the entry check reads
    `ref.json` when governance is attached, so the handler around it in heal's merge finish
    (`R/heal.R`) is on the list, though its path-only connection never reaches the read.
    The 9 `purrr` loops become `lapply()` or `vapply()`, each with a comment saying why.
    `.datom_publish_artifacts()` stops at the first artifact on a credential failure.
    `datom_sync()` prints which tables were synced and which were not attempted, then passes the
    failure on.
  - `DESCRIPTION`: `codetools` in Suggests. New code-reading test (R5.7): skipped on CRAN and
    without `codetools`.
  - Tests: the code-reading test; unit tests for the sync message and the publish stop.
  - Guards to probe: one pass-on line removed, one `lapply()` turned back into `purrr::map()` (both
    must redden the code-reading test, AC14).
  - Acceptance: AC14, correctness property 12. Purity audit follows (escalation flag).

- [x] **9. The sweep** (R5.6, R4a.1; AC8, AC11; design section 5)
  - **Done 2026-12-06.** Suite 7000 -> 7671 expectations, 0 failed, 0 skipped, 0 warnings. The sweep
    file takes about 50 s. Guards probed against `credential-sweep`, with a control
    (`research/task9_guard_probes.R` (removed; in commit `d9782ea`); commit message). No new message or doc line tells the user
    to run git. **No command needed a fix**: every credential failure at every storage request
    reached the caller unchanged, and every write re-ran to an uninterrupted run's state, so
    task 8 left nothing for the sweep to find. Differences from the list below:
    - `tests/testthat/test-credential-sweep.R`. 36 entries: the 33 commands, plus a reader's
      `datom_get_conn()`, `datom_write(conn, name = )` and `datom_validate(fix = TRUE)` as entries
      of their own. (Task 9's commit message says 38 and 32; both counts are wrong there.) Each run gets a fresh project (about 0.4 s), with the command's setup done
      before the stand-in goes in, so the count covers the command alone. The read-only commands
      were not given a shared project: the whole file stays under a minute.
    - The stand-in's injection points are found from the namespace: every `.datom_storage_*`
      function that calls a backend function (`.datom_s3_*` or `.datom_local_*`), which is the
      dispatch file's eight plus `.datom_storage_byte_size()` and `.datom_storage_content_hash()`,
      and `.datom_copy_one()`.
    - "Compared with an uninterrupted run" compares what a reader and the next writer see: every
      key in storage, the versions the stored and the committed manifest name, the clone level
      with the remote, and no unfinished datom work. Version ids are content-addressed, so two
      fresh projects agree; commit SHAs and timestamps would not.
    - The sync commands run on the same project without the set, since a product repo refuses
      them. A teammate's clone of the governed project needs a governance clone at the store's
      path (an empty repo with the recorded remote), since datom clones the governance repo
      otherwise and the test's GitHub URL is not real.
    - **Six commands make no storage request in any state tried**, though the call graph says
      they can: `datom_pull()`, `datom_repo_commit()`, `datom_repo_push()` and
      `datom_repo_set_data_store()` (their only path is the repair of a manifest-only merge
      conflict, which reads the clone's copy), `datom_sync_manifest()` (compares input files with
      the committed manifest) and `datom_structure_members()` (documented as pure). They are swept
      all the same, and the test asserts they make none, so a request added to one later fails it
      until it is looked at. Every other entry asserts at least one request.
    - **Checkpoint review** (Claude Code, of `b90790c`, `3e32666` and `d9782ea`, 2026-12-06):
      approved. One record fix, taken: the entry and command counts above. Reminder: the test
      coverage review is flagged before task 11.
  - On the local backend, with governance attached (a local governance store and a planted
    `ref.json`) and a set with members, the storage dispatch functions in `R/utils-storage.R` and
    the three helpers in `R/storage.R` are replaced by a stand-in that raises a real
    `datom_credentials_failed` on the Nth call and records whether it fired. Each command below runs
    with N = 1, 2, 3... until the stand-in does not fire, under the three rules of design section 5.
  - The commands: the 33 exported functions that can reach storage, from datom's call graph
    (`research/condition-handling/exported_reach.R`, run 2026-11-19), less `datom_store_s3()`, whose
    only request is the bucket check, covered in task 7: `datom_add_member()`, `datom_clone()`,
    `datom_fetch_member()`, `datom_get_conn()`, `datom_get_lineage()`, `datom_get_parents()`,
    `datom_get_set()`, `datom_history()`, `datom_init_repo()`, `datom_list()`, `datom_member()`,
    `datom_parent()`, `datom_projects()`, `datom_pull()`, `datom_read()`,
    `datom_repo_attach_governance()`, `datom_repo_commit()`, `datom_repo_push()`,
    `datom_repo_set_data_store()`, `datom_status()`, `datom_storage_copy()`,
    `datom_storage_delete_prefix()`, `datom_storage_list()`, `datom_storage_read_json()`,
    `datom_storage_verify()`, `datom_structure_members()`, `datom_summary()`, `datom_sync()`,
    `datom_sync_manifest()`, `datom_update_members()`, `datom_validate()`, `datom_write()`,
    `datom_write_set()`. A list check walks the call graph of the loaded namespace (the roots: the
    `.datom_storage_*` functions and the three helpers, found with `ls(ns)`, not by reading
    `R/utils-storage.R`, absent under `R CMD check`) and fails if an exported function that reaches
    storage is missing from the list; it skips without `codetools`.
  - Runtime and skips: measured 2026-11-19, a test project is set up in about 0.1 s and a write
    takes about 0.1 s with 9 storage calls, so the sweep should take 1-2 minutes. Skipped on CRAN.
    If it passes 3 minutes, the read-only commands share one test project each, since a failed read
    changes nothing.
  - For `datom_write()`, `datom_write_set()`, `datom_sync()` and `datom_validate(fix = TRUE)`, the
    same call is re-run with the stand-in removed, and the clone, the git remote and storage are
    compared with an uninterrupted run.
  - Guard to probe: one handler's pass-on line removed reddens the sweep for a command that reaches
    it; the list check reddens when one command is dropped.
  - Acceptance: AC8, AC11, correctness properties 6 and 7.

- [x] **10. Documentation** (R6; R4b's documented rows)
  - **Done 2026-12-06.** Suite 7671 expectations, unchanged. `R CMD check` without tests: 0
    errors, 0 warnings, 0 notes. Differences from the list below:
    - **The writer floor's shared explanation is on `?datom_write`** ("Which datom may write to a
      repo", two short paragraphs, with R3.8's split by release), and each command that raises or
      checks it has one line pointing there: `?datom_init_repo`, `?datom_write_set`,
      `?datom_sync`, `?datom_validate`, `?datom_repo_set_data_store`, `?datom_repo_commit` (with
      the earlier pull, from task 4's review), `?datom_repo_push`,
      `?datom_repo_attach_governance`. The refusal itself does not point at `?datom_schema`, which
      is about formats, so the floor was not put there.
    - **R4b's documented rows**: the credential ones (FM2-FM4, FM7-FM14, FM16) are in
      `?datom_store_s3`'s "Credentials" and "When credentials run out or leak"; the location ones
      (FM17, FM18) in `?datom_get_conn`'s "The server address" and `?datom_repo_set_data_store`;
      the floor ones (FM19-FM21) in `?datom_write`'s section. FM7 was already there from task 1.
    - The keychain example is a code block in the "Credentials" section, not in `@examples`, so
      the examples need no `keyring`; the runnable example reads two environment variables inside
      the function, with `validate = FALSE`.
    - **One new doc line tells the user to run git**: decision F's `NEWS.md` entry ("then commit
      and push it"). It was decided before the rule against such lines, and is in #143's list;
      raised at this task's checkpoint.
    - The `.github/copilot-instructions.md` example under "Functional over loops" became a
      `purrr::map_chr()` over plain data, with a note pointing at the new "Don'ts" line.
    - **Checkpoint review** (Claude Code, of `d6195dd`, 2026-12-06): approved after two docs fixes,
      both verified and taken in one commit. (1) FM19's read half: a reader on datom before 0.3.0
      ignores a recorded `endpoint` and can read the old copy after a move that kept the bucket
      name; now in `NEWS.md` (upgrade readers too, before governance moves data to another
      service) and `?datom_get_conn`. (2) AC9 as written: "When credentials run out or leak" in
      `?datom_store_s3` ends with a bullet pointing at where FM17-FM21 are documented. Suite 7671,
      unchanged; `R CMD check` without tests clean. The owner's answer on decision F's git line was
      not given; the line stays, as the checkpoint's default said.
  - `?datom_store_s3` and `?datom_store_s3_creds`: `credentials`, the returned list, a keychain
    (`keyring`) example function written self-contained, the credential rule in plain words; the
    `endpoint` argument and its notes on S3-compatible services; the section "When credentials run
    out or leak", covering every row of R4b marked documented; the trade-off between the two forms
    and `usethis::use_blank_slate()`.
  - `?datom_repo_set_data_store`: the approval of R3.6, and the replacement as a set. The help of
    each command that raises the floor says so, and of each command that commits or pushes that it
    checks it.
  - `NEWS.md`, in R6.4's order: the four breaking changes with what to do instead, and under them
    one line for an S3-compatible project made before 0.3.0 (decision F: add `endpoint: <url>`
    under `storage.data` in `.datom/project.yaml`, then commit and push); the writer floor, with
    R3.8's table in a sentence each; the credential function, the endpoint on the store, the
    agreement check before writes. The #155 entry's pointer "`endpoint` in `?datom_get_conn`"
    becomes `?datom_store_s3`, where the argument has been since task 1.
  - `dev/engineering-notes.md`: the credential case added to "Two ways a condition's class silently
    disappears", and the note beside the writer floor (R6.7). `.github/copilot-instructions.md`: the
    line in "Don'ts" (R6.6, decision 15), and the three places that now contradict it: "No for loops
    (use purrr)" under "Don'ts", "`purrr::` for iteration" under "Packages to Use", and the
    "Functional over loops" example `purrr::map(tables, .datom_sync_one)`, a `purrr` loop over a
    function that reaches storage.
  - Added by task 4's checkpoint review: `datom_repo_commit()` now pulls before it commits. Local
    changes that clash with incoming commits stop it before the commit, with the "pull blocked"
    message, where before the clash came up as a merge conflict at the push, after the commit. Its
    help says it pulls first, beside R6.5's line that it checks the floor. And the engineering note
    beside the writer floor is titled exactly "The writer floor": the comment at
    `.datom_min_writer_version` in `R/forward-compat.R` points at that title.
  - Acceptance: AC9's documented half; `devtools::check()` clean of documentation notes.

- [x] **11. End to end, and spec completion** (conventions items 5 and 7)
  - **Done 2026-12-07.** `dev/e2e-solo-local.R` (agent): `SOLO_E2E_RESULT: SUCCESS`, GitHub repo
    deleted at teardown. `dev/e2e-solo-s3.R` (owner, 2026-12-07, wrong keys planted in the
    environment in both runs): `SOLO_E2E_S3_RESULT: SUCCESS (keys passed directly)` and
    `SOLO_E2E_S3_RESULT: SUCCESS (credential function, called 4 times)`; teardown removed the
    GitHub repo and 17 S3 objects each time. Harvested: R4b's table with each guard's test file
    into `dev/engineering-notes.md` ("S3 credentials and the data location: failure modes and
    their guards"); the store's credential forms, the client accessor, the address rule, the
    location check and the writer floor into `dev/datom_specification.md`; the location route
    and a new "Given a storage request, get an S3 client" card into `dev/datom_pathways.md`. The
    datom-py parity issue is drafted (`research/datom-py-parity-issue-draft.md`), to file with the owner's ok. `devtools::check()` with tests: 0 errors, 0 warnings, 0 notes.
  - **CI on PR #161**: the noSuggests job failed on one test in `test-conn.R` that reaches git
    through `datom_get_conn()` with no `skip_if_no_git2r()` (fixed, `4558f90`); the coverage
    workflow failed on the code-reading test, since covr wraps every statement of every function
    in its counter, so no handler starts with the pass-on line; it skips under covr (`16b2fdf`).
  - **PR review** (Claude Code, of `16b2fdf`): approved to merge after a docs-only cleanup, taken
    in one commit: four stale entries in `dev/engineering-notes.md` (how `ref.json` is read, how a
    move is detected, the write-time check, where a client comes from); the datomanager docs'
    references to `.datom_check_ref_current()`, the clone-first read and `datom_get_conn(endpoint
    = )`; the datom-py draft saved under `research/`; and, optional, `dev/e2e-solo-s3.R` puts the
    environment back if it stops before its main block (checked by forcing a stop at the store
    build). Merge with a merge commit, not a squash: commits are cited by id here.
  - **Test coverage review, before this task** (Claude Code, of `0851341`, 2026-12-06): every
    guarded failure mode in R4b, design section 10's two extra rows and the 14 correctness
    properties have tests that check the right behaviour; none is missing. AC10 was short of seven
    probes, now run (`research/coverage_review_probes.R`, each alone against its own test file,
    with a control that reddened nothing; tree restored):
    | Guard | Probe | Reddened |
    |---|---|---|
    | Keys got before the bucket check's handler | got inside a handler that rewords them | "a credential failure at the bucket check reaches the caller as itself" |
    | The function's error labelled `datom_credentials_failed` (AC3) | raw error let through | that test, and the bucket-check test |
    | No call at construction with `validate = FALSE` (AC5) | called anyway | "validate = FALSE calls the function at the first request" and 6 others |
    | No call in `datom_store_s3_creds()` (AC5) | called there | its either/or test, and the DD1 rebuild test |
    | No key in a saved store or connection (FM10, AC6) | the connection carries the held keys | "serialised and saved ... hold no key", and the no-client test |
    | The sweep's re-run comparison (FM3, AC8) | a write's re-run skips heal's publish | `datom_write()`'s sweep: the re-run after failure 10 named other stored versions |
    | The connection carries its function (FM12) | it drops `credentials` | the fresh-R-process test, and 11 others |
    | DD1's address for the function form | the client built at a fixed address | "a function-form connection rebuilt at ref.json's location builds its client there" |

    Traceability: this spec's AC1-AC7, AC14 and AC15 now name their main tests, qualified as
    "(s3cf ACn)" because datom-sets' ids appear in older tests.
  - The test coverage review (escalation flag), before anything below.
  - `dev/e2e-solo-local.R`, run by the agent.
  - `dev/e2e-solo-s3.R`, run by the owner in two modes (owner, decision B, 2026-11-19): keys passed
    directly, as today, and `DATOM_E2E_CREDENTIALS=function`, where the store is built from a
    credential function.
    - The script reads the owner's real keys first, `AWS_SESSION_TOKEN` included when it is set
      (single sign-on keys need it), then plants a wrong key in `AWS_ACCESS_KEY_ID` (and
      `AWS_SECRET_ACCESS_KEY`, and `AWS_SESSION_TOKEN` when one was set) for the whole run, in both
      modes, to show on real S3 that a planted key never signs a request.
    - The function returns the real keys with an `expiration` 15 minutes and 10 seconds after each
      call. datom renews once 15 minutes or less are left, so about 10 seconds later the function is
      due again. The run waits until at least 10 seconds have passed since the first call before its
      last storage request, then asserts the function was called more than once. No real
      short-lived keys are needed: datom renews by the stated `expiration`, and AWS never sees it.
    - `dev/dev-sandbox.R`: `sandbox_store()` keeps its environment-variable defaults, which
      `dev/e2e-sets-s3.R` relies on, and gains a `session_token` argument (it has none today) and
      a way to build the function-form store; `dev/e2e-solo-s3.R` passes the keys it read
      explicitly. The storage wipe used before init
      and at teardown gets its client through `.datom_s3_get_client()` on a storage-only connection,
      not `.datom_s3_client()` with the store's key fields: those are empty for a function-built
      store, and `.datom_s3_client()` refuses an empty key, so the wipe would stop with "cleanup
      failed" and leave objects behind. (`datom_storage_delete_prefix(conn)` cannot serve: the
      first wipe runs before init, with no connection.)
    - The result line names the mode, e.g. `SOLO_E2E_S3_RESULT: SUCCESS (credential function,
      called 3 times)`; the owner sends both lines back.
    - Not covered end to end: governance, the location check and an S3-compatible server, which
      unit tests cover. No end-to-end script has had governance since `ref.json` moved to
      datomanager, and no MinIO server is assumed.
  - Spec completion: R4b's table into `dev/engineering-notes.md`; API and design into
    `dev/datom_specification.md` and `dev/datom_pathways.md` (the location routes); the
    `dev/README.md` Active Specs line; parity points for datom-py drafted as an issue there (filed
    with the owner's ok); the PR into `dev`.
  - Acceptance: both end-to-end runs pass; `devtools::check()` is clean; the PR is open.
