# Requirements -- the version id from values, exact custom metadata, and text

**Issues**: [#98](https://github.com/amashadihossein/datom/issues/98) (the version id depends on
how jsonlite formats text; option 2, a hash over values with no JSON writer in the path),
[#157](https://github.com/amashadihossein/datom/issues/157) (decimals in custom metadata are
rounded to four places, in the file and in the version id) and
[#169](https://github.com/amashadihossein/datom/issues/169) (text that is not UTF-8, or written
from a non-UTF-8 session, is stored damaged or leaves a version nobody can read). Filed from this
spec and not part of it: [#171](https://github.com/amashadihossein/datom/issues/171) (accepting
`integer64` in custom metadata).

**Branch**: `spec/version-id`, cut from `dev` at `4932cd9` on 2026-12-23. One PR into `dev`.
Ships in 0.3.0, before its release.

**Tier**: 3. It changes how every version id is computed, what custom metadata a write accepts and
what text a write accepts. Spec-driven workflow, a stop after every chunk.

**Status**: **approved by the owner on 2026-12-24**, with the changes of the review of the design at
`db27820`, folded in that day. Point E settled by the owner the same day (decision 11), and R12.9
widened by the review of the task list (`reviews.md`). R7.3 and AC14 reworded later that day to say
which documents the write check covers (owner's ok, from the coverage review). Nothing open.

**Test baseline**: 9956 expectations, 0 failed, 0 skipped (recorded by `publish-branch-and-notes` at
`1f6a79a`; `dev` at `4932cd9` changes no code since).

**Source**: a brief from the owner, worked out with Claude Code
(`claudecode_office/inbox-kiro/2026-12-24-version-id-spec/`: `README.md`, `mv1_reference.R`,
`mv1_reference.py`, `mv1_vectors.json`, `prototype.diff`). The prototype is a reference, not a patch.
Where the brief and the code differ, it is said below ("Where the brief and the code differ").

## Goal

**Scope** (owner, 2026-12-24): what gets harder once 0.3.0 is out, which is anything that changes a
version id, a stored file, or what a write accepts. The rest goes in an issue.

A datom version id is the SHA-256 of a table's or set's metadata document. Today that hash is taken
over the text `jsonlite::toJSON()` writes, so the id depends on how jsonlite formats numbers, and
the same text rounding also decides what custom metadata the file keeps. dpacker's QC plan needs a
reviewer's laptop and CI to rebuild the same outputs and get the same version ids, so the id must
depend on the values only, and a value passed in `metadata =` must come back as passed.

Five changes. Each changes a version id, a stored file or what a write accepts, so they land
together and every version id moves once.

1. The id is computed from the parsed values by fixed byte rules (`datom-mv1`), with no JSON text
   in the path, as `datom-cv1` and `datom-sv1` already are for data.
2. Custom metadata is checked once, at the door, and turned into plain values or refused. The id,
   the clone's file and storage all use that one result.
3. Numbers in custom metadata are written to the file exactly.
4. Text that cannot be turned into UTF-8 is refused, and every other text is stored as given,
   whatever the session's locale.
5. A table gets one version for one meaning: the order of its parents, and an empty list where
   there was nothing, make no new version.

## What happens today

Each row was seen by the brief in a real write at `4932cd9`. Re-checked here on `4932cd9`, without
a write: rows 1-4 and 6 through `.datom_build_metadata()` and `.datom_compute_metadata_sha()`, in
memory and after a JSON round trip; row 5 by calling `.datom_unstorable_paths()` on
`packageVersion("base")`, which had not returned after 20 seconds; row 7 only as far as the two
parses giving two different ids. The text table below it was re-run in full.

| Metadata passed to `datom_write()` | What happens |
|---|---|
| `alpha = 0.00004` | Stored as `0`. Changing it to `0.00002` reports "No changes detected" and records nothing. |
| `alpha = 0.00125` | Stored as `0.0012`. |
| `cutoffs = c(low = 0.1, high = 0.9)` | Stored as `[0.1, 0.9]`. Swapping the two names records nothing. |
| a date-time with no time zone | Stored as text in the session's time zone (`"2026-01-01 10:00:00"`), without saying which, so the same moment gets another version id on a computer in another zone. |
| a `strptime()` value, `packageVersion("x")`, `getRversion()` | `datom_write()` never finishes. The first element of such a value is a value of the same class, so the check for missing values (`.datom_unstorable_paths()`) recurses without end. |
| the same custom fields in another order | A new version. |
| `tags = list("safety")` | If the metadata upload breaks and the write is re-run, `datom_history()` shows `NA` for the commit: the lookup of commits by version (`.datom_metadata_at_commit()`) parses with `simplifyVector = TRUE` and so computes another id. |

Text, from the review of this draft (`research/requirements-review/`). A "`C` session" is R without
a UTF-8 locale: a bare container, a cron job, some servers.

| Where the text goes | Bytes that are not UTF-8 (a Latin-1 CSV), normal session | Accented text with no encoding mark, `C` session |
|---|---|---|
| Table text | Written. R returns bytes marked UTF-8 that are not; Python cannot decode them | Saved as the literal text `caf<c3><a9>`, with another `data_sha` |
| Factor label, used or not | Written, then no read of that version works | Saved damaged |
| Column name, metadata value or name, `message` | Stops partway with an unclear error, a changed file left in the clone | Saved damaged |
| Set tag, value or name | R's sort refuses it, or it is written and nobody can read the set | R's sort refuses it, or it is saved damaged |
| `user.name` in the git config | Stops partway, after the data file is uploaded | Saved damaged |

In a `C` session, text that is marked UTF-8 (from arrow, haven or jsonlite) still reaches local
storage changed for metadata, column names and `message`, is read back wrong from S3 and from git,
and an identical write with accented metadata or column names is never seen as unchanged. A table
with accented values also got another `data_sha` there, although marked and stored correctly: the
hash converted each value to the session's encoding first (found building task 2).

From the review of the design (`research/design-review/`):

| Written | What happens |
|---|---|
| `parents` in another order, or with one listed twice; `parents = list()` after none; an empty named list as `metadata` after none | A new version, although nothing changed. `metadata = list()` is refused |
| a column named `NA` | Written. It reads back as the text `"NA"`, and an identical write is never seen as unchanged |
| a parent record or lineage entry holding `NA` | Written |
| a name, a path or another error's text that holds `{...}` | The message shows something else, or gives way to an error about the braces |
| a git name or email that is not UTF-8 | Stops partway in a UTF-8 session; in a `C` session even a UTF-8 one is stored damaged in the history |

## Requirements

### R1. The method, `datom-mv1`

1. The id is computed from the parsed document, never from its text. One marker byte per kind of
   value, a SHA-256 per value, then the SHA-256 of their concatenation, as `datom-sv1` does:

   ```
   h(x)       = sha256(x)
   str(s)     = h(0x01 || utf8(s))
   num(x)     = h(0x02 || x as an IEEE-754 double, 8 bytes, little-endian)     -0 hashed as 0
   bool(b)    = h(0x03 || 0x01 for true, 0x00 for false)
   null       = h(0x04)
   array(v)   = h(0x05 || concat(value(e) for e in v))                          order counts
   object(m)  = h(0x06 || concat(str(k) || value(m[k]) for k in sort(keys(m))))  keys sorted by UTF-8 bytes
   version id = lowercase hex of h(0x07 || utf8("datom-mv1") || object(identity fields))
   ```

2. A number is its double, so `1` and `1.0` (and R's `1L`) are one number, and `-0` is `0`.
3. `"a"` and `["a"]` are different values, except in `colnames`, where a lone name counts as a
   list of one. A one-column table then gets the same id whether its writer spells the column list
   as a string (R, through jsonlite's unboxing) or as an array.
4. Text is not Unicode-normalised, as in `datom-sv1`.
5. The identity fields do not change (`.datom_metadata_identity_fields`); the method changes only
   how they become a hash.
6. **The vectors fix the method.** `mv1_vectors.json` (35 documents, each with its id) is copied
   into the repo byte for byte and never edited. If the package's id for any vector differs, the
   package is wrong. The standalone R reference (`dev/datom_mv1_reference.R`) is kept in `dev/` beside the cv1
   and sv1 references, with the same status: the normative statement of the byte rules. The Python
   reference is kept beside it (decision 6). (Checked here: the R reference gives 35 of 35 on R
   4.5.2, jsonlite 2.0.0.)

### R2. Each document names its method

1. Both metadata builders (`.datom_build_metadata()` for tables, `.datom_build_set_metadata()` for
   sets) write `version_algo: "datom-mv1"`. The field is classified as not identity
   (`.datom_metadata_excluded_fields`), with its reason, in the same change that starts writing it.
2. `.datom_compute_metadata_sha()` follows the name in the document it is given:
   - `"datom-mv1"`: the method of R1;
   - no `version_algo`: today's recipe (the JSON text of the sorted identity fields), kept
     unchanged for documents written before this change;
   - any other value: an error with the class `datom_version_algo_unknown`, naming the method and
     the installed datom version.
3. `.datom_documents_version()` (which version an artifact's stored files describe) treats an
   unknown method like an unplaceable field: it falls back to the version the history records.
4. The lookup of commits by version (`.datom_git_commit_shas_by_version()`) already turns an error
   into "no version" for that commit; an unknown method lands there too.

### R3. One check at the door for custom metadata

1. `.datom_build_metadata()` turns `custom` into plain values once, or refuses. It replaces
   `.datom_check_custom_storable()` and `.datom_unstorable_paths()`, and keeps the refusal's class,
   `datom_custom_value_unstorable`.
2. **Accepted**, at any depth: text, numbers, `TRUE`/`FALSE`, dates (class `Date`, in the years
   1000 to 9999, stored as `YYYY-MM-DD` text), factors (stored as their labels), and vectors or
   lists of these, with or without names. Empty values inside `metadata` are accepted:
   `character()` and `list()` are stored as `[]`, an empty named list as `{}`. An empty list as
   the whole of `metadata` means none (R13.2).
3. **Names are kept.** A named vector or list becomes an object; an unnamed vector of length other
   than one, or any unnamed list, becomes an array; an unnamed vector of length one becomes a single
   value (as today). `-0` is stored as `0`, since `-0` in a JSON file reads back as `0`.
4. **Refused**, each naming its place (`metadata$a$b`, `metadata$a[[2]]`) and what it holds:
   - a missing value (`NA` of any type), `NaN`, `Inf` (as today), a date that is one of these
     included;
   - `NULL` (leave the field out instead);
   - a blank, missing or repeated name;
   - a value or name R cannot turn into UTF-8 (R12);
   - a date outside the years 1000 to 9999, because R writes early years with leading zeros on some
     systems and without on others, so the id would depend on the machine;
   - a date-time (`POSIXct`, `POSIXlt`), with the way out in the message:
     `format(x, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")`;
   - a value with any class other than `Date` or factor, exactly those (an ordered factor is a
     factor; a subclass such as data.table's `IDate` is refused) (decision 5): an `integer64`, a `glue`
     string, an `fs::path()` or `I()` included, as well as a version number, a data frame or a
     function. The way out for classed text is `as.character()`; for `integer64` it is
     `library(bit64)` and then `as.numeric()`, in that order, because without bit64 loaded
     `as.numeric()` turns 5 into 2.47e-323 (#171);
   - a matrix or array, complex or raw values.
5. Every refused place is listed in one message, which ends "Nothing was written." Places and names
   are shown exactly as written (R12.9).
6. The check finishes on every input. In particular it never recurses into an object it is about to
   refuse.
7. It runs while the metadata is built, as today's check does: before the version id is computed,
   and before any heal, upload, change in the clone or commit, so a refusal changes nothing.
   (`datom_write()` hashes the data and writes its temporary Parquet file first.)
8. A set's metadata takes no custom metadata; nothing changes there.

### R4. Exact numbers in the file

1. A number in custom metadata reads back from the file as the same double. The writer uses the
   fewest significant digits (15, 16 or 17) that read back as the same number, so `0.05` stays
   `0.05`, and the read-back is checked with the JSON parser readers use, not `as.numeric()`, whose
   decimal parsing differs across machines (`dev/notes/identity.md`, on R's `R_strtod`).
2. It applies to the three writers that can hold custom metadata: the clone's `metadata.json`
   (`.datom_write_metadata_local()`) and the two storage JSON writers (`.datom_local_write_json()`,
   `.datom_s3_write_json()`), which also write the version snapshot. The clone's writer stops using
   `jsonlite::write_json()`, so it passes `useBytes = TRUE` itself, as that did.
3. A set's payload file (`.datom_write_set_payload()`) is left alone: it holds text only, and its
   stored bytes are hashed (`document_sha`).
4. **The id survives every trip.** For every document a builder can produce from accepted input,
   the id is the same computed in memory, read back from the clone, read back from storage, and read
   from a git commit, in any session locale (R12.2).

### R5. One way to parse a metadata document for an id

1. `.datom_metadata_at_commit()` parses with `simplifyVector = FALSE`, as every other site that
   computes an id from a parsed document does.

### R6. Existing projects

1. **A project written by datom 0.2.0** reads and validates as before. 0.3.0 never writes to one
   (it has no publish branch), and its documents carry no `version_algo`, so their ids are computed
   by today's recipe.
2. **A project written by a `dev` build before this change** gets one new version per artifact, at
   that artifact's next write, on unchanged content: change detection compares the new id with the
   stored document's, and the two methods differ. `data_sha` does not move, so nothing is
   re-uploaded. Its older versions stay readable by id. No migration.
3. Accepted deliberately and said in NEWS.

### R7. Format number, vocabulary and writer floor

1. `schema_version` stays 2. Adding `version_algo` changes no reader: no reader computes an id, and
   readers ignore fields they do not know.
2. A `dev` build from before this change meets `version_algo` as a field it cannot place, so its
   writes are refused by the vocabulary check, loudly. Nothing else is needed for it.
3. **An unknown method is refused at the door.** The shared write check, which already reads the
   metadata documents it covers for the vocabulary check, refuses a `version_algo` this build does
   not know, with R2.2's class, naming the document and the installed version, before the write
   writes anything. It covers the metadata of what is being written. It runs again after a pull
   that brought commits in, as the other checks do, and then covers every table's and set's
   metadata. A newer document elsewhere in the clone does not stop a write whose pull brought
   nothing in. The writer floor stays `0.3.0`. The error of R2.2 is the backstop for a document the
   door never saw.
4. **A refusal at the door reaches the caller with its own class.** Its two loops use `lapply()`,
   not `purrr`, which today turns `datom_vocabulary_unknown` and `datom_schema_unsupported` into
   `purrr_error_indexed`.

### R8. Where the code goes

1. The new code goes in its own file or files, each placed in a block (`tests/testthat/layering/
   blocks.txt`). The exact-number writer is called by the storage block, so it sits in the storage
   block or below it (foundation); the id sits with the other hashing rules.
2. A new file in a block with a notes rule is listed in that rule (`.kiro/steering/notes-documents.md`
   for the documents block; the layering test checks it). The new hashing file is listed in
   `notes-identity.md`.

### R9. One fix on the way

1. `datom_init_repo()` stamps a new project's first manifest (`updated_at`) with local time but
   labels it UTC (`Z`). It passes `tz = "UTC"`, as every other stamp does.

### R10. Tests

1. The 35 vectors, from a fixture under `tests/testthat/`, so they run in every CI job; and both
   reference scripts in the parity workflow (`.github/workflows/cv1-reference-parity.yaml`) beside
   cv1 and sv1.
2. Each row of "What happens today", through a real `datom_write()` into a local project, showing
   the new behaviour.
3. R4.4: the id is the same in memory, from the clone, from storage and from a git commit, for
   documents with every accepted kind of custom value, for a set, for an imported table with lineage
   and for a derived table with parents. The same round trip runs again in the same file under
   `withr::local_locale(c(LC_CTYPE = "C"))`.
4. A generated-value test: one write holding hundreds of random accepted custom values gives the
   same id in memory and after a write-and-read, and its random numbers read back bit-identical.
   One write, not hundreds, to keep CI short. It counts the values that reach the write, so it
   cannot pass by refusing them all.
5. Each refusal of R3.4, with its class and place, and a check that nothing was written.
6. R2: a document with no `version_algo` gets today's id (the existing goldens keep passing); an
   unknown method gets its class; `.datom_documents_version()` falls back.
7. R6.2: a project written before this change gets one new version per artifact at its next write,
   and its older versions are still found by id.
8. The tests that pin the field lists or ids today are updated, with the reason in the commit.
9. Each new guard is probed: deleted alone, its test goes red.
10. R12: one test for each place text goes, comparing the stored bytes (a search for `<c3>` misses
    what macOS writes).
11. R7.3-R7.4: the refusals are matched with `inherit = FALSE`.
12. R12.9: one test for each place a message takes text datom did not write, through
    `datom_sync()` with both values of `continue_on_error` too.
13. R12.10: the git identity cases, in a UTF-8 and a `C` session.
14. R13: each pair of spellings gives one version, and the lineage vignette's recompute still
    equals the record.
15. R14: each refusal, with the entry and field named.

### R11. Documentation

1. `?datom_write`, the `metadata` argument: what is accepted, what is refused, that numbers are
   kept exactly, the date-time way out, and that names are part of the value: a named value such as
   `tools::md5sum(path)` carries the path, so the same file in two folders gives two version ids
   (`unname()` is the way out).
2. `vignettes/design-version-shas.Rmd` and `dev/datom_specification.md` ("datom Version =
   metadata_sha", and the "Is this the same version?" rows), which describe the id as a hash of
   canonical JSON.
3. `dev/notes/documents.md` ("metadata SHA uses JSON canonical form") and
   `dev/notes/write-protocol.md` (the "Custom metadata decimals past four places" row, and the
   identity note on values that must read back as written).
4. `NEWS.md`: version ids change once for projects written by a `dev` build; custom metadata keeps
   numbers exactly and keeps names; date-times and other classed values are refused, with the way
   out, and `integer64`, which 0.2.0 accepts, is one of them; the order and repeats of parents and
   empty values make no new version; a column named `NA` and an `NA` in a parent or lineage field
   are refused, as is a lineage field with no name or a repeated one; a git name or email that is
   not UTF-8 is replaced by the stand-in; messages show
   names and error text that contain braces as written.
5. `dev/datom_pathways.md`: no pathway impact expected; recorded either way.
6. The text rule (R12) in `?datom_write`, `?datom_sync`, `?datom_check_hashable` and the vignettes'
   "The datom table contract".
7. `?datom_write` says that the order and repeats of `parents` and an empty `parents` or
   `metadata` make no new version.
8. `NEWS.md`, for text: a Latin-1 CSV that imports today is refused, and `datom_sync()` reports the
   file and imports the others; tables already stored read as they do now; the next write of such a
   table is refused until its text is fixed; a table with accented values written from a session
   without a UTF-8 locale gets a new `data_sha`, and so one new version, at its next write; a set
   whose tags mix Latin-1-marked and UTF-8 text now has one `data_sha` however it is marked.

### R12. Text

1. **Text R cannot turn into UTF-8 is refused**, naming its place, with nothing uploaded, committed
   or changed in the clone. This covers all text a write stores from what it is given: table text
   and factor labels (used or not), column names, metadata values and names, set tags (values and
   names, on the set and on its members), `message`, and the fields of the parents and lineage it
   records. The git identity is handled differently (R12.10).
2. **Text R can turn into UTF-8 is stored as given**, with the same ids, whatever the session's
   locale.
3. The test is made before `enc2utf8()`, which never fails (in a `C` session it writes `<c3><a9>`,
   which is valid UTF-8). Refused: text marked `bytes`; text marked UTF-8, or unmarked in a UTF-8
   session, that is not valid UTF-8; unmarked text in any other session that does not convert from
   the session's encoding, which in the `C` locale means anything that is not ASCII (asked directly,
   because on Windows `iconv()` converts other bytes there; found by CI at task 2). Text marked
   Latin-1 always converts. Reference: `research/requirements-review/text_rule.R`.
4. Good text survives the trip in any session: the local store writes its JSON bytes unchanged, and
   text read back from S3 and from a git commit is read as UTF-8.
5. The message gives the way out. In a UTF-8 session: the place (for a table, the column and the
   first bad row), and `read.csv(file, fileEncoding = "latin1")` or `iconv()`; for a synced file,
   saving it as UTF-8. In any other session: restart R with a UTF-8 locale.
6. Every refusal that includes such text has the class `datom_text_not_utf8`; a metadata refusal
   keeps `datom_custom_value_unstorable` as well.
7. The messages of `datom_repo_commit()`, `datom_repo_set_data_store()` and
   `datom_repo_attach_governance()` go only into git commits, which keep their bytes; unchanged.
8. No stored data is tested on a read: tables already stored read as they do now. A tag filter
   argument (`datom_find_member(tags =)` and its relatives) goes through the same check as a
   written tag.
9. **Messages show names and error text exactly as written**, braces included. Text datom did not
   write (a column's name and class, a file name, a path, a name read from a stored document,
   another error's message) goes into a message as data, or through `.datom_cli_literal()`, which
   doubles its braces; a line holding several values is formatted with them as data first. Bytes
   that are not UTF-8 are shown as `<e9>`. This covers every such message, the one `datom_sync()`
   raises from a file's failure included.
10. **The git identity is not refused** (decision 8). `.datom_git_signature()`, which every commit
    and history entry takes its identity from, treats a name or email that is not valid UTF-8 as an
    empty one, so it gets the stand-in and the note a missing identity gets today, and marks a
    valid one UTF-8, whatever the session's locale.
11. **Sets order their tags by UTF-8 bytes** (decision 12): tag keys and values, in the hash
    (`datom-sv1` and its reference script) and in the set's file. A radix sort compares a Latin-1
    string by its Latin-1 bytes, so tags mixing that mark with UTF-8 text gave one `data_sha` when
    written and another when read back. No other set's hash moves, the goldens included.

### R13. One version for one meaning

1. `datom_write()` drops repeated parents and sorts them by `source`, `table`, `version` and
   `data_sha` (C-locale byte order), before the lineage is derived, so the lineage has one order
   too. A repeat is a record equal in all four fields.
2. An empty list given as `parents` or as `metadata` means none. Any other value that is not a list
   of the right shape is refused as today.
3. `datom-mv1` and the vectors do not change: an array keeps its order in the method. This rule is
   about what the builder puts in the document.
4. `datom_get_parents()` returns the recorded, sorted order. `datom_parent(x =)` still returns
   records in the order asked.

### R14. Missing names and parent fields

1. A column named `NA` is refused, naming its position, by `datom_write()` and
   `datom_check_hashable()`, where names are already checked (R12.9).
2. `.datom_validate_parents()` and `.datom_validate_source_lineage()` refuse `NA`, naming the entry
   and field. `nzchar(NA)` is `TRUE`, so both let it through today; the test in `test-member.R` that
   pins this is turned round.
3. Every field of a lineage entry, the extra ones included, is non-empty text (decision 11), and
   has a name that is not empty, not `NA` and not used twice, `project`, `table` and
   `version_sha` included (decision 13). jsonlite renames such a field in the file.

## Where the brief and the code differ

1. **The brief says every site other than the commit lookup parses metadata with
   `simplifyVector = FALSE`.** Two more parse `metadata.json` with `TRUE`: `datom_validate()`'s
   per-artifact check and `.datom_restore_set_payload()` in `R/write-steps.R`. Neither computes an
   id: they read only `kind`, `data_sha` and `document_sha`, which are plain text either way. The
   brief's point holds for every site that computes an id, so R5 changes only the commit lookup.
2. **The layering test is a placement constraint, not only a missing line.** The prototype puts the
   exact-number writer and the id in one new file. The storage writers sit in the storage block and
   may not call up into the documents block, where the hashing rules are, so one file cannot hold
   both (R8).
3. **The Python reference does not read `mv1_vectors.json`.** It reads tab-separated lines
   (`<id>\t<document>`), so it cannot be dropped into a workflow as it is (decision 6 changes it
   to read `mv1_vectors.json`).
4. **The brief does not say what stops a writer that meets a method it does not know.** The error
   of R2.2 would fire wherever an id is computed, including in the middle of a write (change
   detection reads the stored document; heal's publish reads the clone's), which a refusal must
   never do. Today no such document can exist. R7.3 refuses it at the door.
5. Checked and right: the cited lines in `R/write-steps.R`, `R/utils-local.R`, `R/utils-s3.R`,
   `R/set.R` and `R/repo.R`; the doc lines; that a history entry and a manifest entry carry no custom
   metadata, so only the three writers of R4.2 need exact numbers; that `integer64` values are
   accepted today (refused from 0.3.0, decision 5); that datom-py 0.1.0 computes no version id and has no field-vocabulary check, so
   `version_algo` changes nothing for it.

## Out of scope

- Unicode normalisation of text (R1.4).
- Accepting date-times. Possible later without breaking anything; refusing them later would break.
- Repairing text a `C` session already stored damaged (no rescue of earlier states; datom is
  experimental).
- Rescue for projects a released datom wrote: 0.3.0 does not write to them (R6.1).
- datom-py computing version ids.
- Accepting `integer64` in custom metadata (#171).

## Decisions

| # | Decision | Why |
|---|---|---|
| 1 | The version id is computed from the values, not from JSON text (#98, option 2). The method is `datom-mv1`. (Owner, brief) | The id must not move when jsonlite's formatting does, and must agree across machines and languages. |
| 2 | Numbers in custom metadata are stored exactly; nothing is rounded, in the file or in the id (#157). (Owner, brief) | A value passed must come back as passed, and two different values must not share a version. |
| 3 | `metadata` holds plain values only: text, numbers, `TRUE`/`FALSE`, dates, factors (as labels), and vectors or lists of these, with or without names. Names on a vector are kept. Anything else is refused, naming the place, before anything is written. (Owner, brief) | One checked form that the id, the file and storage all share, so they cannot disagree. |
| 4 | Text R cannot turn into UTF-8 is refused, naming its place, with nothing changed; all other text is stored as given, with the same ids, in any locale (#169). (Owner, 2026-12-24) | Today such text is saved damaged, stops a write partway, or leaves a version nobody can read. |
| 5 | A value with any class other than `Date` or factor is refused, classed text such as `glue` and `integer64` included. (Review of `fe9e4b2`, point A; `integer64` added to the refused by the owner, 2026-12-24) | One short rule; accepting more later breaks nothing. `integer64` needs the most careful conversion of any kind, and nobody has asked for it (#171). It does stop a write that 0.2.0 accepts. |
| 6 | The Python reference reads `mv1_vectors.json` and runs in the parity workflow beside the R one; if a runner has no Python 3, R only. (Point B) | It then needs only Python's standard library. |
| 7 | No new shared reader case. (Point C) | No read behaviour changes; datom-py 0.1.0 read a project written with the new documents. |
| 8 | A git name or email that is not valid UTF-8 counts as a missing one (replaces open point D). (Owner, 2026-12-24) | A write with no name set goes through today, so refusing an unreadable one would be stricter. A refusal would also be swallowed: the history writer turns any error reading the author into `"unknown"`. |
| 9 | One version for one meaning: the order and repeats of parents, and empty parents or metadata, make no new version. (Owner, 2026-12-24) | `datom-mv1` would keep the difference for good, and a laptop and CI that list the same inputs in another order would get different ids. Every id moves once in this release anyway. Replaces an October decision that datom keeps the order given and the caller sorts, which is not recorded in this repo. |
| 10 | The rest of the review of `db27820`: a column named `NA` and an `NA` in a parent or lineage field are refused; messages show names and error text exactly as written. (Owner, 2026-12-24) | Each changes what a write accepts, or what a message says about it. |
| 11 | Every field of a lineage entry, the extra ones included, is non-empty text (closes point E). (Owner, 2026-12-24) | Under `datom-mv1` a number, a `NULL` or an `NA` there would give one id from memory and another from the file, and nothing datom writes puts one there. |
| 12 | The `datom-sv1` sort by marked bytes, found building task 3, is fixed here (R12.11). (Owner, 2026-12-24) | It changes a set's `data_sha`, so it has to land before 0.3.0. Released 0.2.0 has it. |
| 13 | A lineage entry's fields each need a name of their own: not empty, not `NA`, not repeated. (Owner, 2026-12-24) | jsonlite renames such a field in the file, so memory and file differ. |

## Open with the owner

Nothing.

## Acceptance criteria

| ID | Criterion | From |
|---|---|---|
| AC1 | The package gives the pinned id for all 35 vectors, in every CI job, and the reference does in the parity workflow | R1, R10.1 |
| AC2 | Both builders write `version_algo: "datom-mv1"`, classified as not identity; a document without it gets today's id; an unknown method gets `datom_version_algo_unknown`, and `.datom_documents_version()` falls back to the recorded version | R2 |
| AC3 | Every value R3.2 accepts is written and read back as R3.3 says; every value R3.4 refuses is refused with `datom_custom_value_unstorable`, naming its place, with nothing written; the check returns on every input | R3 |
| AC4 | A number in custom metadata reads back bit-identical from the clone and from storage, and `0.05` is written as `0.05` | R4.1, R4.2 |
| AC5 | The id is the same in memory, from the clone, from storage and from a git commit | R4.4, R5 |
| AC6 | Every row of "What happens today" behaves as this spec says, through a real write | R10.2 |
| AC7 | A project written before this change gets one new version per artifact at its next write, with older versions found by id; a 0.2.0 project validates as before | R6 |
| AC8 | `schema_version` is 2 and the writer floor `0.3.0`; a new project's first manifest stamp is UTC | R7, R9 |
| AC9 | The layering test passes with no allowed wrong-way call | R8 |
| AC10 | Each new guard is recorded going red when it alone is removed | R10.9 |
| AC11 | The docs in R11 say what this spec does, with no citation of `dev/` or `.kiro/` in shipped docs | R11 |
| AC12 | A write of text R cannot turn into UTF-8, at any place in R12.1, is refused with `datom_text_not_utf8`, naming the place, with nothing uploaded, committed or changed | R12.1, R12.3, R12.5, R12.6 |
| AC13 | In a `C` session, text marked UTF-8 or Latin-1 is stored byte for byte as UTF-8, has the same ids as in a UTF-8 session from memory, clone, storage and git, and an identical write reports no change | R12.2, R12.4 |
| AC14 | A write is refused, with that refusal's own class and before it writes anything, when a document it checks holds an unknown method, an unknown field or a newer format. It checks the project's manifest and the metadata of what it is writing; if its pull brought in any commit, it checks every table's and set's metadata | R7.3, R7.4 |
| AC15 | A name, path or error text holding braces is shown in its message exactly as written, through `datom_sync()` too | R3.5, R12.9 |
| AC16 | A git name or email that is not valid UTF-8 gives the stand-in and the note, and the write goes through; a UTF-8 one is stored as given in a `C` session | R12.10 |
| AC17 | Parents in another order or repeated, and empty parents or metadata, make no new version; the lineage recompute still equals the record | R13 |
| AC18 | A column named `NA`, `NA` in a parent or lineage field, and a lineage field with no name or a repeated one, are refused naming the place | R14 |
| AC19 | For any lineage entry a write accepts, the id is the same from memory and from the file | R14.3 |
| AC20 | A set whose tags mix Latin-1-marked and UTF-8 text has the `data_sha` and file of the same set in UTF-8, and writing it back unchanged records nothing; package and reference agree | R12.11 |
