# Engineering notes: documents block

The documents block: metadata.json, version history, the manifest, forward compatibility, the connection object's fields.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-documents.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **A metadata field name that is CLASSIFIED but not yet WRITTEN is invisible to carry-forward, so
  classifying one early is not free.** The keep-unfamiliar-fields rule
  (`.datom_carry_unknown_fields()`) rescues exactly the names a build **cannot** place -- so the
  moment a name appears in `.datom_metadata_identity_fields` or
  `.datom_metadata_excluded_fields`, the rule stops seeing it. If a document then arrives from a
  newer datom carrying that field, this build rewrites the document without it. On the *not-identity*
  list the loss is **silent**: the field takes no part in `metadata_sha`, so no version moves and
  nothing in the output says anything happened. `document_sha` is the live example and the reason this
  entry exists -- classified by the reader-side schema work before any code produced it, and now the
  one name in the vocabulary that no builder emits. It is safe only because the task that starts
  writing it puts it in `version_history.json`, whose entries are appended to rather than rebuilt.
  **So: classify a field in the same change that starts writing it.** If you genuinely must classify
  earlier, add the name to the exception vector in the classification test
  (`test-utils-sha.R`) with the reason, which is what makes the next person meet the decision instead
  of inheriting it.

- **Write a document that can hold `custom` with `.datom_to_json()`, never `toJSON()` or
  `write_json()`.** Both round to four decimals, so `4e-05` is stored as `0`. The three writers
  that can hold it are the clone's `metadata.json` and the two storage JSON writers. It writes
  numbers only under `custom` in full; every other byte is what `toJSON()` writes.
  `write_json()` passes `useBytes = TRUE`, so whatever replaces it must too.

- **jsonlite renames a list element with no name, or a repeated one** (`list(a = 1, 2)` is
  written `{"a":1,"2":2}`; two `a`s become `a` and `a.1`), so memory and file differ and say
  nothing. Refuse such names in anything a document records from the user.

- **A document with no `version_algo` is hashed as JSON text** (one that names `datom-mv1`, as
  every document written from 0.3.0 does, is hashed from its values, see identity.md). For the
  older kind `.datom_compute_metadata_sha()` hashes `jsonlite::toJSON()` output with `serialize = FALSE`, not the R object. This is critical — R's `serialize()` is type-sensitive (`10L` ≠ `10`), so metadata round-tripped through JSON would produce a different SHA. Test id stability with a JSON round-trip, for either kind.

