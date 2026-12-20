# Shared reader cases

Small datom stores written by R datom, each saved with the result any reader must produce. R datom's test suite runs every one (`test-reader-cases.R`), and so does the Python reader ([amashadihossein/datom-py](https://github.com/amashadihossein/datom-py)), which fetches this folder from a pinned commit of this repo. A reader passes when it reads what R reads and refuses what R refuses.

For now this README is the written read contract. The rules each case exercises are the route cards in `dev/datom_pathways.md`: "Given table + version, read data", "Given a repo, decide whether this build can read it", and "Given a set + version, resolve its members".

## What a case is

```
<case-name>/
  case.json     what to call and the expected result
  storage.zip   a datom store exactly as R datom wrote it (and edited, for refusal cases)
```

`storage.zip` unpacks to a `datom/` folder: the folder a reader's local store points at holds it, so the store root is wherever you unpack the zip. It is a zip rather than a folder because every datom store has `.metadata/` folders, and `R CMD check` flags hidden folders in a package. Being binary also means git cannot change the line endings of files that are hashed byte for byte.

A case's store holds only the artifacts its call touches, plus the project manifest, to keep the cases small.

`case.json`:

| Field | Meaning |
|---|---|
| `description` | What the case is about |
| `generated_with` | The datom version that wrote it |
| `call` | What to run: `op` plus its arguments |
| `expect` | What R datom returned on this storage |
| `edited` | For cases made by editing the written files: what was changed |

Operations (`call.op`) and their arguments:

| `op` | Arguments | R | Python |
|---|---|---|---|
| `read_table` | `name`, `version` | `datom_read()` | `datom.read()` |
| `read_set` | `name`, `version` | `datom_get_set()` | `datom.get_set()` |
| `fetch_member` | `set`, `set_version`, `member`, `tags`, `version` | `datom_fetch_member()` | `datom.fetch_member()` |
| `history` | `name`, `n` | `datom_history()` | `datom.history()` |
| `list` | none | `datom_list()` | `datom.list_artifacts()` |

The project name is always `STUDY_001`. `version: null` means the current version.

A successful table read expects `version` (the full recorded id), `data_sha` (which data file was chosen), `nrow`, `ncol`, `colnames` and `arrow_types`. Types are compared by name rather than values: both languages read the same file bytes, and the hash check proves they are the same bytes. Names are as R arrow prints them. pyarrow prints two kinds differently, so a reader outside R rewrites them before comparing:

- **Factor (dictionary) columns.** pyarrow adds `ordered=0`, which R arrow leaves out, and spells `ordered=1` as `ordered`.
- **Labelled columns.** R arrow stores them as an R-only extension type, which the cases record as its storage type (`double`). Outside R the column is that storage type.

A refusal expects `{"ok": false, "error": "<name>"}`, using a name from the table below.

A successful read that shows notes also expects `notes`: the lines of the notes message, header first, as an array (see "Notes" below). A case without `notes` expects none to be shown.

## Notes

An entry of an artifact's `version_history.json` may carry `notes`: an array of objects, each with a `text` string. A later feature writes them, to say for example that rows were erased from a data file without changing its version id. A table read shows them (`read_table`, and `fetch_member`, which reads a member's table); reading a set (`read_set`) shows none. Cases: `notes-shown` and `notes-malformed`.

**Which notes.** Every history entry whose `data_sha` is the data file read, in the order the entries appear in the file, and the notes within each entry in their order. A metadata-only change records a new entry on the same data file, so a read can gather notes from several entries.

**Skipped, never an error or a warning:** `notes` that is not an array; a note that is not an object (a string, an array); a note whose `text` is missing or is not one string; a text that is empty after cleaning.

**Outside the shared rule: a text holding an unpaired UTF-16 surrogate escape** (such as `\udc00` alone). JSON leaves its meaning undefined, and R's JSON reader decodes these inconsistently, so no case pins them. R skips a text that is not valid UTF-8 once read, which covers an unpaired low surrogate. Python should skip a text holding any code point in U+D800-U+DFFF, which also keeps the warning from failing on a strict UTF-8 stream.

**How each text is shown**, in this order:

