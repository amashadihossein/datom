# Design -- the version id from values, exact custom metadata, and text

Requirements: `requirements.md`. Byte rules: the reference script (R1.6). Code is named by function,
not line. **Status**: draft, for review. It assumes the default on open point D.

## What a table write does after this change

Steps in bold are new or changed. `datom_write_set()` follows the same order.

1. Check the name.
2. The shared write check: writer floor, publish branch, format and vocabulary of each document,
   **and its `version_algo`**.
3. Route (repair, name-only, or data).
4. **Check `message` and the git author's name and email.**
5. Parents, then the data hash (**refuses text in the table**), then the temporary Parquet file.
6. Build the metadata: **custom metadata becomes plain values or is refused**; **`version_algo`**.
7. **Compute the id with `datom-mv1`.**
8. Heal, pull (the write check runs again if commits arrived), publish anything unfinished.
9. Change detection, data upload, clone files (**exact numbers**), commit, push, storage
   (**exact numbers, bytes unchanged**).

Every refusal this spec adds is in steps 1-7, before any upload, change in the clone or commit.
The one exception is the backstop for an unknown method in storage (see "Failure modes").

## Where each piece goes

New files, each added to `tests/testthat/layering/blocks.txt`:

| New file | Block | Holds |
|---|---|---|
| `R/utf8-text.R` | foundation | the test for text, the way-out wording, a brace-safe display of a name |
| `R/json-write.R` | foundation | the JSON writer that keeps custom numbers exact |
| `R/hashable-metadata.R` | foundation | the `datom-mv1` encoder, beside `hashable-set.R` (`datom-sv1`) |
| `R/custom-metadata.R` | documents | custom metadata to plain values |

The writer is in the foundation because the storage block calls it (R8). The encoder is named for
its siblings; the prototype's `version-id.R` would also hold the check and the writer, which cannot
share a block.

### 1. Text (R12)

| Function | Change |
|---|---|
| `.datom_text_lost(x)` (new) | Which elements of a character vector, or labels of a factor (used or not), cannot become UTF-8. The rule of R12.3. |
| `.datom_cli_literal(x)` (new) | A name safe to paste into a cli message: braces doubled, unreadable bytes shown as `<e9>`. |
| `.datom_hash_recourse()` | For an accepted column kind, also returns advice when its text is lost: the first bad row, or "a label of this factor". |
| `.datom_table_recourse(data)` (new, `hashable.R`) | Per column, the column name checked first. Shared by `.datom_canonical_hash()` and `datom_check_hashable()`, both of which show names through `.datom_cli_literal()` (R12.9). |
| `.datom_canonical_hash()` | Adds the class `datom_text_not_utf8` to its refusal when any column named is a text one. It has no class today. |
| `.datom_tidy_tag_value()`, `.datom_tidy_tag_map()` | Leave lost text alone, as they leave `NA`, so the radix sort never sees it. |
| `.datom_validate_tag_map()` | Refuses a lost key or value, naming the key. Every tag route already calls it, the filters of `datom_find_member()`, `datom_fetch_member()` and `datom_parent(x =, tags =)` included. Such a filter cannot match a stored tag, which is UTF-8, so refusing it says why (R12.8). |
| `.datom_check_write_text(conn, message)` (new, `write-steps.R`) | `message`, then the author. Called by `datom_write()` on the data route and by `datom_write_set()` after the shared write check. |
| `.datom_git_author(path, cleanup = TRUE)` | Tests name and email with `validUTF8()` (git's encoding is UTF-8, whatever the session's), refuses, else marks them UTF-8. The early check passes `cleanup = FALSE`, so it edits no config. If the identity cannot be read at all, the early check passes and today's error happens where it does today. |
| `.datom_local_write_json()` | `writeLines(..., useBytes = TRUE)`. |
| `.datom_s3_read_json()` | Marks the response text UTF-8. |
| `.datom_metadata_at_commit()` | Marks the blob text UTF-8 (and parses with `simplifyVector = FALSE`, piece 4). |

`datom_sync()` needs no code: a file's refusal is caught per file, as any import error is.

**Checked, unchanged**: `.datom_git_head_file()` is read only for the manifest and `project.yaml`;
the manifest holds no user text. Column attributes such as labels are stored in Parquet as
ASCII-serialised R metadata, so bad bytes in them break nothing. `jsonlite::write_json()` already
writes bytes unchanged.

### 2. Custom metadata (R3)

`.datom_plain_custom(custom)` replaces `.datom_check_custom_storable()` and
`.datom_unstorable_paths()`; `.datom_build_metadata()` keeps the "named list" check and assigns the
result. It walks once and collects every refusal. The order of the tests matters:

1. `NULL` first: `is.atomic(NULL)` is `FALSE` from R 4.4, so a later "is it a plain value" test
   would give it the wrong message.
2. A matrix or array (`dim`).
3. The three allowed classes: factor to labels; `integer64` to double, read from
   `jsonlite::toJSON()`'s digits so bit64 need not be loaded, refused if the double does not print
   the same digits or passes 2^53; `Date` to `YYYY-MM-DD`, refused unless four-digit year
   1000-9999.
