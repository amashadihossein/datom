# Tasks -- the version id from values, exact custom metadata, and text

## Where things stand

**Issues**: [#98](https://github.com/amashadihossein/datom/issues/98),
[#157](https://github.com/amashadihossein/datom/issues/157),
[#169](https://github.com/amashadihossein/datom/issues/169). Filed from this spec, not part of it:
[#171](https://github.com/amashadihossein/datom/issues/171).

**Branch**: `spec/version-id`, cut from `dev` at `4932cd9`. One PR into `dev`, merged with a merge
commit (task commits are cited here): draft
[#172](https://github.com/amashadihossein/datom/pull/172). For 0.3.0, before its release.

**Tier**: 3. One commit per task. **Full suite before every commit**, count in the message; the
count must not drop unless the message names each removed or changed test and why. Each new guard is
probed once against its own test file, result in the commit message. A task that adds an `R/` file
adds its line to `tests/testthat/layering/blocks.txt` and runs `Rscript dev/map.R` in the same
commit; the layering test passes with `allowed-calls.txt` empty after every task. A task that
changes roxygen regenerates `man/` in the same commit. **Checkpoint after every task**: post what
shipped and wait for the owner's go-ahead. **CI**: the draft PR opens after task 2; the head commit
message of tasks 3, 4 and 6 carries `[skip ci]`, so CI runs at tasks 2, 5 and 7.

**Test baseline**: 9956 expectations, 0 failed, 0 skipped (`dev` at `4932cd9`, re-measured at the
start of task 1).

**Test count**: 10531 expectations, 0 failed, 0 skipped, at task 7's commit (10524 after task 6).

**Status**: requirements and design approved by the owner on 2026-12-24; task list approved the
same day with the changes of its review (`reviews.md`). Tasks 1-6 done, reviewed and approved.
Purity audit and test coverage review done on 2026-12-24 and recorded in `reviews.md`; no package
behaviour changed.

**Task 7**: docs, NEWS and the two reviews' points are committed. The offline end-to-end scripts
and `devtools::check()` passed. CI passed on `9bf9c42`, every job. Of the S3 scripts, the owner
reports `dev/e2e-solo-s3.R` (both modes) and `dev/e2e-sets-s3.R` passed (2026-12-25).
`dev/e2e-vignettes-s3.R` stopped on an article's company-GitHub example, which it now skips.
**Open**: the owner re-runs that script, which also confirms the articles' version ids on S3. Then
spec completion in a further commit: `dev/history.md`, `dev/README.md`, this task ticked, the PR
marked ready.

**Tools**: the full-suite runner and the guard-probe harness are in `research/tools/`. Review
handoffs marked private are not copied into this repo.

## The yardstick for every review

A finding names its scenario.

| # | Scenario | How often | What datom does |
|---|---|---|---|
| S1 | A write with no custom metadata | Almost always | The same files as today, plus `version_algo`; the id comes from the values |
| S2 | A write with custom metadata (numbers, named vectors) | Common | Stored as given, numbers exactly; two different values never share a version |
| S3 | A laptop and CI rebuild the same outputs | dpacker's QC | The same ids, whatever the locale, the order of parents or the spelling of a number |
| S4 | A project written by an earlier `dev` build | The owner's own repos | One new version per artifact at its next write; older versions still read |
| S5 | A project written by 0.2.0 | Released users | Reads and validates; never written |
| S6 | A Latin-1 CSV, or a `C` session | Occasional | Refused naming the place, or stored as given; never damaged |
| S7 | Metadata holding a date-time, a classed value or a database count | Occasional | Refused naming the place and the way out, with nothing changed |
| S8 | A write interrupted and re-run | Rare | The id computed from the clone is the one recorded, so it finishes |
| S9 | A repo holding a method from a newer datom | None yet | Refused at the door, with its own class |
| S10 | datom-py reading the store | Always for Python users | Unchanged; it computes no id |

**Reviews**: each task gets one review at its checkpoint (owner's practice); findings in one list,
each naming its scenario, recorded in `reviews.md`.

**Model escalation flags (set at planning)**:

- **Independent review of task 5** before task 6: a mistake there is a wrong version id that no
  later check notices.
- **Purity audit after task 6**: every place that computes an id or writes a metadata document,
  read against the code rather than the design.
- **Test coverage review before task 7**: every acceptance criterion against the tests that exist,
  and every guard watched going red.

**Tasks known to change existing tests**: 3 (the `test-member.R` test that pins that the parents
validator accepts `NA`), 5 (the field lists in `test-read-write.R`, `test-write-set.R` and
`test-utils-sha.R`, two pinned ids in `test-utils-sha.R`, a one-element list in
`test-version-commit.R`). Tasks 1, 2 and 4 are expected to change none.

## Tasks

- [x] **1. Refusals keep their class and messages their words** (R7.4, R12.9, R9; design pieces 1,
  5, 7)
  - `R/utf8-text.R` (new): `.datom_readable()`, `.datom_cli_literal()`.
  - `R/write-steps.R`: both loops in `.datom_check_write_documents()` use `lapply()`.
  - `R/hashable.R`, `R/utils-sha.R`: one helper, `.datom_column_bullet()`, for the line of both
    refusals.
  - Every other message that takes text datom did not write: `sync.R`, `repo.R`, `repo-switch.R`,
    `utils-git.R`, `pull-push.R`, `utils-gov.R`, `utils-sha.R`, `set.R`, `heal.R`, `write-steps.R`;
    `ref.R` uses the helper.
  - `R/repo.R`: the first manifest's `updated_at` in UTC. `DESCRIPTION`: `arrow (>= 17.0.0)`.
  - Tests (`test-message-text.R`): one per place; an unknown field and a newer format reach the
    caller with their own class (`inherit = FALSE`); the stamp with a non-UTC time zone.
  - Probes: each change removed alone.
  - Acceptance: AC14 (the two classes that exist today), AC15 (all but metadata names), AC8 (the
    stamp).

- [x] **2. Text, and the git identity** (R12; design piece 1)
  - `R/utf8-text.R`: `.datom_text_lost()`, the way-out wording, `.datom_check_message_text()`.
  - `R/hashable.R`, `R/utils-sha.R`: `.datom_table_recourse()`, the text advice, the class on the
    refusal; lost text refused in parent and lineage fields.
  - `R/set.R`, `R/utils-validate.R`: the tidy steps leave lost text; the tag check refuses it.
  - `R/read_write.R`, `R/set.R`: `message` checked.
  - `R/utils-git.R`: `.datom_git_signature()` (R12.10).
  - `R/utils-local.R`, `R/utils-s3.R`, `R/version-commit.R`: the writing and reading lines.
  - Found while building, in scope by R12.1 and R12.2: a hand-built member record's `id` fields are
    checked too (`R/member.R`), and the data hash took an accented value's bytes in the session's
    encoding (`.datom_encode_character()` and `dev/datom_cv1_reference.R`, `useBytes = TRUE`).
  - Metadata values and names are refused in task 4, where their check is written.
  - Tests: one per place except metadata, with the class and nothing changed; stored bytes compared;
    under a `C` locale, table text, column names, metadata, tags and `message` stored as given, with
    the same ids and an identical re-write reporting none; the S3 read through a mocked client; the
    identity table of the review in both locales; a Latin-1 CSV through `datom_sync()` with both
    values of `continue_on_error`, the column named as written.
  - Probes: each check alone; each of the four lines; the identity test.
  - After this task, open a draft PR into `dev` (owner's ok at the checkpoint), so every later push
    runs the Windows job.
  - Acceptance: AC12 (all places but metadata), AC13, AC16.

- [x] **3. One version for one meaning, and missing names and parent fields** (R13, R14; design
  pieces 1, 6)
  - `R/read_write.R`: in `datom_write()`, empty `parents` is none, then validate, sort, derive the
    lineage, drop identical records; `.datom_build_metadata()` treats an empty `metadata` list as
    none.
  - `R/hashable.R`: a column named `NA` refused in `.datom_table_recourse()`.
  - `R/utils-sha.R`: `NA` refused in parent and lineage fields; every lineage field non-empty text
    (open point E).
  - Tests: parents reversed, repeated and empty, and each empty `metadata` spelling, give no new
    version; the lineage recompute of `source-lineage.Rmd` still equals the record;
    `datom_get_parents()` returns the sorted order; `NA` column through `datom_write()` and
    `datom_check_hashable()`; `NA` in each field, naming entry and field; a non-text extra lineage
    field refused and a text one kept; the `test-member.R` test turned round.
  - Probes: the sort, the dedupe, each empty rule, each `NA` check, the extra-field rule, each alone.
  - Acceptance: AC17, AC18.
  - Found while building, in scope by R4.4 and R13: recorded parent and lineage values are plain
    strings (`as.character()`), since a named or classed one would differ between memory and file;
    the sort keys are converted to UTF-8 first, since a radix sort compares a Latin-1 string by its
    Latin-1 bytes. An extra lineage field is one string: a vector of strings is refused.

- [x] **3a. Set tags ordered by their UTF-8 bytes** (R12.11; added 2026-12-24, decision 12)
  - `R/hashable-set.R`, `dev/datom_sv1_reference.R`: convert before both radix sorts.
  - `R/set.R`: the three tag tidy sorts too, so one `data_sha` has one spelling in the file (a
    revert rewrites the clone's file and reuses the stored object).
  - Tests: mixed marks give the UTF-8 hash, in package and reference; a set written and written
    back records nothing, and its file holds one order. Probes: each conversion alone.
  - Acceptance: AC20.

- [x] **4. Custom metadata to plain values, and exact numbers** (R3, R4.1-R4.3; design pieces 2, 3)
  - `R/custom-metadata.R` (new), replacing `.datom_check_custom_storable()` and
    `.datom_unstorable_paths()`; listed in `.kiro/steering/notes-documents.md`.
  - `R/json-write.R` (new); used by `.datom_write_metadata_local()` (`useBytes = TRUE`),
    `.datom_local_write_json()` and `.datom_s3_write_json()`.
  - Tests: every accepted kind read back as R3.3 says; every refusal with its class and place and
    nothing written, `integer64` naming `library(bit64)` before `as.numeric()`; `strptime()` and
    `packageVersion()` values return; unreadable text in a value and a name; a name holding braces;
    numbers bit-identical from clone and storage, `0.05` as `0.05`, `-0` as `0`; a document with no
    custom numbers written byte for byte as `write_json()` wrote it.
  - Probes: each refusal, the date range, the `-0` step, the exact writer in each of its three
    places, `useBytes`.
  - Added at the owner's review of task 3: a lineage field with no name or a repeated one is
    refused (R14.3, decision 13).
  - Acceptance: AC3, AC4, AC12 (metadata), AC15 (metadata names), AC18 (lineage names).
  - Found while building: `Date` and factor are accepted as exactly those classes; a whole
    number in memory and the integer it reads back as give the same id by today's recipe, so no
    number is converted to match.

- [x] **5. `datom-mv1`** (R1, R2, R5, R7.1-R7.3, R8; design pieces 4, 5)
  - `R/hashable-metadata.R` (new), listed in `.kiro/steering/notes-identity.md`. Keys are converted
    to UTF-8 before they are sorted, as the reference does (extra lineage field names are not
    converted earlier).
  - `R/utils-sha.R`: the dispatch, `.datom_version_algo`, `version_algo` excluded from identity.
  - `R/read_write.R`, `R/write-steps.R`: both builders write it.
  - `R/forward-compat.R`, `R/write-steps.R`: the check at the door. `R/heal.R`: the fallback.
    `R/version-commit.R`: `simplifyVector = FALSE`.
  - `tests/testthat/fixtures/`: `mv1_vectors.json`, copied byte for byte (hashes compared, in the
    commit message). `dev/`: the R reference as is, the Python reference reading the JSON. The parity
    workflow runs both.
  - Tests: 35 of 35; an unknown method refused on every write route (data, name-only, repair, set,
    sync, after a pull) with `inherit = FALSE` and nothing changed; `datom_validate()` falls back;
    documents with no `version_algo` keep today's ids.
  - Probes: each dispatch branch, the door check, the fallback, the commit lookup.
  - Acceptance: AC1, AC2, AC8 (format 2, floor `0.3.0`), AC9, AC14 (unknown method).
  - Added with it: a line at the end of `tests/testthat/setup.R`, so a test that mocks
    `requireNamespace()` cannot make rlang decide there is no `cli` (owner, at the review of
    task 4).
  - Built as: the references are `dev/datom_mv1_reference.R` and `.py`, named like their
    siblings; the encoder refuses with the class `datom_mv1_unencodable`.

- [x] **6. The id on every trip, and projects written before** (R4.4, R6, R10.2-R10.4, R10.7)
  - Tests: memory, clone, storage and git agree for every accepted kind of value, for a set, for an
    imported table with lineage and a derived table with parents, then again under a `C` locale; one
    write with hundreds of generated values; a project written without `version_algo` gets one new
    version per artifact and keeps its old ones; every row of "What happens today" through a real
    write.
  - A script in `research/` writes a project with released 0.2.0 and reads and validates it with
    this build.
  - Added at the review of task 5: an earlier build's half-done write is finished under its old
    id, then recorded once more, then nothing; the 0.2.0 script also checks that a write is
    refused with `datom_no_publish_branch` and changes nothing.
  - Acceptance: AC5, AC6, AC7, AC13 (ids across locales), AC19.
  - Built as: `test-id-round-trip.R`, `test-earlier-projects.R`, and the rows of the custom
    metadata table at the end of `test-custom-metadata.R` (the text rows and the design review's
    rows are in `test-utf8-text.R`, `test-one-version.R` and `test-message-text.R`). The script is
    `research/earlier-projects.R`: released 0.2.0, and the dev build at `4932cd9` for the
    half-done write; 25 checks passed on 2026-12-24.

- [ ] **7. Docs, end to end, and completion** (R11)
  - `?datom_write`, `?datom_sync`, `?datom_check_hashable`, `?datom_get_parents` (sorted order); the vignettes R11 names; `NEWS.md`;
    `dev/datom_specification.md`; the notes in `dev/notes/` and their index; "no pathway impact".
  - NEWS, found in task 6: a set moves to its members' new versions with `datom_sync()` followed
    by `datom_write_set()`; the sync alone saves nothing.
  - The `dev/e2e-*.R` scripts (the S3 ones with the owner's credentials); `devtools::check()`.
  - Spec completion: `dev/history.md`, `dev/README.md`, the PR marked ready.
  - Acceptance: AC10, AC11.
  - From the coverage review: skips for a Latin-1 session and that run in `dev/releasing.md`;
    tests for the byte order of names, a `C` session's set labels and wrongly marked text;
    `dev/e2e-solo-s3.R` reads custom metadata back from S3; R7.3 and AC14 reworded.
  - Found while writing the docs: the version ids printed in `vignette("start-on-s3")`,
    `vignette("citable-sets")` and `vignette("serve-set-python")` were those of the earlier
    method; replaced with the ones an offline run of the two articles prints.
  - No pathway impact (`dev/datom_pathways.md`): a field is added, no route changes.
