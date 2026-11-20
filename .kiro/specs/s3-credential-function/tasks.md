# Tasks -- S3 credential function

**Issue**: [#134](https://github.com/amashadihossein/datom/issues/134), part 3b.
**Branch**: `spec/s3-credential-function`, cut from `dev` at `347a403`; `dev` merged in at `c539516`
(still `dev`'s tip on 2026-11-12). PRs into `dev`.
**Tier**: 3. One commit per task. **Full suite before every commit**, count in the message. The count
must not drop unless the commit message names each removed or changed test and why (tasks 1, 2 and
6 change tests that assert today's endpoint argument, location handling and client fields). Each new
guard is probed once against its own test file (conventions item 2a), result in the commit message.
Every task that adds or removes an argument updates its roxygen and regenerates `man/` in the same
commit. **Checkpoint after every task**: post what shipped and wait for the owner's go-ahead.
**Test baseline**: 6354 expectations, 0 failed, 0 skipped (`devtools::test()` after merging `dev` at
`c539516`, 2026-11-10). Re-measured at the start of task 1.
**Order**: 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7 -> 8 -> 9 -> 10 -> 11. Tasks 1-5 change code that exists
today; tasks 6-9 build on one another. Every commit leaves the package working: task 6 routes every
client through one function before task 7 gives function-built connections a way through it.
**Model escalation flags (set at planning; design section 12):**
- **Design spot-check**: done, review 10 (design section 14).
- **Purity audit after task 8**: tasks 6-8 touch 19 client uses, 31 handlers and 9 loops across
  16 files.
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
2026-11-12 and amended the same day (design section 14, "Found while planning the tasks"). **Task
list drafted 2026-11-12, waiting for the owner's review.**

Open point for the owner (default in brackets):

- **The end-to-end run on real S3 (task 11).** [`dev/e2e-solo-s3.R` gains a mode that builds the
  store from a credential function reading the owner's keys, with an `expiration` just over 15
  minutes away so the function is called again during the run, and a wrong key planted in
  `AWS_ACCESS_KEY_ID` for the whole run. The owner runs it in both modes. Governance, the location
  check and an S3-compatible server are covered by unit tests only: no end-to-end script has
  governance since `ref.json` moved to datomanager, and no MinIO server is assumed.]

## Tasks

- [ ] **1. The endpoint on the store, and an explicit address for every client** (R1.1's
  `endpoint`, R1.2, R3.4, R3.5; decisions 2, 10, 12; design sections 3 and 6)
  - `R/store.R`: `datom_store_s3()` gains `endpoint` after `validate` (task 7 adds `credentials`
    after it), calls `.datom_s3_check_address()` before anything else that needs the address, and
    checks the bucket at the store's address. `.datom_validate_s3_store()` takes a client built by
    `.datom_s3_client()` instead of building its own. `print.datom_store_s3()` shows the endpoint
    when there is one.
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
    from `ref.json` goes through `.datom_s3_check_address()` at connect (the region rule only until
    task 2 gives `ref.json` an endpoint).
  - `R/utils-path.R`: the README snippet shows `endpoint =` when the store has one.
  - Tests: both address branches and the virtual-host flag; each region group accepted or refused,
    with and without `endpoint`, at the store and at connect; each variable refused without an
    `endpoint` and ignored with one; `endpoint_url` in a stand-in `~/.aws/config` loses to the
    explicit address (through paws's own resolver, as `research/paws-credentials/probe.R` case H,
    nothing sent); `datom_get_conn(endpoint = )` stops with R's "unused argument"; data and
    governance components with different endpoints each get their own; init with an `endpoint`
    store. The endpoint tests in `test-conn.R` move to the store.
  - Guards to probe: the region rule, the variable refusal, the explicit address, the virtual-host
    flag only for the standard address.
  - Acceptance: AC7; correctness property 2 for a location the store gives.

- [ ] **2. One shape for a location record; `ref.json` records the endpoint; the connection takes
  `ref.json`'s whole location** (R3.4, R3.9; decisions 13, 17; DD1; design sections 3 and 6)
  - `R/ref.R`: new `.datom_location_fields`, `.datom_location_record(store)` and
    `.datom_location_same(a, b)` (a missing field and an empty one equal, through
    `.datom_normalize_prefix()`). `.datom_create_ref()` builds `current` with the record builder;
    `.datom_parse_ref()` reads `endpoint`. `.datom_resolve_data_location()` returns the endpoint and
    decides that the data moved with `.datom_location_same()`, so a move of the endpoint or region
    alone is seen and pulled for.
  - `R/conn.R`: `datom_init_repo()` writes `storage.data` with `.datom_location_record()`. In
    `.datom_get_conn_developer()` and `.datom_get_conn_reader()`, when `ref.json`'s location differs
    from the store's on any field, the connection and its client are built from `ref.json`'s
    location with the store's keys (task 7 adds the function), the branch the credentials-only store
    takes today; the copy of root, prefix and region onto a built connection goes. The developer's
    cross-check of the store against `project.yaml` uses `.datom_location_same()`.
  - `R/repo.R`: `datom_repo_set_data_store()` removes every name in `.datom_location_fields` from
    `storage.data`, then adds `.datom_location_record(new_store)`, keeping any other key (it merged
    with `utils::modifyList()`).
  - Tests: for the same store, the record from `.datom_create_ref()`, from init and from a repoint
    compare equal; a move off MinIO and a move from S3 to a local folder leave no stale `endpoint` or
    `region`; an unknown `storage.data` key survives a repoint; for a keys-form store that names a
    bucket, a `ref.json` differing in endpoint alone (same bucket name), in region alone, and in
    bucket: the connection carries `ref.json`'s location and its client is built at that address
    (design section 10, the DD1 row; the function-form half is task 7's).
  - Guards to probe: the replacement as a set, missing equals empty, move detection by every field,
    the widened rebuild branch.
  - Acceptance: AC16's record half (the approved moves are task 3's), correctness property 13,
    correctness property 2 for a location from `ref.json`.

- [ ] **3. Writes need governance and the data repo to agree; connecting warns; readers are told**
  (R3.6, R3.7; decision 14; FM17, FM18; design section 6)
  - `R/ref.R`: new `.datom_check_location_agrees(conn)`: re-reads `ref.json` from governance
    storage and the clone's `project.yaml`, and stops when either disagrees with the connection, by
    `.datom_location_same()`, naming the locations, reconnecting, and
    `datom_repo_set_data_store(conn, <store for the new location>)`. It replaces
    `.datom_check_ref_current()`, which goes. `.datom_resolve_data_location()` warns instead of
    stopping when `ref.json` and `project.yaml` disagree after its pull. New
    `.datom_note_location_source(location)`: the message, class `datom_location_from_governance`,
    for a location from `ref.json` that is not standard AWS S3.
  - `R/forward-compat.R`: `.datom_check_write_entry()` calls the agreement check when governance is
    attached. `R/read_write.R`, `R/set.R`: `datom_write()` and `datom_write_set()` drop their own
    `.datom_check_ref_current()` call.
  - Tests (R5.8): every write route (a data frame, a name only, the mirror of everything,
    `datom_write_set()`, `datom_sync()` and the publish at its start, `datom_validate(fix = TRUE)`)
    stops before changing anything (snapshot helpers of `helper-interrupt.R`) on a disagreement in
    each of bucket, prefix, region and endpoint, between each pair of the three records; connecting
    warns and connects; after `datom_repo_set_data_store()` the next write goes through; the moves
    of R5.9 (off MinIO, S3 to a local folder, onto MinIO), each approved once, then a write; the
    reader message for an `endpoint` location and a local one from `ref.json`, and none for the
    caller's own store or standard AWS.
  - Guards to probe: the call in the entry check, the warning in place of the stop, the reader
    message's rule.
  - Acceptance: AC12, AC13, AC16, correctness property 11.

- [ ] **4. The writer floor: a fixed `0.3.0`, written at init and by the repoint, checked by every
  command that commits or pushes** (R3.8, R6.7's comment; decisions 16, 18, 19; design section 6)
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
    before changing anything; init writes the constant; the repoint raises an absent and a lower
    floor and keeps a higher one; `datom_repo_commit()`, `datom_repo_attach_governance()` and
    `datom_repo_push()` do not raise; `datom_repo_commit()` with staged files commits exactly them.
  - Guards to probe: each of the four gate calls, the never-lower rule, init's write.
  - Acceptance: AC15 for init, the repoint and the four commands.

- [ ] **5. Writes raise the floor in their own commit; a leftover floor edit is restored at every
  pull** (R3.8, R5.10; decision 19; design sections 6 and 7)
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

- [ ] **6. One way to get an S3 client** (decision 1; FM5; design sections 1, 3 and 5's mechanism 2)
  - `R/credentials.R` (new file): `.datom_s3_get_client(conn)`. In this task it returns
    `conn$client` (keys form, and the tests' fake clients); task 7 adds the function form. Nothing
    changes for users.
  - Every use of a stored client goes through it: the 19 lines in `R/utils-s3.R`, `R/storage.R` and
    `R/ref.R`. The 9 S3 wrappers in `R/utils-s3.R`, `.datom_copy_one()` and
    `.datom_check_data_reachable()` get their client **before** their `tryCatch()`. The
    reachability check's early return stays only for a connection whose client is not a paws client.
    `.datom_storage_byte_size()` and `.datom_storage_content_hash()` go through it.
  - Tests: FM5's source test (no file under `R/` names `$client` or `$gov_client` outside the
    accessor, `new_datom_conn()`, `.datom_build_init_conn()` and `.datom_conn_for()`); with a fake
    client, each wrapper, the reachability check and the copy fetch their client before their
    handler.
  - Guards to probe: the source test (one direct use put back), the order in one wrapper and in the
    reachability check.
  - Acceptance: correctness property 9; the suite passes unchanged apart from the source test.

- [ ] **7. The credential function** (R1.1, R1.3, R2.1-R2.6, R3.1-R3.3, R4; decisions 1, 3-6, 9;
  design sections 1-4)
  - `R/credentials.R`: `.datom_cred_registry`, `.datom_cred_new_id()`, `.datom_cred_keys()`,
    `.datom_cred_call()`, `.datom_check_cred_result()`; `.datom_s3_get_client()` gains the function
    form (renew when 15 minutes or less are left, build a client per request from `conn$region` and
    `conn$endpoint`). Conditions `datom_credentials_failed` and `datom_credentials_invalid`, both
    also `datom_credentials_error`.
  - `R/store.R`: `datom_store_s3()` gains `credentials` after `endpoint`, the either/or rule, and,
    with `validate = TRUE`, the id and the first call before the bucket check's handler.
    `datom_store_s3_creds()` gains `credentials` and makes an id without calling it. Both print
    methods say "Credentials: from a function".
  - `R/conn.R`: `new_datom_conn()` gains `cred_id`, `credentials`, `gov_cred_id`, `gov_credentials`.
    `.datom_build_init_conn()` gives a function-form component its id and function and no client;
    `.datom_conn_for()` carries the governance ones; a connection rebuilt from `ref.json` keeps the
    store's id and function. `R/ref.R`: `.datom_build_gov_resolve_conn()` likewise.
    `R/utils-path.R`: the README snippet shows `credentials = <your function>`.
  - Tests: each refusal of R2.4 and R2.5; the first call at construction with `validate = TRUE`, not
    again for the first request, none with `validate = FALSE` or for `datom_store_s3_creds()`;
    renewal at 15 minutes left and not before (R5.4); R5.2 for both forms and every client (data,
    governance, the bucket check, the governance lookup) with wrong keys in the environment and in
    stand-in `~/.aws` files; the requests are seen at paws's HTTP step (`issue()` in paws.common,
    replaced with `local_mocked_bindings(.package = "paws.common")`, checked 2026-11-12: it receives
    the signed request and nothing is sent), and each test first asserts that step was reached, so a
    change in paws turns it red rather than green; serialised and saved (`.RData`) stores and
    connections hold no key after requests (a marker built at run time); a fresh R and a
    fresh-process worker call the function once; the function form of the DD1 row.
  - Guards to probe: each check in `.datom_check_cred_result()`, the renewal margin, the either/or
    rule, the id lookup, no expiry ever given to paws.
  - Acceptance: AC1, AC2, AC3, AC4, AC5 and AC6; correctness properties 1, 3, 4, 5, 8 and 10.

- [ ] **8. A credential failure reaches the caller as itself** (R2.7, R4a.2, R5.7, R6.6's comments;
  decisions 8, 11, 15; design section 5)
  - `R/credentials.R`: `.datom_pass_credentials(e)`, with its comment: the first line of the
    catch-all, and `error =` stays the last handler.
  - The 31 handlers in 16 files of design section 5 gain it as the first line of their catch-all.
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

- [ ] **9. The sweep** (R5.6, R4a.1; AC8, AC11; design section 5)
  - On the local backend, with governance attached (a local governance store and a planted
    `ref.json`) and a set with members, the storage dispatch functions in `R/utils-storage.R` and
    the three helpers in `R/storage.R` are replaced by a stand-in that raises a real
    `datom_credentials_failed` on the Nth call and records whether it fired. Each command below runs
    with N = 1, 2, 3... until the stand-in does not fire, under the three rules of design section 5.
  - The commands: the 33 exported functions that can reach storage, from datom's call graph
    (`research/condition-handling/exported_reach.R`, run 2026-11-12), less `datom_store_s3()`, whose
    only request is the bucket check, covered in task 7: `datom_add_member()`, `datom_clone()`,
    `datom_fetch_member()`, `datom_get_conn()`, `datom_get_lineage()`, `datom_get_parents()`,
    `datom_get_set()`, `datom_history()`, `datom_init_repo()`, `datom_list()`, `datom_member()`,
    `datom_parent()`, `datom_projects()`, `datom_pull()`, `datom_read()`,
    `datom_repo_attach_governance()`, `datom_repo_commit()`, `datom_repo_push()`,
    `datom_repo_set_data_store()`, `datom_status()`, `datom_storage_copy()`,
    `datom_storage_delete_prefix()`, `datom_storage_list()`, `datom_storage_read_json()`,
    `datom_storage_verify()`, `datom_structure_members()`, `datom_summary()`, `datom_sync()`,
    `datom_sync_manifest()`, `datom_update_members()`, `datom_validate()`, `datom_write()`,
    `datom_write_set()`. The test re-runs the call-graph walk and fails if an exported function that
    reaches storage is missing from its list.
  - For `datom_write()`, `datom_write_set()`, `datom_sync()` and `datom_validate(fix = TRUE)`, the
    same call is re-run with the stand-in removed, and the clone, the git remote and storage are
    compared with an uninterrupted run.
  - Guard to probe: one handler's pass-on line removed reddens the sweep for a command that reaches
    it; the list check reddens when one command is dropped.
  - Acceptance: AC8, AC11, correctness properties 6 and 7.

- [ ] **10. Documentation** (R6; R4b's documented rows)
  - `?datom_store_s3` and `?datom_store_s3_creds`: `credentials`, the returned list, a keychain
    (`keyring`) example function written self-contained, the credential rule in plain words; the
    `endpoint` argument and its notes on S3-compatible services; the section "When credentials run
    out or leak", covering every row of R4b marked documented; the trade-off between the two forms
    and `usethis::use_blank_slate()`.
  - `?datom_repo_set_data_store`: the approval of R3.6, and the replacement as a set. The help of
    each command that raises the floor says so, and of each command that commits or pushes that it
    checks it.
  - `NEWS.md`, in R6.4's order: the four breaking changes with what to do instead; the writer floor,
    with R3.8's table in a sentence each; the credential function, the endpoint on the store, the
    agreement check before writes.
  - `dev/engineering-notes.md`: the credential case added to "Two ways a condition's class silently
    disappears", and the note beside the writer floor (R6.7). `.github/copilot-instructions.md`: the
    line in "Don'ts" (R6.6, decision 15).
  - Acceptance: AC9's documented half; `devtools::check()` clean of documentation notes.

- [ ] **11. End to end, and spec completion** (conventions items 5 and 7)
  - The test coverage review (escalation flag), before anything below.
  - `dev/e2e-solo-local.R`, run by the agent; `dev/e2e-solo-s3.R` as settled in the open point
    above, run by the owner.
  - Spec completion: R4b's table into `dev/engineering-notes.md`; API and design into
    `dev/datom_specification.md` and `dev/datom_pathways.md` (the location routes); the
    `dev/README.md` Active Specs line; parity points for datom-py drafted as an issue there (filed
    with the owner's ok); the PR into `dev`.
  - Acceptance: both end-to-end runs pass; `devtools::check()` is clean; the PR is open.