- **metadata SHA selects fields by ALLOWLIST, and the obligation runs the other way from what you
  would guess.** `.datom_compute_metadata_sha()` hashes exactly the fields named in
  `.datom_metadata_identity_fields` and ignores every other key. So **adding a field to a metadata
  builder without classifying it silently removes it from identity** -- the opposite of the old
  exclusion-list behaviour, where an unclassified field silently *entered* identity. (Superseded
  wording, retained because it inverts: "adding new metadata fields that should NOT affect
  versioning must be added to the `volatile` vector".) Every new field goes in one of two places:
  `.datom_metadata_identity_fields` if it is content, `.datom_metadata_excluded_fields` if it is
  not. The test `every field a metadata builder emits is classified` derives its inventory from the
  builder rather than hardcoding names, so it **fails** until you choose -- and it is the only test
  that catches this direction, because an ignored field leaves every pinned hash untouched
  (verified by adding a junk builder field: the goldens stayed green, that test went red).

- **The exclusion list is not the same idea as "volatile".** `parquet_sha`, `size_bytes`,
  `created_at` and `datom_version` are volatile in the drift sense; `schema_version` and
  `document_sha` are on the list for their own reasons (container format, and stored-bytes
  integrity); `column_hashes` is there only because it is **retired** -- no longer written, but
  carried by 0.1.1/0.1.2 files. Read the comment block above each constant rather than assuming
  the rationale.

- **Retiring a metadata field means: stop writing it, keep classifying it.** Deleting the name
  from `.datom_metadata_excluded_fields` looks like tidy cleanup and breaks two things at once:
  the write-side vocabulary check refuses every repo whose files still carry the field, and past
  that check `.datom_carry_unknown_fields()` copies the previous version's value onto new data --
  for `column_hashes`, digests of data that is no longer there. Kept known, the field is placed
  and so dropped on the next rebuild. Record the name in `metadata_retired_fields` in
  `test-utils-sha.R`, which asserts it is neither emitted nor forgotten. Verified by probing: with
  the name removed and the door held open, a planted `column_hashes` survived a write of new
  data.

- **S3 namespace check swallows connectivity errors**: `.datom_check_namespace_free()` in `datom_init_repo()` warns but doesn't fail on network errors — offline init still works, S3 push will fail later anyway.

- **Namespace-check S3 client in `datom_init_repo()` needs `session_token`**: the temporary check client is built directly via `.datom_s3_client()`; pass `session_token = store$data$session_token` or STS temporary creds make the HeadObject fail, the tryCatch downgrades it to a warning, and the "namespace already occupied" guard is silently skipped. No `endpoint` is available at that call site (neither `datom_init_repo()` nor the store carries one).

- **`conn$gov_backend` is the 12th interface field (C6)**: set to the governance store's backend (`"s3"`/`"local"`) independent of `conn$backend`; NULL on solo projects. `.datom_conn_for(conn, "gov")` resolves gov-scoped storage dispatch from `gov_backend`, NOT `conn$backend` — so a mixed-backend project (data on S3, gov on local) routes each scope correctly. If `gov_backend` is NULL and a caller forces a gov-scoped op, the sub-conn has `backend = NULL` and storage dispatch fails on first IO — correct, since gov-only commands gate on `.datom_require_gov()` first.

- **`datom_conn` carries `gov_root = NULL` for no-gov projects**: `is.null(conn$gov_root)` is the canonical "no governance attached" test. Do not use `is.null(conn$gov_client)` -- local-backend gov conns also have `gov_client = NULL` by convention. `.datom_require_gov(conn, what)` encapsulates the uniform error; call it at user-facing function entry for gov-only commands.

- **Gov-guard messages intentionally name datomanager — this is NOT a C1 violation**: `.datom_require_gov()` and the `datom_get_conn()` "governance store ignored" warning deliberately point users to `gov_attach()` / `gov_decommission()` "(from the datomanager package)" (design Component 8 / Task 5.2). C1 / R6 mean datom has no **hard runtime dependency** on datomanager — it must load and run without it installed and must not fail mysteriously. A helpful guidance string naming the companion package is the sanctioned UX. Do NOT "fix" these messages to strip datomanager — a solo E2E that asserted the gov error must *not* name datomanager was the bug, not the message. The correct solo assertion: the error mentions `governance` and points to `gov_attach`.

### The manifest's artifact list, and the two ways a fixture goes quietly wrong

Landed 2026-09-08 with the `manifest$tables` -> `manifest$artifacts` rename. Three things to know
before touching a manifest or a manifest fixture.

- **Never write a fallback for the old key.** `.datom_read_manifest()` returns the document in
  **current shape** -- a document written in an older shape is converted on the way through, in
  memory, and the file is left alone. So `manifest$artifacts %||% manifest$tables` at a call site is
  not defensive, it is a second implementation of the conversion: the next format change then has to
  edit every copy, and the one it misses fails silently. The conversion has exactly one home,
  `R/manifest-upgrade.R`, reached from exactly two places (the shared reader, and the entry updater
  before it edits the file).

- **A fixture in the current shape needs BOTH the version and the kind.** A hand-built manifest that
  declares `schema_version = 2` but leaves `kind` off its entries reads as a manifest with **zero
  tables**, because the counters filter on `kind == "table"` and there is deliberately no
  missing-`kind` fallback. Nothing errors. A fixture that declares **no** version is a valid v1
  document and gets converted, `kind` included, so it works -- which is the trap: the two failing
  spellings look more alike than the two working ones. If a count comes back zero for no visible
  reason, check the fixture's entries for `kind` first.

- ~~**A test that needs a set has to hand-build one.**~~ **SUPERSEDED 2026-09-13: `datom_write_set()`
  exists, so a real set is writable in a test.** What it costs is one extra fixture step -- the two
  gates read `.datom/project.yaml` for `mode: product` and a `set:` name, and nothing in datom writes
  either field yet, so the fixture writes that file itself via `write_product_config()` in
  `helper-mock.R` (shared, unlike the per-file project fixtures, because it is one fact about one
  file's format and three test files need it). Prefer a real write over a hand-built entry: a
  hand-built row can disagree with what the writer actually produces, which is the disagreement the
  row-vocabulary and rebuild-parity tests exist to catch. The original entry, retained because the
  reasoning still applies to any counter added before something writes the shape it counts: nothing
  wrote a `kind = "set"` entry, so every counter filter passed against a tables-only manifest whether
  or not the filter was there. Any change to a counter needs a fixture holding a set entry beside
  table entries, and the assertion worth making is that the **counted** numbers
  (`datom_summary()`) and the **stored** `summary` block agree -- a filter applied to one and not the
  other is invisible until they are compared.

- **`tables` still exists as a return-value field in three places** and must not be swept:
  `datom_status()$tables`, `datom_validate()$tables`, and the per-table results in `datom_sync()`'s
  result. A `grep tables` across `R/` hits all three. Renaming them is a separate breaking change to
  three public shapes.

### Adding a field to a metadata document is not the same size of change on each list

Landed 2026-09-10 with `kind` (which kind of artifact the document describes) entering per-artifact
metadata. Two lists exist -- `.datom_metadata_identity_fields` (hashed into the version) and
`.datom_metadata_excluded_fields` (known and deliberately not hashed), both in `R/utils-sha.R` -- and
which one a new field lands on decides whether the release is free or costs every artifact a version.

- **A field added to the IDENTITY list re-mints one version for every existing artifact.** Change
  detection recomputes the document's identity from the stored document and compares it with the
  recorded version (`.datom_has_changes()`), so a document that has gained an identity field
  disagrees with its own recorded version. The next write of each artifact therefore reports
  `metadata_only` and records a version, on content that never moved -- once per artifact, at its
  next write, in every repo. **This is a design decision, not a defect to fix at implementation
  time.** Take it deliberately, and say it in NEWS: the cost is bounded and in the safe direction,
  because `data_sha` does not move, so the storage address does not move, the payload is reused and
  nothing is re-uploaded.

- **A field added to the excluded list costs nothing**, which is why `schema_version`,
  `original_format` and `document_sha` are all there. The question to ask is never "is this field
  cheap" but "can two artifacts that differ only in this field be allowed to share a version".

- **Adding either kind still forces every writer in the fleet to upgrade**, through the vocabulary
  check rather than through identity, so "additive is free" is only ever free *for readers*. See the
  forward-compatibility section of `.github/copilot-instructions.md`.

- **Both lists are guarded by tests that fail when a builder gains a field, in both directions**
  (`test-utils-sha.R`): every field a builder emits must be classified, and nothing may be classified
  before a builder emits it. The second arm carries an exception vector that is currently empty. They
  are not tests to update -- they are where the decision gets made.

### A field only storage may carry has to be merged, not appended

Same task. `version_history.json` exists in two copies -- the clone's, which is committed, and
storage's -- and `commit_sha` can only ever live on the second, because the clone's copy is *inside*
the commit that would name it. The shape of the defect that follows is general:

- **The upload sends the whole file, so it overwrites rather than adds.** One function uploads
  that file, `.datom_push_metadata_s3()`, reading the clone's copy; every route reaches it through
  the one publish path, `.datom_publish_artifacts()`. (There were three until #155 moved the
  metadata-only route, `.datom_sync_metadata()`, and the repair, whose `.datom_sync_one_artifact()`
  is deleted, onto that path.) Without a merge the field survives on the newest entry only, and
  the loss happens on the **second ordinary write** of an artifact -- not in the repair verb, which
  is where the design notes had put the hazard. Derive the list of upload sites (`grep -n
  version_history R/*.R`) rather than trusting a count written down anywhere.
- **Preserving is not enough on its own.** "An older build may strip this, and that is fine because
  the value can be recomputed" is only true if something recomputes. An implementation that merely
  carries the stored value forward passes every test about the field and quietly removes the
  property that made stripping acceptable. Both halves, in one shared helper: keep what storage has,
  work out only what is missing.
- **Version-history entries have no field vocabulary**, unlike `metadata.json` and the manifest, so
  adding a field there trips no writer refusal and needs no format bump. Convenient, and it also
  means nothing stops an old build from stripping it -- state that at the code site rather than
  treating the asymmetry as an oversight.

### The writer floor

`.datom_min_writer_version` (`R/forward-compat.R`) is the oldest datom a repo accepts writes from,
once a build of this release has created it, written to it or repointed it. Added by
s3-credential-function (2026-12-01).

- **Whoever raises the constant bumps `DESCRIPTION`'s `Version` to at least the same number in the
  same change.** The installed version is checked against the floor, so a `dev` build below it
  refuses its own repos and the suite fails everywhere. `test-writer-floor.R` has a test that the
  installed version meets the constant.
- **Raise it only for a real incompatibility**, and only as a minor version: a CRAN fix of the
  previous release is a patch bump made from `main` without the feature, and must not pass.
- **It rises only in a command's own commit** (`datom_init_repo()`, `datom_write()`,
  `datom_write_set()`, `datom_repo_set_data_store()`), never in a commit of its own: a commit takes
  the whole index, so a separate one would carry the user's staged files, and `datom_sync()` reads
  a moved HEAD as a write that failed partway. A write that stops after raising it and before its
  commit leaves the edit uncommitted; every pull puts `project.yaml` back when that is its only
  change (`.datom_reset_floor_leftover()`), and says so.
- **Not every older build is stopped**: 0.2.0 checks a copy taken at connect, in its writes only,
  and releases before 0.2.0 never read the field. Describe the floor with that split (the help's
  "Which datom may write to a repo" in `?datom_write`).


### Notes on version-history entries (#165)

`datom_read()` shows the `notes` of every history entry on the data file it reads
(`R/version-notes.R`). The full rule and steps are in the shared reader cases' README
(`tests/testthat/fixtures/reader-cases/README.md`, "Notes"), which datom-py follows. Traps met
building it:

- **A JSON array and a JSON object both arrive as R lists** (datom reads JSON with
  `simplifyVector = FALSE`); only the names tell them apart. `notes` must be an unnamed list and
  each note a named one.
- **Write a character range above U+00FF with R's `\u` escapes, not PCRE's `\x{...}`.** When both
  the pattern and the text are plain ASCII, R compiles the pattern byte by byte, and `\x{202A}`
  fails to compile, so every plain-ASCII note would error. With `\u` the pattern is UTF-8.
- **jsonlite ends a string at an escaped `\u0000`**, because an R string cannot hold the character.
  Python keeps it. The rule pins R's behaviour (a text ends at its first U+0000), and a test writes
  the escape into the stored JSON text, since no R value can carry it.
- **A note is data**: never a cli or glue template. The message is built in base R
  (`message(structure(class = c("datom_version_note", "message", "condition"), ...))`).
- **A note added to storage's copy of the history alone does not survive the next write**, which
  uploads the clone's history. Whatever later writes notes must commit them to git.
