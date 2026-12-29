# datom 0.3.0

A command that stops partway now finishes when you run it again, you can write
without a GitHub token, and S3 keys can come from a function. Some changes break
what worked in 0.2.0. They come first.

## Breaking: existing projects and teammates

* **0.3.0 reads a project made before 0.3.0 but does not write to it.** Keep using
  your old release for it, or start a new project. History is not carried over.
* **Everyone who writes to a 0.3.0 project needs 0.3.0.** It refuses writes from
  0.2.0, but not from 0.1.x or 0.2.0's `datom_repo_*` commands (`?datom_write`).
* **Upgrade readers before governance moves data to another service.** A 0.2.0
  reader still goes to AWS, and may read the old copy (`?datom_get_conn`).
* **Only the publish branch writes to storage**: `"main"`, or your
  `datom_init_repo(publish_branch = )` (#156, `?datom_write`).

## Breaking: connecting and S3

* `datom_store()` stops for an `https://` `data_repo_url` with no `github_pat`,
  which used to make a reader. Readers leave out `data_repo_url` (#134).
* A folder `data_repo_url` with no token now makes a writer, so `datom_get_conn()`
  with no `path` stops. Readers leave it out here too (#134, `?datom_store`).
* SSH, `http://` and `git://` addresses are refused, also for a clone that already
  pushes over SSH. Use `https://` or a folder (#134, `?datom_store`).
* `datom_get_conn()` no longer takes `endpoint`. Give it to the store:
  `datom_store_s3(endpoint = )` (#134).
* S3 requests go only where the store says. With no `endpoint`, it now stops if
  `AWS_ENDPOINT_URL*` is set, or for a region such as `cn-north-1` (#134).
* `endpoint_url` in `~/.aws/config` is ignored, with no warning. Give the store
  `endpoint =` instead (#134, `?datom_store_s3`).
* On an S3-compatible service, a project made before 0.3.0 now stops a developer
  connection ("Store/config mismatch"). Connect as a reader to read it (#134).
* An S3-compatible service must accept a conditional upload with a SHA-256
  checksum, or every write stops (#155, `endpoint` in `?datom_store_s3`).

## Breaking: writing

* `metadata` takes only text, numbers, `TRUE`/`FALSE`, `Date` and factor values,
  and lists of these (#98, #157, `?datom_write`).
* `metadata` refuses `NA`, `NaN` and `Inf` (lookups by version failed on them), and
  `NULL`, matrices and blank or repeated names (#98, #155).
* An `integer64`, which 0.2.0 accepted, is refused too. Run `library(bit64)`, then
  `as.numeric()` on it (#157, `?datom_write`).
* A column named `NA`, an `NA` in a parent or lineage field, and a lineage field
  with no name or a repeated one are refused (#98, `?datom_write`).
* **Text R cannot turn into UTF-8 stops a write.** A Latin-1 CSV that 0.2.0
  imported is refused, and `datom_sync()` still imports the other files (#169).
* Tables 0.2.0 stored with such text still read. Writing one into a new project
  stops until you convert it with `iconv()` ("Text" in `?datom_write`).
* **datom's own files (`metadata.json` and the like) are not for hand edits.** A
  write now undoes the edit or stops on it (#155, `?datom_write`).
* `datom_write(conn, name =)` no longer commits such an edit. Change metadata with
  `datom_write(conn, data, name, metadata = )` (#155).
* A write or `datom_sync()` stops while another table or set has unfinished work.
  `datom_validate(fix = TRUE)` finishes it (#155, `?datom_write`).
* `datom_sync()` can now stop early even with `continue_on_error = TRUE`. Run what
  the message says, then the same call again (#155, `?datom_sync`).
* A merge datom did not start now stops datom's writes, pulls and commits until
  `datom_pull(conn, finish_merge = TRUE)`, or you abort it (#155, `?datom_pull`).
* `datom_validate(fix = TRUE)` now raises an error when the repair cannot run,
  instead of returning `fixed = FALSE` (#155, `?datom_validate`).

## A command that stops partway finishes on a re-run

* `datom_write()`, `datom_write_set()`, `datom_sync()`, `datom_init_repo()` and
  `datom_validate(fix = TRUE)` can stop at any step. Each step is tested that way.
* Run the same call again, or the fix its message names. Readers never see a partly
  written version (#155, "If a write stops partway" in `?datom_write`).
* The data file now goes to storage first, so a write stopped early can leave one
  that no version names. 0.2.0 could instead leave a version nobody could read.
* Every write first pulls teammates' commits, and settles a clash in the project's
  manifest by itself (#155).

## Shared projects

* **A refused push now stops the command** (`datom_push_not_allowed`). 0.2.0
  reported success and published a version the git remote never received.
* `datom_repo_switch()` moves a clone to another branch, for example back to the
  publish branch (#156, `?datom_repo_switch`).
* The `datom_repo_*` commands that commit or push now pull first, and never commit
  a half-finished datom write (#134, #155, `?datom_repo_commit`).
* Those commands also say when what they push holds a version that readers cannot
  see yet (#155).
* `datom_validate(fix = TRUE)` now repairs even if nothing looks wrong, and
  `datom_validate()` reports `manifest_mismatch_s3` (#155, `?datom_validate`).
* `datom_sync_manifest()` compares with the last commit and has a new status,
  `unpushed` (#155, `?datom_sync_manifest`).
* With governance, a write stops unless `ref.json`, `project.yaml` and the
  connection name one data location (#134, `?datom_repo_set_data_store`).
* `ref.json` now records the endpoint, and a connection follows its whole location.
  It says when that is not standard AWS (#134, `?datom_get_conn`).
* New classes to catch: `datom_unfinished_work`, `datom_pull_blocked`,
  `datom_init_folder_taken` and `datom_init_manifest_failed` (#155).
* `datom_init_repo()` on a folder that already holds a project now refuses before
  creating a GitHub repo (#155, `?datom_init_repo`).

## Writing without a GitHub token, and S3 keys from a function

* A folder (local, network or `file://`) can be the git remote, with no token.
  `datom_init_repo(create_repo = TRUE)` creates it (#134, `?datom_store`).
* `datom_get_conn()` stops if a folder remote is missing, is not a git repo or
  cannot be written to.
* `datom_store_s3()` and `datom_store_s3_creds()` take `credentials =`, a function
  returning the keys, for single sign-on (#134, `?datom_store_s3`).
* S3 requests are signed only with the store's keys, never with keys from
  environment variables, `~/.aws` files or instance metadata (`?datom_store_s3`).
* An expired login stops a command with `datom_credentials_failed`. Log in and run
  it again (#134, `?datom_store_s3`).

## Versions, metadata and text

* A version id is now computed from the values (`datom-mv1`): same content, same id
  everywhere. 0.2.0's ids still read (#98, `vignette("design-version-shas")`).
* Custom metadata is kept as given: no rounding to four decimals, and a vector's
  names are part of the value (#157, `?datom_write`).
* `datom_history()` marks the version a read returns, in a new `current` column. After
  going back to earlier content it is not the first line, so use the label, not
  `$version[1]`, to name it (`?datom_history`).
* Reordering or repeating `parents`, or passing empty `parents` or `metadata`, no
  longer makes a new version (#98, `?datom_get_parents`).
* Without a UTF-8 locale, accented text is now stored as given. Text already stored
  damaged is not repaired (#169).
* A set whose tags mix Latin-1 and UTF-8 text now has one `data_sha` (#169).
* A git name or email that is not UTF-8 no longer stops a write. datom uses its
  stand-in identity and says so (#169).
* Messages show names and error text that contain braces as written.

## New functions and error classes

* `datom_find_member()` returns the one member of a set that a name refers to,
  without reading storage (#112, `?datom_find_member`).
* `datom_read()` shows notes recorded for the data file it reads
  (`datom_version_note`). No command records one yet (#165, `?datom_read`).
* `datom_example_file()` writes an example CSV with the same bytes, and so the same
  version, on every system (`?datom_example_file`).
* Read errors now have classes: `datom_parquet_integrity_failure`,
  `datom_version_not_found`, `datom_version_ambiguous`, `datom_invalid_sha` (#129).
* `datom_set_member_malformed`, `datom_vocabulary_unknown` and
  `datom_schema_unsupported` now reach the caller under those classes.

## Git identity and GitHub

* datom no longer saves a git identity in a repo's config. Commits use the one git
  finds, or a stand-in with a note (#70, #131, #144).
* A placeholder 0.2.0 saved (`datom <datom@noreply>`) is removed at that repo's
  next commit or merge, and datom says so.
* A real identity 0.2.0 saved there stays. Remove it with
  `git2r::config(git2r::repository(path), user.name = NULL, user.email = NULL)`.
* A failed GitHub repo creation now shows GitHub's explanation and the token
  permissions needed (#70).

## Documentation, messages and requirements

* New articles: a "Get Started" that needs no account (#134), "Is datom right for
  you?", "datom for clinical data", "Troubleshooting" and "Serving a Set from
  Python" (#149).
* The old "Getting Started" article is now "Work as a team on GitHub".
* "Starting on S3" covers a company GitHub (#136), and "Version SHAs" covers line
  endings.
* Upgrade messages suggest `install.packages("datom")` first. `?datom_schema` lists
  which release reads each format (#103).
* Messages now say datomanager is planned, not yet released (#136).
* A new project's first manifest is stamped in UTC.
* `git2r` is now installed with datom. Building it from source, as on Linux, needs
  the `libgit2` system library.
* datom needs `arrow` 17.0.0, `paws.storage` 0.8.0 and `git2r` 0.33.0, or later.
* The tests need `testthat` 3.3.0, and pass without suggested packages (#92).

# datom 0.2.0

This release adds a second kind of artifact -- a **set**, which is a citable list
of exact data versions -- and renames one key in the manifest to make room for it.
The rename is the only breaking change, and what it breaks is *discovery*, not
access. Read the first two sections before upgrading a shared repo.

See `vignette("citable-sets")` for what sets are for and how to build one.

## Before you upgrade: the manifest's artifact list is renamed **[breaking]**

`.metadata/manifest.json` and `.datom/manifest.json` now list artifacts under
**`artifacts`** rather than `tables`, and every entry carries a `kind`.

* **Existing repos keep working, and there is no manual migration.** A manifest
  written before this change carries no format number; datom reads that as
  version 1 and converts it. A read converts in memory and leaves the file alone,
  so a reader with storage access and no clone is never stuck. A write converts
  the file and records the format it reached, so a repo is never half in one shape
  and half in the other.
* **Upgrade everyone who shares a repo before anyone writes to it.** The
  compatibility above runs one way. After a single write from this version an
  older datom looks for the artifact list under a key that is no longer there, so
  `datom_list()` returns an empty frame and `datom_summary()` and `datom_status()`
  report zero -- **without an error**. `datom_read()` is unaffected: the data path
  never reads the manifest, so a collaborator who knows a table name and version
  can still read it. What they lose is the ability to see what the repo holds.
* A write that converts a repo now says so and names that consequence.
  `datom_validate(fix = TRUE)` converts the copy in storage too, which is worth
  knowing because it reads as a repair rather than as a format change.
* `datom_list()` gains a `kind` column, and its empty result gains
  `current_data_sha` (and `version_count` with `include_versions = TRUE`), so
  `rbind()` of two listings no longer fails when one is empty.
  `datom_summary()` gains `set_count`. `datom_status()`'s table count now counts
  tables rather than every artifact.
* Three return-value fields still named `tables` are **unchanged**:
  `datom_status()$tables`, `datom_validate()$tables`, and the per-table results
  from `datom_sync()`. Only the manifest key moved.

## Before you upgrade: a write is refused when this build cannot account for the repo

Every manifest and every per-artifact metadata document now declares a
`schema_version`. Stamping it mints no new version for anything.

A write stops **at the door** -- before any hashing, any local file write and any
commit, so a refusal leaves nothing half-written -- when this build meets a repo
it cannot fully account for: the repo declares a minimum datom version above this
one, the manifest declares a format this build does not know, or any document
carries a top-level field this build cannot classify.

* **Reads and writes respond differently to the same evidence, on purpose.** A
  reader that meets a manifest it cannot use warns once and rebuilds the listing
  from storage rather than reporting an empty repo. A writer in the same position
  refuses. A reader that limps still answers the question it was asked; a writer
  that limps produces a file nobody agreed on.
* A too-new **per-artifact** document is refused at any role, because nothing can
  rebuild it.
* **All of this binds 0.2.0 and later.** Releases before it (0.1.0 to 0.1.2)
  have no schema check, no field check and no version floor, and none can be
  added to a build that has shipped. If a writer on one of them exists in your
  group, upgrading it is the only remedy.
* A field this build does not recognise is **preserved** rather than deleted, in
  per-artifact metadata, manifest entries, the manifest top level and
  version-history entries. So a document written by a newer datom survives a
  round trip through an older one.
* `project.yaml` now declares its own format number, separate from the repo's, so
  a manifest format bump can never refuse a config whose shape never changed. An
  unrecognised key in that file is still tolerated.

## New: citable sets

A **set** is a named, versioned list of pointers at exact versions of other
artifacts, plus free-text labels. It stores no data of its own, and reading one
needs access to the set's own project only -- so a fifty-table product can be
citable by someone entitled to none of the tables. `vignette("citable-sets")`
walks the whole arc.

* **`datom_write_set()`** writes one. It needs a repo that declares
  `mode: product` and names its set in `.datom/project.yaml`; one repo owns one
  set. Re-writing identical content is a no-op: no commit, no version, no upload.
* **`datom_get_set()`** reads one back and returns references, not data, which is
  why the verb is `get`. Every member carries a `$fetch(conn)` link that pins the
  version it was read at -- a citation, not a subscription. A member that is
  itself a set comes back as a pointer, so read cost does not grow with depth.
* **`datom_member()`** declares one member. **`datom_assemble_set()`** starts an
  empty set and **`datom_add_member()`** adds one member at a time, to a new set
  or one read back, so a bad version is reported on the line that added it. A
  set in memory holds no connection: pass `conn =` to add a member by name, and
  write with `datom_write_set(conn, x)` or `x |> datom_write_set(conn = conn)`.
* **On a product repo, `datom_sync_manifest(conn, sources = )` and
  `datom_sync(conn, manifest, sources = )` build and refresh the set** the way
  they onboard files elsewhere: map what the source projects hold, review it as
  a data frame, apply it. Tables and sets in a source are handled alike. The
  preview never proposes a removal and says which members it could not check.
  Unlike table sync, applying writes nothing: `datom_write_set()` saves the set.
  See `?datom_sync_manifest` and `?datom_sync`.
* **`datom_parent(conn, table, x = )`** takes the parent's version from the set
  you hold, resolving the name as `datom_fetch_member()` does, and returns a list
  ready for `datom_write(parents = )`. Calls with `version =` are unchanged.
* **`datom_fetch_member()`**, **`datom_list_members()`** and
  **`datom_structure_members()`** get at members: the data, a row per member per
  label, or a view grouped by label. Labels are the navigation axis -- a name is
  not a unique key, since one table at two versions is a legal pair.
* **`datom_update_members()`** and **`datom_remove_members()`** edit a set that
  already exists. Neither writes anything: they hand the edited set back and the
  write is yours. Repointing reports what moved before you write it, keeps each
  member's labels, and mints no version when nothing has moved. Edits made
  together produce one commit message naming all of them.
* A `mode: product` repo can commit your own code and `renv.lock` in the **same
  commit** as the set, with `datom_write_set(include_paths = )`, so checking out a
  set version gives you the data pointers plus what produced them. A product repo
  refuses to onboard files -- it builds its artifacts rather than importing them.
* `datom_write_set()` stops before writing anything when a member's recorded
  parents name an input that the set pins at a different version (the output
  was not derived again after its inputs moved), and when the set you pass
  belongs to another repo, by name or by project. See `?datom_write_set`.
* `datom_validate()` understands both kinds. A set is checked for members whose
  pinned versions still exist and for a recorded payload hash, without descending
  into members that are themselves sets. `fix = TRUE` can restore a set's payload
  from git when storage has lost it.
* Per-artifact metadata now records `kind`, which is part of a version's identity,
  so a table and a set can never share a version string. **Every existing table
  mints one extra version at its next write** because of it; the stored data is
  not re-uploaded, since the content hash does not move.

## New: committing your own content through datom

**`datom_repo_commit()`** and **`datom_repo_push()`** let a downstream package put
its code, lockfile or build state into the data repo without importing `git2r`.

`paths = NULL` means what `git add .` means, which is the **opposite** of what
datom's own writes do -- and that is the point: datom's own commits fire when
datom chose and must never sweep up work in progress, while these fire because
you asked. Commit is idempotent, push is convergent, and a no-op still pushes when
the branch is ahead. See `?datom_repo_commit` for what it will and will not sweep
in.

## Every version now records the commit that produced it

`datom_history()` gains a `commit_sha` column.

The value is worked out by datom, never supplied: from the commit it just made,
or recomputed from git history for a version that has none. Only the copy in
storage carries it -- your clone's copy is committed *inside* the commit that
would name it -- which is right, since the field exists for the reader who has no
clone.

**A version means content, not code**, and this is the part most likely to look
like a bug. Refactor a build script, re-run it, get identical data: no new version
is minted, and the recorded commit still points at an earlier one that does not
contain the code you are looking at. It names a commit that provably produces that
version, not every commit that could.

## Smaller changes

* Every artifact's metadata records a **`project`** field: the name the writing
  repo declares in its own config, not the label on your connection. Two people
  can label the same repo differently, and a citation has to mean one thing. No
  existing artifact gains a version for it.
* A table's metadata **no longer records `column_hashes`**, the per-column
  digests added in 0.1.1. A per-column digest lets anyone who can read the
  metadata confirm a guess about a column's values. Nothing needs doing and no
  version moves; existing files lose the field the next time their table is
  written. See "What metadata reveals about your data" in
  `vignette("design-version-shas")`
  ([#119](https://github.com/amashadihossein/datom/issues/119)).
* `datom_example_data("vs")` returns a vital-signs table for the same 48
  subjects and visits as `lb`. The other four example tables are unchanged.
* New **`datom_storage_read_json()`** on the storage extension API, for reading a
  JSON document out of a project's namespace by relative key.
* A repo whose manifest cannot be read is listed by rebuilding the index from
  storage, with one warning naming the upgrade, rather than reported as empty.
* Identity hashing now selects fields by an explicit list rather than by
  exclusion, so a field this build has never heard of no longer folds into the
  hash and reports a change on content that did not move. Every existing hash is
  unchanged ([#100](https://github.com/amashadihossein/datom/issues/100)).
* `.datom_check_git_current()` no longer compares against stale refs after a
  failed fetch ([#104](https://github.com/amashadihossein/datom/issues/104)).

# datom 0.1.2

Test-only fix for the CRAN check failures reported against 0.1.1. No package
code changed and no user-facing behaviour changed.

* Test fixtures no longer assume the machine's default git branch is named
  `master`. Fixtures that build a throwaway repository and push it to a local
  stand-in remote spelled the branch out as `refs/heads/master`, but
  `git2r::init()` honours git's `init.defaultBranch` setting -- so on a machine
  configured for any other name the push named a branch that had never been
  created, and 26 tests failed during setup. Branch names are now read from the
  fixture repository. datom's own `.datom_git_push()` already derived the branch
  that way and was unaffected.

# datom 0.1.1

Initial CRAN release. `datom` provides version-controlled data management for
reproducible scientific and clinical workflows — tables are tracked as code in
git while actual data lives in cloud storage (S3) or a local filesystem backend.

datom is experimental: the API may change without a deprecation cycle until it
reaches a stable release.

datom requires R >= 4.1.0.

## Table identity: the `datom-cv1` canonical hash

Table identity is defined by a canonical hash of a table's **values**
(`datom-cv1`), not by the bytes of its parquet serialization. Hashing the
serialization tied identity to the writer: an `arrow` upgrade or a different
compression default produced different bytes for identical data, and therefore
a spurious new version. See
`vignette("design-version-shas")` for the model and the identity decisions.

* **Pre-release `data_sha` values change, and there is no migration path.**
  Any table written by a pre-release build carries a `data_sha` computed by the
  old algorithm. Those values are not recomputed, converted, or reconciled —
  pilots should re-onboard their data.
* Three SHAs are now recorded per table: `data_sha` (content identity),
  `metadata_sha` (the version you pass to `datom_read(version = )`), and
  `parquet_sha` (the stored object's SHA-256, verified on read before parsing).
* `metadata.json` gains `hash_algo`, `parquet_sha`, and `column_hashes` — an
  ordered per-column digest index from which `data_sha` can be re-derived
  without downloading data.

## Deliberate narrowings

Three capabilities were narrowed on purpose relative to pre-release behaviour.

* **List and exotic columns are refused.** A column must be a supported atomic
  type; list columns and exotic classes now abort the write with actionable

  advice. See `datom_check_hashable()` for a pre-flight check.
* **`datom_sync()` accepts only allowlisted formats.** Flat tabular files only
  (csv, tsv, parquet, sas7bdat, xpt, sav, dta, xls, xlsx). Read unsupported
  formats yourself and pass the data frame to `datom_write()`.
* **Internal `sort_columns` / `sort_rows` removed.** Row and column order are
  significant; sort explicitly before writing if order should not matter.

## Full API

See the [reference index](https://amashadihossein.github.io/datom/reference/)
for the complete exported surface at 0.1.0.