4. A date-time, then any other object. Nothing classed is ever walked into, so the check always
   returns (R3.6).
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
writers of R4.2 use it: `.datom_write_metadata_local()` for `metadata.json`,
`.datom_local_write_json()` and `.datom_s3_write_json()`. The history, manifest, `ref.json`,
governance and set payload writes are untouched.

### 4. The id (R1, R5)

- `.datom_mv1_id(fields)` and its value encoder, in `hashable-metadata.R`. It refuses a blank or
  repeated key, a missing value and any type with no rule, rather than hashing it some way.
- It takes the in-memory document as well as a parsed one, so it has to treat both alike:
  an unnamed atomic vector of length other than 1 is an array (`colnames`); a named one is a
  programming error and aborts.
- **`colnames`** is made to match what the file will hold, then "a lone name is a list of one". A
  data frame may have an `NA` column name, which a write accepts today and stores as `null`; in
  memory it is encoded as null too. No other identity field can hold a null: parent records and
  lineage entries are validated as non-empty strings, and custom metadata refuses `NULL`.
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

### 6. The stamp (R9)

`datom_init_repo()`'s first manifest gets `tz = "UTC"`.

## Build order

One commit per task, the full suite before each, each new guard probed, a stop after each. Every
task leaves the package consistent: ids are computed the old way until task 4, on documents whose
memory and file forms already agree.

| # | Task | Requirements | Proved by |
|---|---|---|---|
| 1 | The write check keeps a refusal's class; column names in messages as data; the manifest stamp | R7.4, R12.9, R9 | `expect_error(class =, inherit = FALSE)` for the two existing classes; a column named `{stop('x')}` |
| 2 | Text: the test, every place it applies, the four reading and writing lines | R12 | One test per place; stored bytes compared; a `C`-locale round trip |
| 3 | Custom metadata to plain values, then exact numbers in the file | R3, R4.1-R4.3 | Every accepted and refused kind; numbers read back bit-identical; files without custom numbers unchanged |
| 4 | `datom-mv1`, `version_algo`, the check at the door, the fallback, the commit lookup; vectors, reference scripts, parity workflow | R1, R2, R5, R7.1-R7.3, R10.1 | 35 of 35 vectors; an unknown method refused on each write route; the old goldens on documents with no `version_algo` |
| 5 | The id across memory, clone, storage and git, in both locales; the generated-value test; a project written before this change; every row of "What happens today" | R4.4, R6, R10.2-R10.7 | These are the tests |
| 6 | Docs, then end to end and spec completion | R11 | The docs build; the `dev/e2e-*.R` scripts |

Task 3 could be two commits; it is one because plain values decide the shapes the writer sees.

Task 4 is the one to review independently before going on: a mistake there is a wrong version id
that no later check notices. A purity audit after task 5 is the second flag.

## Invariants

- **I1.** A new document's id depends on its parsed values only. No JSON text is hashed.
- **I2.** A document with no `version_algo` gets exactly the id it gets today.
- **I3.** `mv1_vectors.json` is never edited. A mismatch is a bug in the package.
- **I4.** The id is the same from memory, clone, storage and git, in any locale.
- **I5.** A refusal leaves nothing uploaded, committed or changed in the clone.
- **I6.** No stored data is tested on a read, and no read runs a write check.
- **I7.** A document with no custom numbers is written byte for byte as today, apart from
  `version_algo`.

## Correctness properties

- **P1.** For any accepted `custom`, `id(built) == id(parse(written))`.
- **P2.** For any double in accepted `custom`, `parse(written)` is that double, bit for bit.
- **P3.** `.datom_plain_custom()` returns, refuses with its class, or errors as "named list" on
  every input; it never loops.
- **P4.** For any text a write takes, the stored bytes are the UTF-8 of what was given, or the
  write is refused.
- **P5.** Reordering the fields of an object never moves an id; reordering an array does.

## Failure modes this leaves

| Case | What the user sees | Guarded / documented |
|---|---|---|
| Text a `C` session already stored damaged | The literal text stays; it is valid UTF-8, so nothing refuses it | Not guarded. NEWS |
| An existing table whose text is not UTF-8 | Reads as today; its next write is refused | Guarded (task 2); NEWS |
| A project written by an earlier `dev` build | One new version per artifact at its next write; a set's next `datom_sync()` then moves its pins to those versions | Guarded (task 5); NEWS |
| An earlier `dev` build writes into a project written by this one | Refused by its vocabulary check, shown as that build shows it | Documented (R7.2) |
| Storage holds an unknown method that the clone does not | The write stops at change detection with `datom_version_algo_unknown`; the check that storage names only versions this clone has normally stops it first | Guarded by class only |
| Metadata that was accepted and is now refused (date-times, other classed values) | The refusal names the place and the way out | Guarded (task 3); NEWS |
| Windows | The `C`-locale behaviour has been checked on macOS and Linux, not Windows; CI is the first Windows run | CI |

No pathway impact (`dev/datom_pathways.md`): a field is added, no route changes.