1. The text ends at its first U+0000. R strings cannot hold that character, and R's JSON reader ends the string there when it reads `\u0000`, so the rest is not shown. Python: `s.split("\x00", 1)[0]`.
2. Every control character becomes a space: Unicode category `Cc` (newline, tab, ESC and U+0080-U+009F included) and the bidi controls U+202A-U+202E and U+2066-U+2069. R: `gsub("[\\p{Cc}\u202A-\u202E\u2066-\u2069]", " ", x, perl = TRUE)`. Python: `unicodedata.category(c) == "Cc"` and the same bidi list. There is no other ANSI step: what is left of an escape sequence (`[31m`) shows as text.
3. Runs of U+0020 collapse to one, and both ends are trimmed of U+0020. Only U+0020: a no-break space or another Unicode space is kept. R: `gsub(" +", " ", x)`, `trimws(x, whitespace = " ")`. Python: `re.sub(" +", " ", s)`, `s.strip(" ")` (not `\s` or a bare `strip()`).
4. A text now empty is skipped.
5. A text longer than 500 code points is cut to its first 500, followed by ` ... [truncated]`. Code points: R `nchar(x, type = "chars")`, Python `len(s)`.
6. Repeated lines are removed, keeping the first. Two notes repeat when their lines from step 5 are equal, the marker included: a text of exactly 500 code points and a longer one with the same first 500 both show.
7. At most 10 are shown, counted after step 6; then a line `  ... and N more` gives how many were left out.

**The message**, one per read:

```
Notes on dm, version 4e5101f4:
  - Rows for 2 people erased on 2027-03-01 under request 123.
  - <a text cut at 500 code points> ... [truncated]
  ... and 3 more
```

The header names the table as the call passed it and the first 8 characters of the version read. Each note follows `  - `. `expect.notes` holds these lines without line breaks. The text is never used as a template: `{` and `}` print as themselves.

| Reader | How the notes arrive |
|---|---|
| R | One message condition of class `datom_version_note`, with the note lines in its `notes` field. `suppressMessages()` silences it. |
| Python | A warning; its class is chosen in [datom-py#10](https://github.com/amashadihossein/datom-py/issues/10). |

## Never edited once committed

A committed case is never regenerated or edited. New behaviour gets a new case. This keeps every future version of both readers honest about every old store, and is the rule for every fixture here (`../README.md`).

## Error names

Each language-neutral name maps to one R condition class. R's test checks the error's **own** class (its first), so an error re-wrapped on the way out fails. The mapping is `rc_error_class()` in `helper-reader-cases.R`; keep it and this table in step.

| Case error | R condition class | Python |
|---|---|---|
| `schema_unsupported` | `datom_schema_unsupported` | `SchemaUnsupported` |
| `schema_invalid` | `datom_schema_invalid` | `SchemaInvalid` |
| `kind_mismatch` | `datom_artifact_kind_conflict` | `KindMismatch` |
| `integrity_mismatch` | `datom_parquet_integrity_failure` (tables), `datom_set_integrity_failure` (sets) | `IntegrityMismatch` |
| `document_sha_missing` | `datom_set_document_sha_missing` | `DocumentShaMissing` |
| `set_member_malformed` | `datom_set_member_malformed` | `SetMemberMalformed` |
| `member_ambiguous` | `datom_member_ambiguous` | `MemberAmbiguous` |
| `member_not_found` | `datom_member_not_found` | `MemberNotFound` |
| `version_not_found` | `datom_version_not_found` | `VersionNotFound` |
| `version_ambiguous` | `datom_version_ambiguous` | `VersionAmbiguous` |
| `invalid_address` | `datom_invalid_sha` | `InvalidAddress` |

Warnings: `governance_attached` (a plain warning in R, matched by its message; `GovernanceAttachedWarning` in Python). It appears in a successful case's `expect.warnings`.

## Adding a case

1. Add a `make_case(...)` call to `dev/reader-cases/generate.R`. A new error name also needs a row in the table above and in `rc_error_class()`.
2. Install the datom under development (`devtools::install()`), then run `Rscript dev/reader-cases/generate.R` from the package root. It adds the new case and leaves the others alone. It stops if a refusal does not carry the class the table names.
3. Run `devtools::test(filter = "reader-cases")`.
4. In the Python reader, bump the pinned commit in its own commit. If it cannot handle the case yet, it lists the case as skipped with the reason, never silently.
