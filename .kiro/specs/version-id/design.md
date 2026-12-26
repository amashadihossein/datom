# Design -- the version id from values, exact custom metadata, and text

Requirements: `requirements.md`. Byte rules: the reference script (R1.6). Code is named by function,
not line. **Status**: approved by the owner on 2026-12-24 with the changes of the review of
`db27820`, folded in that day; point E and the changes of the review of the task list the same day.

## What a table write does after this change

Steps in bold are new or changed. `datom_write_set()` follows the same order.

1. Check the name.
2. The shared write check: writer floor, publish branch, format and vocabulary of each document,
   **and its `version_algo`**.
3. Route (repair, name-only, or data).
4. **Check `message`.**
5. Parents (**empty means none; `NA` and unreadable text refused; repeats dropped and sorted**),
   then the data hash (**refuses text in the table and a column named `NA`**), then the temporary
   Parquet file.
6. Build the metadata: **custom metadata becomes plain values or is refused; empty means none**;
   **`version_algo`**.
7. **Compute the id with `datom-mv1`.**
8. Heal, pull (the write check runs again if commits arrived), publish anything unfinished.
9. Change detection, data upload, clone files (**exact numbers**), commit, push, storage
   (**exact numbers, bytes unchanged**).

Every refusal this spec adds is in steps 1-7, before any upload, change in the clone or commit.
The one exception is the backstop for an unknown method in storage (see "Failure modes"). Each
commit and history entry takes its identity from one function, **which treats a name or email that
is not UTF-8 as missing**.

## Where each piece goes

New files, each added to `tests/testthat/layering/blocks.txt`:

| New file | Block | Holds |
|---|---|---|
| `R/utf8-text.R` | foundation | the test for text, the way-out wording, showing text in a message as written, the check of `message` |
| `R/json-write.R` | foundation | the JSON writer that keeps custom numbers exact |
| `R/hashable-metadata.R` | foundation | the `datom-mv1` encoder, beside `hashable-set.R` (`datom-sv1`) |
| `R/custom-metadata.R` | documents | custom metadata to plain values |

The writer is in the foundation because the storage block calls it (R8). The encoder is named for
its siblings; the prototype's `version-id.R` would also hold the check and the writer, which cannot
share a block. `custom-metadata.R` goes into `.kiro/steering/notes-documents.md` (the layering test
checks it), `hashable-metadata.R` into `notes-identity.md`, and `dev/map.md` is regenerated.

### 1. Text (R12)

