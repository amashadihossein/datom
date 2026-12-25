# Reviews -- version-id

## Review of `fe9e4b2` (requirements)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-24-review-version-id-requirements/` (2026-12-24), code read and
run at `4932cd9`. **Verdict: good**; fold in its points and go on to the design. The review carries
the owner's approval (2026-12-24) of a text rule for metadata and text in tables. Set tags and
`message` are the reviewer's additions to it, which the owner was told of; the owner's instruction to
record the rule as decision 4 settles all of it. Open points A to C are settled.

**Re-run here** (2026-12-24, R 4.5.2, jsonlite 2.0.0, macOS): `text_rule.R` in a UTF-8 and a `C`
session (both self-checks pass); `text_survey.R` in all three sessions; probes for Latin-1-marked
text, the git author name, a Latin-1 CSV through `datom_sync()`, the door's error classes, the
brace names, the values of point 3, and pyarrow on a Latin-1 string; the four encoding lines in a
scratch worktree. Scripts in `research/requirements-review/`. Not re-run: "What I checked, and
holds" (builds against each other, all Unicode characters, speed, the suite on a patched copy), and
anything on Linux or Windows.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A rule for text: refuse what R cannot turn into UTF-8, store the rest as given in any session | Accepted: owner decision 4, R12, issue [#169](https://github.com/amashadihossein/datom/issues/169). Its table reproduced, with Python's `UnicodeDecodeError` on a stored Latin-1 value and R's sort refusing by the order of the values | Three parts left out, below |
| 1a | In a `C` session, marked text reaches local storage as `caf<U+00E9>` | True on Linux and when the locale is switched inside a running session. On macOS, a session **started** with `LC_ALL=C` writes `caf'e`, which looks like ordinary text, and `text_survey.R` then reports "as given" (it looks for `caf<`). Tests compare bytes | Yes |
| 1b | "Artifact and project names allow only plain letters, so nothing else needs the rule" | **Wrong, left out.** A write also stores the git author name and email in `version_history.json`. A Latin-1 `user.name` stops a write with `input string 1 is invalid UTF-8` after the data file is uploaded; in a `C` session a UTF-8 name is stored as `Jos<c3><a9>`. R12 covers it; open point D. The manifest holds only names, hashes, counts and dates, and the other `message` arguments go only into git commits | Yes |
| 1c | Four lines so that good text survives: `useBytes` in the local JSON write; mark UTF-8 on text read from S3, from a git commit, and the author's name | Three accepted. With all four, every `C`-session probe stores text as given and an identical write reports no change. **The author line is wrong as written and left out**: it marks the bytes UTF-8 without testing them, so in a `C` session a Latin-1 name, which writes today, stops the write partway with a `version_history.json` that does not parse. The name is tested first | Yes |
| 1d | Messages do not show column names with braces as written (`R/utils-sha.R`, `R/hashable.R`) | Confirmed by a run. Fixed with R12 | No |
| 2 | Refuse an unknown method at the door rather than rely on the writer floor; the door's two `purrr` loops lose a refusal's class | Accepted: R7.3 and R7.4. Confirmed: `datom_vocabulary_unknown` and `datom_schema_unsupported` both reach the caller as `purrr_error_indexed` today | No |
| 3 | Values R3 did not settle: empty values, dates outside 1000-9999, `-0`, `integer64` | Accepted: R3.2-R3.4. Confirmed: `toJSON(-0)` writes `-0`, which reads back as `0`; both `integer64` traps. On this Mac year 99 prints `0099`; that Linux drops the zeros rests on `?strptime` | No |
| 4 | R3.7 said "before any hashing"; R10.3 asked for an imported table with parents | Both wrong, corrected: `datom_write()` hashes the data before it builds the metadata, and datom never writes an imported table with parents | No |
| 5 | Open points A (classed text), B (Python in CI), C (shared reader case) | Decisions 5-7 | No |
| 6 | Docs: names are part of the value; where the text rule goes | Accepted: R11. Confirmed that `tools::md5sum()` returns a named value | No |
| 7 | `prototype.diff` pastes a place into its refusal's text | Confirmed from the diff. R3.5 passes places as data | No |

**Found while checking**: the refusal of `datom_repo_switch()` does not show a file name holding
braces as written either. Raised with the owner; fixed with R12.9.

## Review of `db27820` (design)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-24-review-version-id-design/` (2026-12-24), code read and run
at `4932cd9`. **Verdict: good**, approved with its changes; it carries the owner's answers to the
three questions of 2026-12-24 and his rule for scope: keep what gets harder once 0.3.0 is out
(anything that changes a version id, a stored file, or what a write accepts), and file the rest.
**The owner approved the requirements and the design with these changes.**

**Re-run here** (2026-12-24, R 4.5.2, jsonlite 2.0.0, macOS): `spellings.R`; `author.R`; in a
scratch worktree, the identity change (`author.R` in both sessions), the parent and empty-value
changes (`spellings.R`) and the `datom_sync()` line; `sweep.R`; set spellings; released `v0.2.0`
for `integer64`. Scripts in `research/design-review/`. Not re-run: the reviewer's copy of the
design layout, its suite run and its column-label check.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A git name or email that is not UTF-8 counts as missing; the test sits in `.datom_git_signature()` | Accepted, decision 8 (R12.10), closing point D. Its table reproduced in both sessions. Confirmed that the history writer turns any error from `.datom_git_author()` into `"unknown"`, so the design's refusal there would have been swallowed | No |
| 2 | Order and repeats of parents, and empty parents or metadata, make no new version | Accepted, decision 9 (R13). Confirmed, and that sets already behave so. The lineage recompute reads parents in recorded order, so it still matches. I found no record of the October decision it replaces | Yes, in two details. A repeat is equal in **all four** fields: by source, table and version alone, two hand-built records differing in `data_sha` would lose one, which one depending on the order given. Only an empty **list** means none, so `parents = character()` is still refused |
| 3 | Refuse a column named `NA`; refuse `NA` in parent and lineage fields | Accepted, R14.1-R14.2. Confirmed: the column reads back as `"NA"` and an identical write is never unchanged; a parent with `NA` is written | No. The design's "no other identity field can hold a null" was wrong in a second way too, below |
| 4 | `datom_sync()` pastes a refusal into a second message, which then does not show it as written | Accepted, R12.9. Confirmed: with the first paste handled, `continue_on_error = FALSE` still needs this line | No |
| 5 | `integer64` in custom metadata waits | Accepted (owner), decision 5, #171. Two things the review did not say, put to the owner: **it stops a write that 0.2.0 and `dev` accept** (a database count is stored exactly today), and **`as.numeric()` alone is not a safe way out**: without bit64 loaded it turns 5 into 2.47e-323. The message says `library(bit64)` first | Yes (the way out) |
| 6 | Build notes: `useBytes` in the clone's writer, one write for the generated values, the notes rule | Accepted: R4.2, R8.2, R10.4 | No |
| Issue | Messages in other places do not show names and error text as written | Fixed in this spec instead (review of the task list) | -- |

**Found while folding these in**:

- **Extra fields in a lineage entry** are allowed and are part of the version id. Under `datom-mv1`
  a number, a `NULL` or an `NA` there breaks R4.4. Open point E, R14.3.
- **R12.1 now names the fields of parents and lineage** among the text a write stores: a hand-built
  record can hold text no other check sees.

## Review of `edc2037` (task list)

**Reviewer**: Claude Code, private handoff (2026-12-24), read and run against `4932cd9`.
**Verdict: good**; the owner approved the task list with its changes and settled point E.

**Re-run here** (2026-12-24, R 4.5.2, macOS): the claims behind point 1 (Parquet keeps a column's
class; a doubled brace inside a tag fails; formatting stops on text that is not UTF-8, and
`iconv(sub = "byte")` makes it readable in both sessions; an error's text passed as data renders as
when pasted); an enumeration of every message built from a runtime value
(`research/design-review/sweep.R`), which gave the same set of places as the review and no other;
the published record of the arrow versions behind point 4.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| E | A lineage entry's fields are text only | Owner, decision 11 | No |
| 1 | Task 1 covers every message that takes text datom did not write, not only column names | Accepted, R12.9 | Yes, in two details: Latin-1-marked text is converted rather than spelled out as bytes, and a value that is not text (a number read from a config file) is converted to text first |
| 2 | Plain wording in the public files; remove the braces probe | Done | No. `dev/README.md`'s link to the deleted issue removed too |
| 3 | `[skip ci]` in the head commit message of tasks 3, 4 and 6 | Accepted, `tasks.md` | No |
| 4 | `arrow (>= 17.0.0)` | Accepted, task 1 | No |
| -- | `integer64` stays refused, with `library(bit64)` named first | No change | No |

## Review of `0c958f4` (task 1)

**Reported by the owner** (2026-12-24): reviewed and approved, nothing to fix.

## Review of `c35f8a1` and `c1a64ed` (task 2)

**Reported by the owner** (2026-12-24): reviewed and approved.

## Review of `3190d29` and `b63cd4a` (tasks 3 and 3a)

**Reported by the owner** (2026-12-24): reviewed and approved, nothing to fix. The point left open
with him: refuse a lineage field with no name or a repeated one (decision 13), folded into task 4.

## Review of `c1e7191` (task 4)

**Reported by the owner** (2026-12-24): reviewed and approved, nothing to fix in the code. One
test-only addition, folded into task 5: `tests/testthat/setup.R` shows one `cli` error at the end,
because `test-utils-git.R`'s `requireNamespace()` mock, run first, made rlang remember "no cli" for
the session and tests of message text failed. Reproduced here (33 tests failing with that file run
first, none with the line).

## Independent review of `d5a9920` (task 5)

**Reported by the owner** (2026-12-24): passed, nothing to fix. A separately written Python
version of the R1 rules agrees on 4,800 generated documents and on both new builder goldens.
The owner added two cases to task 6: an earlier build's half-done write is finished under its
old id and then recorded once more; and a write into a 0.2.0 project is refused with
`datom_no_publish_branch`, changing nothing.

## Review of `e087aad` (task 6)

**Reported by the owner** (2026-12-24): reviewed and approved.

## Purity audit after task 6, and test coverage review before task 7

**Reviewer**: Claude Code, relayed by the owner (2026-12-24). Both are done. **Verdict**: no package
behaviour needs to change. Its points are tests, one script and wording, folded into task 7's commit.

**Re-run here** (2026-12-24, R 4.5.2, testthat 3.3.2, macOS), in temporary copies of the tree: the
suite in an `en_US.ISO8859-15` session with `NOT_CRAN=false`, before (7 tests red) and after
(none); each probe the review names, before and after its test; writes and reads in the Latin-1 and
UTF-8 sessions, comparing stored bytes and ids; the AC14 cases on this branch and on `4932cd9`.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | Seven tests fail in a Latin-1 session: they expect the byte `e9` to be unreadable | Accepted: a skip line in each, and the run added to `dev/releasing.md`. A test problem only: in that session datom stores valid UTF-8 and gets the ids a UTF-8 session gets. CRAN's check flavours all list a UTF-8 locale today | No |
| 2 | No test notices if names stop being sorted by their bytes | Accepted. Each of the seven sorts removed alone left the tests green; with the new test each goes red, and it is not skipped here. The other two sorts that reach an id (parents, and the earlier recipe's field names) already had tests that go red | No |
| 3 | No test notices a set label stored damaged from a `C` session | Accepted. With either branch's check removed the whole suite stayed green (10524); each now goes red | No |
| 4 | No test covers text marked UTF-8 that is not valid UTF-8 | Accepted. `read.csv(encoding = "UTF-8")` gives it for a Latin-1 file. The probe goes red only with the new case | No |
| 5 | Only mocks have run the new S3 writer and reader | Accepted: `dev/e2e-solo-s3.R` writes custom metadata and reads it back from S3. CI has no AWS keys | No |
| 6 | AC14 says more than the check does | Accepted, with other wording (owner's ok). The review's "a write whose pull brings one in" was still too narrow: after a pull that brings **any** commit, every table's and set's metadata is checked, so a write of `b` is refused over a newer `a` already in the clone when the pull brought only `c`. AC14 and R7.3 reworded | Yes |
| -- | The comment in `R/publish-branch.R` still describes #166's earlier plan | Done | No |