| Function | Change |
|---|---|
| `.datom_text_lost(x)` (new) | Which elements of a character vector, or labels of a factor (used or not), cannot become UTF-8. The rule of R12.3. |
| `.datom_native_lost(x)` (new) | Unmarked text in a non-UTF-8 session: in the `C` locale anything but ASCII, else what `iconv()` cannot convert. |
| `.datom_readable(x)` (new) | Bytes that are not UTF-8 spelled out as `<e9>`; Latin-1-marked text converted. |
| `.datom_cli_literal(x)` (new) | Text ready for a cli message as written: readable, braces doubled. Never used inside an inline tag. |
| `.datom_column_bullet(name, label, advice)` (new, `hashable.R`) | One refusal line, formatted with the values as data, then made literal. Used by both refusals. |
| Every other message taking text datom did not write (R12.9) | An error's text goes in as data; lists of names, paths and finished lines go through `.datom_cli_literal()`. `.datom_location_diff()` uses it too. |
| `.datom_check_message_text(message)` (new) | Refuses unreadable text in `message`. Called by `datom_write()` on the data route and by `datom_write_set()` after the shared write check. |
| `.datom_hash_recourse()` | For an accepted column kind, also returns advice when its text is lost: the first bad row, or "a label of this factor". |
| `.datom_table_recourse(data)` (new, `hashable.R`) | Per column, the name checked first: `NA` (R14.1), then unreadable. Shared by `.datom_canonical_hash()` and `datom_check_hashable()`. |
| `.datom_canonical_hash()` | Adds the class `datom_text_not_utf8` to its refusal when any column named is a text one. It has no class today. |
| `.datom_tidy_tag_value()`, `.datom_tidy_tag_map()` | Leave lost text alone, as they leave `NA`, so the radix sort never sees it. |
| `.datom_validate_tag_map()` | Refuses a lost key or value, naming the key. Every tag route already calls it, the filters of `datom_find_member()`, `datom_fetch_member()` and `datom_parent(x =, tags =)` included. Such a filter cannot match a stored tag, which is UTF-8, so refusing it says why (R12.8). |
| `.datom_validate_parents()`, `.datom_validate_source_lineage()` | Refuse lost text, and `NA` (R14.2), naming the entry and field. Lineage entries: every field, each with a name of its own (R14.3). Only writes call them. |
| `.datom_git_signature()` | A name or email that is not `validUTF8()` counts as empty, at both places it is read (git's own answer and the config levels); a valid one is marked UTF-8. Git's encoding is UTF-8 whatever the session's. The stand-in, the note and `cleanup` work as today (R12.10). |
| `.datom_sv1_strset()`, `.datom_sv1_map()`, the tag tidy steps, `dev/datom_sv1_reference.R` | Order by UTF-8 bytes: converted before the radix sort (R12.11). |
| `.datom_local_write_json()` | `writeLines(..., useBytes = TRUE)`. |
| `.datom_encode_character()` (and `dev/datom_cv1_reference.R`) | `writeBin(..., useBytes = TRUE)`: without it a value's bytes are converted to the session's encoding before hashing. No `data_sha` computed in a UTF-8 session changes, and the goldens do not move. |
| `.datom_s3_read_json()` | Marks the response text UTF-8. |
| `.datom_metadata_at_commit()` | Marks the blob text UTF-8 (and parses with `simplifyVector = FALSE`, piece 4). |

A file that `datom_sync()` cannot take is still reported per file, as any import error is.

**Checked, unchanged**: `.datom_git_author()` gets the marked strings from the signature, so it and
the history writer's `tryCatch()` stay. `.datom_git_head_file()` is read only for the manifest and
`project.yaml`; the manifest holds no user text. Column attributes such as labels are stored in
Parquet as ASCII-serialised R metadata, so bad bytes in them break nothing.
`jsonlite::write_json()` already writes bytes unchanged.

### 2. Custom metadata (R3)

`.datom_plain_custom(custom)` replaces `.datom_check_custom_storable()` and
`.datom_unstorable_paths()`; `.datom_build_metadata()` skips an empty list, keeps the "named list"
check and assigns the result. It walks once and collects every refusal. The order of the tests
matters:

1. `NULL` first: `is.atomic(NULL)` is `FALSE` from R 4.4, so a later "is it a plain value" test
   would give it the wrong message.
2. A matrix or array (`dim`).
3. The two allowed classes: factor to labels; `Date` to `YYYY-MM-DD`, refused unless four-digit
   year 1000-9999.
4. A date-time, then any other object, `integer64` included, each with its way out. Nothing classed
   is ever walked into, so the check always returns (R3.6).
5. Names: lost text, then `enc2utf8()`, then blank or repeated.
6. Lists recurse; atomic values are checked for lost text, `NA`, `NaN`, `Inf`, complex and raw;
   `x + 0` turns `-0` into `0`.

Names are taken before any conversion, because `as.character()` drops a factor's names. The result
holds only scalars and lists, so memory, file and storage have the same shape. Refusals pass places
through `.datom_cli_literal()`.

### 3. Exact numbers (R4)

`.datom_to_json(x)` is today's `toJSON(auto_unbox = TRUE, pretty = TRUE)`, after replacing every
double **inside `x[["custom"]]`** with its shortest 15-, 16- or 17-digit text that the JSON parser
reads back as the same number (`json_verbatim = TRUE`). `[[`, not `$`, which partial-matches.

Only `custom` holds user numbers, so every other byte of every file stays as it is today. The three
writers of R4.2 use it: `.datom_write_metadata_local()` for `metadata.json`, with
`writeLines(useBytes = TRUE)` as `write_json()` did, `.datom_local_write_json()` and
`.datom_s3_write_json()`. The history, manifest, `ref.json`, governance and set payload writes are
untouched.

### 4. The id (R1, R5)

- `.datom_mv1_id(fields)` and its value encoder, in `hashable-metadata.R`. It refuses a blank or
  repeated key, a missing value and any type with no rule, rather than hashing it some way.
- It takes the in-memory document as well as a parsed one, so it has to treat both alike:
  an unnamed atomic vector of length other than 1 is an array (`colnames`); a named one is a
  programming error and aborts.
- **`colnames`**: a lone name is a list of one.
- No identity field can reach the encoder holding a null or a missing value: column names refuse
  `NA` (R14.1), parents and lineage entries are validated (R14.2, R14.3), custom metadata refuses
  `NULL` and `NA`, and the rest datom fills in itself. Every field of a lineage entry is text.
- `.datom_compute_metadata_sha()` dispatches on `metadata[["version_algo"]]`: `datom-mv1`; absent,
  today's recipe, byte for byte; anything else, `datom_version_algo_unknown`.
- `.datom_metadata_at_commit()` parses with `simplifyVector = FALSE`.

### 5. Each document names its method (R2, R7)

| Where | Change |
|---|---|
| `.datom_version_algo <- "datom-mv1"` (`utils-sha.R`) | One constant for the builders, the dispatch and the check. Its comment states that changing it raises the writer floor. |
| `.datom_metadata_excluded_fields` | Gains `version_algo`, with the reason, in the commit that starts writing it. |
| `.datom_build_metadata()`, `.datom_build_set_metadata()` | Write it. |
| `.datom_check_version_algo(doc, source)` (new, `forward-compat.R`) | Refuses an unknown method, naming the document, the method and the installed version. |
| `.datom_check_write_documents()` | Calls it beside the vocabulary check. Both `purrr` loops become `lapply()` (R7.4). The pull and the manifest-conflict step already re-run this function. |
| `.datom_documents_version()` | Catches `datom_version_algo_unknown` and falls back to the recorded version. |

### 6. One version for one meaning (R13)

In `datom_write()`, before the lineage is derived: an empty list given as `parents` becomes `NULL`;
then validate (so a refusal names the entry as it was given); then sort by `source`, `table`,
`version`, `data_sha` (radix); derive the lineage; reduce each record to its four fields and drop
identical ones. The lineage union keeps its first occurrence, so sorted parents give it one order.
The exported `datom_lineage_union()` does not change. `.datom_build_metadata()` treats an empty
`metadata` list as none.

### 7. The stamp (R9)

`datom_init_repo()`'s first manifest gets `tz = "UTC"`.

## Build order

One commit per task, the full suite before each, each new guard probed, a stop after each. Every
task leaves the package consistent: ids are computed the old way until task 5, on documents whose
memory and file forms already agree.

| # | Task | Requirements |
|---|---|---|
| 1 | Refusals keep their class and messages their words: the write check's loops, every message that takes text datom did not write, the manifest stamp, `arrow (>= 17.0.0)` | R7.4, R12.9, R9 |
| 2 | Text, and the git identity | R12 |
| 3 | One version for one meaning, and missing names and parent fields | R13, R14 |
| 4 | Custom metadata to plain values, and exact numbers in the file | R3, R4.1-R4.3 |
| 5 | `datom-mv1`, `version_algo`, the check at the door, the fallback, the commit lookup; vectors, reference scripts, parity workflow | R1, R2, R5, R7.1-R7.3, R8 |
| 6 | The id across memory, clone, storage and git; generated values; a project written before this change; every row of "What happens today" | R4.4, R6 |
| 7 | Docs, then end to end and spec completion | R11 |

Task 5 is the one to review independently before going on: a mistake there is a wrong version id
that no later check notices. A purity audit after task 6 is the second flag.

## Invariants

- **I1.** A new document's id depends on its parsed values only. No JSON text is hashed.
- **I2.** A document with no `version_algo` gets exactly the id it gets today.
- **I3.** `mv1_vectors.json` is never edited. A mismatch is a bug in the package.
- **I4.** The id is the same from memory, clone, storage and git, in any locale.
- **I5.** A refusal leaves nothing uploaded, committed or changed in the clone.
- **I6.** No stored data is tested on a read, and no read runs a write check.
- **I7.** A document with no custom numbers is written byte for byte as today, apart from
  `version_algo`.
- **I8.** No write stops because of the git identity.

## Correctness properties

- **P1.** For any accepted `custom`, `id(built) == id(parse(written))`.
- **P2.** For any double in accepted `custom`, `parse(written)` is that double, bit for bit.
- **P3.** `.datom_plain_custom()` returns, refuses with its class, or errors as "named list" on
  every input; it never loops.
- **P4.** For any text a write takes, the stored bytes are the UTF-8 of what was given, or the
  write is refused.
- **P5.** Reordering the fields of an object never moves an id; reordering an array does.
- **P6.** Parents in another order or repeated, and an empty list where there was nothing, never
  move an id.

## Failure modes this leaves

| Case | What the user sees | Guarded / documented |
|---|---|---|
| Text a `C` session already stored damaged | The literal text stays; it is valid UTF-8, so nothing refuses it | Not guarded. NEWS |
| A table with accented values written from a `C` session before this change | Its next write records a new version: `data_sha` is now that of the UTF-8 bytes, so the file is stored again under it | Not guarded. NEWS |
| An existing table whose text is not UTF-8, or with a column named `NA` | Reads as today; its next write is refused | Guarded (tasks 2, 3); NEWS |
| A project written by an earlier `dev` build | One new version per artifact at its next write; a set's next `datom_sync()` then moves its pins to those versions | Guarded (task 6); NEWS |
| An earlier `dev` build writes into a project written by this one | Refused by its vocabulary check, shown as that build shows it | Documented (R7.2) |
| Storage holds an unknown method that the clone does not | The write stops at change detection with `datom_version_algo_unknown`; the check that storage names only versions this clone has normally stops it first | Guarded by class only |
| Metadata that was accepted and is now refused: date-times, classed values, and `integer64`, which 0.2.0 stores exactly | The refusal names the place and the way out | Guarded (task 4); NEWS; #171 |
| A git name or email that is not UTF-8 | Commits and history carry the stand-in for that half; a note says so once per session | Guarded (task 2); NEWS |
| Windows | The `C`-locale behaviour has been checked on macOS and Linux, not Windows; CI is the first Windows run | CI |

No pathway impact (`dev/datom_pathways.md`): a field is added, no route changes.
