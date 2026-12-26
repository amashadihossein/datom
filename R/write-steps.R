#' Read Table Metadata from S3
#'
#' Fetches both `metadata.json` (current state) and `version_history.json`
#' (version index) for a given table from S3.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name (validated).
#' @return Named list with `current` (metadata.json contents) and
#'   `history` (version_history.json contents as a list of entries).
#' @keywords internal
.datom_read_metadata <- function(conn, name) {
  .datom_validate_name(name)

  metadata_key <- .datom_artifact_meta_key(name, "metadata")
  history_key <- .datom_artifact_meta_key(name, "version_history")

  current <- .datom_storage_read_json(conn, metadata_key)

  # Compatibility check before the second read: datom_read() never touches the
  # manifest, so this is the only place the data path sees a schema version.
  .datom_check_schema_version(current, metadata_key)

  history <- .datom_storage_read_json(conn, history_key)

  list(current = current, history = history)
}

#' Resolve Version to data_sha, Stored-Object Hash and Recorded Version
#'
#' Given metadata from [.datom_read_metadata()], resolves a version spec
#' to the corresponding `data_sha` (the storage address), the recorded
#' stored-object integrity hash, and the version string as **recorded**. If
#' `version` is NULL, resolves from the current `metadata.json`; if a
#' metadata_sha string (or a prefix of one), looks it up in
#' `version_history.json`.
#'
#' **One function, two kinds, one `field` argument.** A table's stored object is
#' a parquet file pinned by `parquet_sha`; a set's is a JSON payload pinned by
#' `document_sha`. The question is identical either way -- *which recorded hash
#' pins the version I just resolved* -- so a second copy of this lookup would
#' eventually disagree with this one about prefix matching or about what an
#' absent hash means. The resolved hash comes back as `object_sha` regardless,
#' because the caller already knows which field it asked for.
#'
#' The `object_sha` may be `NULL`/`""`, and what that means is the caller's to
#' decide, not this function's. For a table it is **pre-cv1 metadata** and tells
#' [.datom_read_parquet()] to skip the integrity check -- a grace for legacy
#' metadata, not a gap in the current writer. For a set there is no legacy
#' population, so the set read treats it as an error.
#'
#' `version` is the version **recorded** for the resolved state, never
#' recomputed: a pinned read echoes the matched history entry's own version
#' string (so a caller who passed an 8-character prefix gets the full one back),
#' and an unpinned read takes the current state's recorded version via
#' [.datom_recorded_current_version()]. That helper returns `NULL` when the
#' history records nothing matching the current document, which is a gap
#' `datom_validate()` owns -- a manufactured version would be a wrong statement
#' rather than a missing one.
#'
#' @param metadata_list Return value of [.datom_read_metadata()].
#' @param version NULL (current) or a metadata_sha string / prefix.
#' @param name Artifact name (for error messages).
#' @param field Which recorded stored-object hash to resolve:
#'   `"parquet_sha"` (a table's parquet) or `"document_sha"` (a set's payload).
#' @return Named list with `data_sha` (character), `object_sha` (character or
#'   `NULL`) and `version` (character or `NULL`) for the resolved version.
#' @keywords internal
.datom_resolve_version <- function(metadata_list, version = NULL, name = "table",
                                   field = "parquet_sha") {
  # `doc[[field]]` on a list that lacks the name is a subscript error rather than
  # NULL, and every document written before the field existed lacks it.
  recorded <- function(doc) {
    if (is.list(doc) && field %in% names(doc)) doc[[field]] else NULL
  }

  if (is.null(version)) {
    data_sha <- metadata_list$current$data_sha
    if (is.null(data_sha) || !nzchar(data_sha)) {
      cli::cli_abort(
        c(
          "metadata.json for {.val {name}} has no {.field data_sha}.",
          "i" = "The metadata may be corrupt or the table has no data."
        )
      )
    }
    return(list(
      data_sha = data_sha,
      object_sha = recorded(metadata_list$current),
      version = .datom_recorded_current_version(
        metadata_list$current, metadata_list$history
      )
    ))
  }

  if (!is.character(version) || length(version) != 1L || !nzchar(version)) {
    cli::cli_abort("{.arg version} must be a single non-empty string or NULL.")
  }

  # Look up version (metadata_sha) in history
  history <- metadata_list$history
  if (!is.list(history) || length(history) == 0L) {
    cli::cli_abort(
      c(
        "No version history found for {.val {name}}.",
        "i" = "version_history.json is empty or missing."
      )
    )
  }

  # history is a list of entries; each has $version and $data_sha
  # Support prefix matching (like git short SHAs)
  match_indices <- which(purrr::map_lgl(
    history, ~ startsWith(.x$version %||% "", version)
  ))

  if (length(match_indices) == 0L) {
    cli::cli_abort(
      c(
        "Version {.val {version}} not found in history for {.val {name}}.",
        "i" = "Use {.fn datom_history} to see available versions."
      ),
      class = "datom_version_not_found"
    )
  }

  if (length(match_indices) > 1L) {
    cli::cli_abort(
      c(
        "Version prefix {.val {version}} is ambiguous for {.val {name}}.",
        "i" = "It matches {length(match_indices)} versions. Use a longer prefix.",
        "i" = "Use {.fn datom_history} to see available versions."
      ),
      class = "datom_version_ambiguous"
    )
  }

  match_idx <- match_indices[[1L]]

  data_sha <- history[[match_idx]]$data_sha
  if (is.null(data_sha) || !nzchar(data_sha)) {
    cli::cli_abort(
      c(
        "Version {.val {version}} has no {.field data_sha} in history.",
        "i" = "The version_history.json entry may be corrupt."
      )
    )
  }

  list(
    data_sha = data_sha,
    object_sha = recorded(history[[match_idx]]),
    version = history[[match_idx]]$version
  )
}

#' Refuse a Project Name That Cannot Be Cited
#'
#' The `project` field a metadata builder records exists to be quoted back by
#' whoever cites the artifact, so a missing value or an empty string there is
#' worse than no field at all: it reads as a project called nothing. Checked in
#' the builders rather than at the call sites, because both builders take the
#' value from the same place and a third caller will eventually appear.
#'
#' `NULL` passes. It means "not recorded", which is what every document written
#' before the field existed looks like, and what a direct builder call in a test
#' that is not about this field looks like.
#'
#' @param project The value passed to a builder's `project` argument.
#' @return Invisibly `TRUE`.
#' @keywords internal
.datom_check_project_field <- function(project) {
  if (is.null(project)) return(invisible(TRUE))

  if (!.datom_is_text_scalar(project)) {
    cli::cli_abort(c(
      "{.arg project} must be a single non-empty string or NULL.",
      "i" = "It is recorded so the artifact can be cited by project name."
    ))
  }

  invisible(TRUE)
}

#' Build the Metadata Document for a Set Write
#'
#' A set's `metadata.json` is a collapsed version of a table's: `schema_version`,
#' `kind`, `data_sha`, `hash_algo`, `document_sha`, `project`, `created_at`,
#' `datom_version`, and no more. Everything a table carries that describes a
#' rectangle (`nrow`,
#' `ncol`, `colnames`), the provenance axis (`table_type`,
#' `parents`, `source_lineage`), the stored-parquet facts (`parquet_sha`,
#' `size_bytes`) and the user-metadata channel (`custom`) are all **omitted, not
#' nulled** -- a set's members and its user metadata both live in the payload as
#' tags, and no counter reads a set's byte size.
#'
#' Kept beside [.datom_build_metadata()] on purpose: the two documents are close
#' enough that a field copied from the wrong one is easy to miss, and two of the
#' values here are exactly that kind of trap.
#'
#' * `data_sha` comes from [.datom_canonical_set_hash()], the `datom-sv1`
#'   identity engine, **not** from the table hash. Computed here rather than
#'   passed in, so a caller cannot hand a set a table-regime hash.
#' * `hash_algo` is the literal `"datom-sv1"`. The encoder embeds that string
#'   inside the digest but nothing stamps the field, so the builder must. A
#'   copied `"datom-cv1"` would leave a set claiming one regime while hashing
#'   under the other, and no hash comparison would notice.
#'
#' @param payload The set payload: a list with `members` (an unnamed list of
#'   member records) and optional set-level `tags`. Must already be tidied and
#'   validated -- this builder hashes what it is given.
#' @param document_sha SHA-256 of the stored payload bytes, or NULL. Declared
#'   either way, mirroring how [.datom_build_metadata()] declares `parquet_sha`
#'   for [datom_write()] to populate: the byte hash is not knowable until the
#'   payload has been serialized, and it is excluded from `metadata_sha`, so the
#'   deferred assignment cannot move a version. **Nothing computes one until the
#'   set write path exists**, so today it arrives NULL from every caller.
#'
#'   **The write path must populate it before writing the document.** `jsonlite`
#'   does not omit a NULL element -- it writes `{}`, which reads back as an empty
#'   list rather than an absent key. `parquet_sha` never hits this because its
#'   only two outcomes are a real hash or `meta$parquet_sha <- NULL`, and
#'   assigning NULL *removes* the element. A field left declared-and-unpopulated
#'   through a write would satisfy a names-only field-set check while carrying an
#'   empty object, so assert on the written bytes where the field set matters.
#' @param project The name of the project whose namespace this set is being
#'   written into, from the writing repo's own `.datom/project.yaml`. Same field
#'   and same only-when-non-NULL treatment as [.datom_build_metadata()]'s
#'   `project`.
#' @return Named list of exactly the fields a set's `metadata.json` carries,
#'   named in the description above. Deliberately not stated as a count: the
#'   count was written down in six places and went stale in all of them the first
#'   time a field was added.
#' @keywords internal
.datom_build_set_metadata <- function(payload, document_sha = NULL,
                                      project = NULL) {
  .datom_check_project_field(project)

  meta <- list(
    schema_version = .datom_supported_schema,
    kind = "set",
    data_sha = .datom_canonical_set_hash(payload),
    hash_algo = "datom-sv1",
    version_algo = .datom_version_algo,
    document_sha = document_sha,
    created_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    datom_version = as.character(utils::packageVersion("datom"))
  )

  # Outside the list() above, for the reason the table builder states at length:
  # inside it, a NULL would serialise as `{}`, and `{}` where a project name
  # belongs is unciteable. `document_sha` is inside the list deliberately, because
  # the write path is required to populate it before writing.
  if (!is.null(project)) meta$project <- project

  meta
}

#' Refuse to Write One Kind of Artifact Over Another
#'
#' One name means one artifact, whatever its kind, because both kinds store
#' everything under `{name}/` -- a set named `dm` beside a table named `dm` would
#' write the same `dm/.metadata/metadata.json` and each would clobber the other.
#'
#' **Checked against the metadata document in storage, not against the
#' manifest.** The manifest is a projection and can lag behind a write that got
#' partway through, so it can say a name is free when it is not. The document is
#' also the copy [.datom_has_changes()] has just read, so the comparison costs no
#' extra round trip -- which is why the current document is passed in rather than
#' fetched here.
#'
#' An absent `kind` reads as `"table"`: every document written before the field
#' existed describes a table, because sets did not exist. The pairing with a
#' format check is not needed here the way it is in `datom_member()` -- a document
#' from a future datom has already been refused at the write entry, and on the
#' read path [.datom_read_metadata()] has just checked the same document.
#'
#' **Both directions of the same invariant, in one function.** A read that meets
#' the other kind needs different words and a different suggested verb from a
#' write that does, which `operation` selects -- following
#' [.datom_check_schema_version()], which took exactly that shape for exactly
#' this reason. A separate read-side twin would let the two directions drift,
#' each passing its own tests, while the rule they enforce is single: **one name
#' is one artifact**. For the same reason both aborts carry one condition class,
#' so no test can key on one direction alone.
#'
#' The check is made by each verb after its own [.datom_read_metadata()] call
#' rather than inside that function, because the two verbs want different answers
#' from it.
#'
#' @param current The artifact's current metadata document, or `NULL` when the
#'   name is free.
#' @param name Artifact name.
#' @param expected `"table"` or `"set"` -- the kind the caller's verb handles.
#' @param operation What the caller was about to do: `"write"` (default, so
#'   existing call sites and the messages they assert on are unchanged) or
#'   `"read"`.
#' @return Invisibly `NULL`. Aborts on a kind mismatch.
#' @keywords internal
.datom_check_artifact_kind <- function(current, name, expected,
                                       operation = c("write", "read")) {
  operation <- match.arg(operation)

  if (!is.list(current)) return(invisible(NULL))

  found <- current$kind %||% "table"
  if (identical(found, expected)) return(invisible(NULL))

  # switch() rather than a named-vector lookup: `found` comes off a document, so
  # a value neither kind uses must fall through to a default instead of raising a
  # subscript error inside the function that exists to explain the problem.
  verb <- if (identical(operation, "read")) {
    switch(found, set = "datom_get_set", "datom_read")
  } else {
    switch(found, set = "datom_write_set", "datom_write")
  }

  if (identical(operation, "read")) {
    cli::cli_abort(
      c(
        "{.val {name}} is a {found}, not a {expected}.",
        "i" = "Read it with {.fn {verb}}.",
        "i" = "One name is one artifact, and the two kinds are read by \\
               different verbs: a table resolves to data, a set to references."
      ),
      class = "datom_artifact_kind_conflict"
    )
  }

  cli::cli_abort(
    c(
      "{.val {name}} already exists in this project as a {found}.",
      "i" = "One name is one artifact: both kinds store under {.val {name}} in \\
             the same namespace, so a set and a table cannot share a name.",
      "i" = "Write the existing {found} with {.fn {verb}}, or pick another name."
    ),
    class = "datom_artifact_kind_conflict"
  )
}

#' Store a Data File If Its Address Is Empty, and Say Which Hash to Record
#'
#' The last case of both hash decisions, [.datom_resolve_parquet_sha()] and
#' [.datom_resolve_document_sha()], in one place so the two kinds cannot drift.
#' Uploads through [.datom_storage_upload_absent()], which never replaces a
#' stored file:
#' * `"uploaded"` -- the fresh bytes are what is stored; record their hash.
#' * `"exists"` -- an earlier run that broke, or a colleague, stored this
#'   content first, possibly in different bytes; record the stored file's hash
#'   ([.datom_storage_object_sha256()]).
#'
#' **The file is hashed once, here, and the hash handed to the upload**, which
#' on S3 sends it as the upload's checksum instead of hashing the file a second
#' time. When the file turns out to be stored already, that hash goes unused:
#' still one hash per write.
#'
#' @param conn A `datom_conn` object.
#' @param tmp_path The freshly built data file.
#' @param key Its storage address.
#' @return List with `sha` (lowercase hex) and `outcome` (`"uploaded"` or
#'   `"exists"`).
#' @keywords internal
.datom_store_data_file <- function(conn, tmp_path, key) {
  fresh_sha <- digest::digest(file = tmp_path, algo = "sha256")
  outcome <- .datom_storage_upload_absent(conn, tmp_path, key, sha256 = fresh_sha)

  sha <- if (identical(outcome, "exists")) {
    .datom_storage_object_sha256(conn, key)
  } else {
    fresh_sha
  }

  list(sha = sha, outcome = outcome)
}

#' Resolve the document_sha to Record and Whether to Upload
#'
#' The set analogue of [.datom_resolve_parquet_sha()], kept beside it so the two
#' cannot drift: the decision is the same decision, and both are the one place
#' where "these are new bytes, so hash them" is the wrong answer.
#'
#' **Recomputing the hash from freshly emitted bytes while reusing the stored
#' object records a hash of bytes nobody stored.** Nothing fails at write time --
#' it surfaces much later as a *refused read of a valid version*, when the
#' integrity gate compares the stored payload against a hash taken from a
#' different serialization of the same content. Sets reach that state far more
#' easily than tables do: for a table it takes an `arrow` upgrade, while for a set
#' an ordinary tag-value reorder is enough, because several payload spellings
#' share one `data_sha`.
#'
#' Like the parquet decision it **uploads**, and it runs before anything in the
#' clone changes: the set write builds its payload in a temporary file, calls
#' this, and only then writes `set.json`. So a version a clone records already
#' has its payload stored, and a write that breaks at any later step leaves a
#' version a re-run can finish. (When the upload came after the push, a break
#' between the two left a pushed version with no stored payload.)
#'
#' Cases, mirroring the parquet ones:
#' * `metadata_only` -- the `data_sha` is unchanged, so the payload object already
#'   exists; carry the current metadata's `document_sha` forward and do not
#'   upload. Structurally unreachable for a set today (a set's hashed fields are
#'   `data_sha`, `hash_algo` and `kind`, so unchanged content means an unchanged
#'   version), and handled anyway rather than assumed away.
#' * `full` where a prior version already recorded a `document_sha` for this exact
#'   `data_sha` (a revert, or a re-run after a break) -- reuse it and do **not**
#'   upload.
#' * `full` otherwise -- upload through [.datom_store_data_file()], which never
#'   replaces a stored payload: `"uploaded"` records these bytes' hash,
#'   `"exists"` the stored payload's, which may be another spelling of the same
#'   content.
#'
#' In every case but `"uploaded"` the recorded hash can be another spelling's,
#' so the set write compares it with the fresh bytes and puts the stored
#' payload in `set.json` when they differ (see [datom_write_set()]).
#'
#' @param conn A `datom_conn` object.
#' @param name Set name.
#' @param data_sha Canonical content hash (the storage address).
#' @param tmp_path The freshly built payload file.
#' @param change_type `"metadata_only"` or `"full"` (never `"none"`).
#' @param current The current metadata (from [.datom_has_changes()]), or NULL.
#' @return List with `document_sha` (character, or NULL when a metadata-only
#'   change carries none) and `outcome`, which says where it came from:
#'   `"carried"`, `"history"`, `"uploaded"` or `"exists"`.
#' @keywords internal
.datom_resolve_document_sha <- function(conn, name, data_sha, tmp_path,
                                        change_type, current) {
  if (identical(change_type, "metadata_only")) {
    return(list(document_sha = current$document_sha, outcome = "carried"))
  }

  reused <- .datom_lookup_history_document_sha(conn, name, data_sha)
  if (!is.null(reused)) {
    return(list(document_sha = reused, outcome = "history"))
  }

  stored <- .datom_store_data_file(
    conn, tmp_path, .datom_artifact_payload_key(name, data_sha, "set")
  )
  list(document_sha = stored$sha, outcome = stored$outcome)
}

#' Most-recent version_history Stored-Object Hash for a data_sha
#'
#' Scans the developer's local `version_history.json` (newest-first) for the
#' most recent entry whose `data_sha` matches and that carries a non-empty hash
#' in `field`. Returns NULL when none is found. Reads the local git clone
#' (offline-friendly). A stale clone does no harm to a write of either kind: if
#' the lookup misses an entry a colleague recorded, the upload that follows
#' finds the file already stored and records the stored file's hash.
#'
#' One scan serves both kinds, because the question is identical in each case --
#' *has this exact content already been stored, and under which byte hash?* --
#' and only the field name differs. Two copies would eventually disagree about
#' what counts as a usable recorded value, and the reuse decision they feed is
#' the one place where getting that wrong records a hash of bytes nobody stored.
#'
#' @param conn A `datom_conn` object (developer, with local path).
#' @param name Artifact name.
#' @param data_sha Canonical content hash to match.
#' @param field `"parquet_sha"` (a table's stored parquet) or `"document_sha"`
#'   (a set's stored JSON payload).
#' @return The recorded hash, or NULL.
#' @keywords internal
.datom_lookup_history_object_sha <- function(conn, name, data_sha, field) {
  # A history that does not parse stops the write here, before its data file is
  # uploaded, with the shared reader's way out.
  history <- .datom_read_clone_json(conn$path, paste0(name, "/version_history.json"))
  if (is.null(history)) {
    return(NULL)
  }

  # `entry[[field]]` on a list that lacks the name is a subscript error, not
  # NULL, so presence is tested before the value is taken -- and every history
  # written before the field existed lacks it.
  recorded <- function(entry) {
    if (!is.list(entry) || !(field %in% names(entry))) return("")
    value <- entry[[field]]
    if (is.character(value) && length(value) == 1L && !is.na(value)) value else ""
  }

  # detect() stops at the first match, and history is newest-first, so this is
  # the most recent version that pinned this content.
  hit <- purrr::detect(history, function(entry) {
    identical(entry$data_sha %||% "", data_sha) && nzchar(recorded(entry))
  })

  if (is.null(hit)) NULL else recorded(hit)
}

#' Most-recent version_history document_sha for a data_sha
#'
#' The set half of [.datom_lookup_history_object_sha()]. Unlike its parquet
#' sibling there is no legacy population to return NULL for: sets record
#' `document_sha` from their first write, which is what lets a set read treat a
#' missing one as an error rather than a skip.
#'
#' @inheritParams .datom_lookup_history_object_sha
#' @return Character `document_sha`, or NULL.
#' @keywords internal
.datom_lookup_history_document_sha <- function(conn, name, data_sha) {
  .datom_lookup_history_object_sha(conn, name, data_sha, "document_sha")
}

#' Write Metadata Files Locally
#'
#' Writes `metadata.json` and appends to `version_history.json` in the local
#' git repo. Does NOT commit, push, or touch S3 — the caller handles those.
#'
#' @param conn A `datom_conn` object (must be developer with path).
#' @param name Table name.
#' @param metadata Named list for metadata.json.
#' @param metadata_sha SHA of the metadata (the datom "version").
#' @param message Commit message (stored in version_history entry).
#' @param original_file_sha SHA of the source file for imported tables; NULL for derived.
#' @return Invisible list with metadata_sha and local paths written.
#' @keywords internal
.datom_write_metadata_local <- function(conn, name, metadata, metadata_sha,
                                       message = NULL,
                                       original_file_sha = NULL) {
  repo_path <- conn$path
  table_dir <- fs::path(repo_path, name)

  # The history is read before anything is written, so a history that does not
  # parse stops the write with the shared reader's way out and changes nothing.
  history_path <- fs::path(table_dir, "version_history.json")
  history <- .datom_read_clone_json(repo_path, paste0(name, "/version_history.json")) %||%
    list()

  fs::dir_create(table_dir)

  # metadata.json — current state
  metadata_path <- fs::path(table_dir, "metadata.json")
  # Custom numbers in full. useBytes, as write_json() passes it: without it a
  # session without a UTF-8 locale rewrites accented text.
  writeLines(.datom_to_json(metadata), metadata_path, useBytes = TRUE)

  # version_history.json — append new entry

  author <- tryCatch(
    .datom_git_author(repo_path),
    error = function(e) "unknown"
  )

  new_entry <- list(
    version = metadata_sha,
    data_sha = metadata$data_sha,
    timestamp = metadata$created_at,
    author = author,
    commit_message = message %||% paste0("Update ", name)
  )

  # Persist parquet_sha alongside original_file_sha so the stored-object
  # integrity hash travels with each version -- it powers the revert-to-older
  # reuse scan (.datom_lookup_history_parquet_sha) and version-pinned read
  # integrity (.datom_resolve_version). Added only when non-NULL to keep
  # pre-cv1 / metadata_only-carrying-NULL entries clean.
  if (!is.null(metadata$parquet_sha)) {
    new_entry$parquet_sha <- metadata$parquet_sha
  }

  # The same field for a set's stored JSON payload, on the same conditional-add
  # terms, so every version of a set carries the hash of the bytes that version
  # pinned. It is here from day one deliberately: sets then never need the
  # "older entries lack it, skip the check" grace that `parquet_sha` carries for
  # pre-cv1 tables, and a set read can treat an absent `document_sha` as an
  # error instead of building a silent-degradation path.
  #
  # INERT UNTIL THE SET WRITE PATH LANDS: nothing computes a `document_sha` yet,
  # so no metadata document reaching this function carries one.
  if (!is.null(metadata$document_sha)) {
    new_entry$document_sha <- metadata$document_sha
  }

  if (!is.null(original_file_sha)) {
    new_entry$original_file_sha <- original_file_sha
  }

  # Full-history dedup guard (Requirement 12): scan the ENTIRE history for an
  # entry whose version already equals this metadata_sha, not just the latest.
  # This is the S4 fix -- re-syncing an older-but-content-matching file must not
  # append a duplicate version that would later make datom_read(version=)
  # ambiguous. O(history) with early exit; the current pointer (metadata.json)
  # is still written above regardless.
  exists_already <- purrr::some(
    history, ~ identical(.x$version %||% "", metadata_sha)
  )
  # The new entry is PREPENDED and the existing ones are carried through
  # untouched, which is also what keeps a field this build cannot place alive on
  # an older entry -- there is no rebuild here to lose it. Do not "normalise"
  # these entries on the way past: they describe versions this build may know
  # nothing about, and an entry rewritten to today's field set would silently
  # drop whatever a newer datom recorded on it.
  if (!exists_already) {
    history <- c(list(new_entry), history)
  }
  jsonlite::write_json(history, history_path, auto_unbox = TRUE, pretty = TRUE)

  invisible(list(
    metadata_sha = metadata_sha,
    git_paths = c(metadata_path, history_path)
  ))
}

#' Commit, Push, Then Publish to Storage
#'
#' The tail of every artifact write. By the time it runs, the data file (a
#' table's parquet, a set's payload) is already stored, and the clone's files
#' are on disk. This commits and pushes them, and only then publishes the files
#' readers follow, through the one publish path ([.datom_publish_artifacts()]):
#' the artifact's snapshot, history and `metadata.json`, then the manifest.
#' **The push still decides whose write readers see** -- a clone that cannot
#' push publishes nothing they follow -- so two people's writes meet in git, as
#' code does, before storage changes. The data file needs no such gate: it is
#' content-addressed, never replaced once stored, and named by nothing until
#' this publishes. Nothing may move a publish above the push.
#'
#' The documents go up as committed: the publish reads them back from the
#' clone, so storage holds exactly what git holds. When the pull inside the
#' push brought in a teammate's commit, the manifest goes up only if every
#' other row agrees with storage, since the teammate's own upload may not have
#' landed yet.
#'
#' Extracted when the set write arrived, and the extraction is the point rather
#' than tidiness: this sequence was previously inline in [datom_write()], so a
#' second write verb had to either call it or grow a parallel copy -- and a second
#' copy of "git must succeed before readers are pointed at a version" is a second
#' place for that rule to be broken by a change that only looks at one of them.
#'
#' @param conn A `datom_conn` object (developer, with a local path).
#' @param name Artifact name.
#' @param git_paths Absolute paths of the files this write produced in the clone.
#'   `.datom/manifest.json` is added here rather than by each caller, since every
#'   write updates it.
#' @param message Commit message.
#' @return The commit SHA.
#' @keywords internal
.datom_commit_and_publish <- function(conn, name, git_paths, message) {
  git_files <- c(
    fs::path_rel(git_paths, conn$path),
    ".datom/manifest.json"
  )
  head_before <- .datom_clone_head(conn$path)
  commit_sha <- .datom_git_commit(conn$path, git_files, message)
  pulled_in <- tryCatch(
    .datom_git_push(conn$path, pat = conn$github_pat),
    datom_push_not_allowed = function(e) {
      # A set's `include_paths` are the caller's files, and never in these two.
      own <- git_files[dirname(git_files) %in% c(name, ".datom")]
      .datom_take_back_commit(conn$path, commit_sha, head_before, own)
      stop(e)
    }
  )

  # The commit is threaded through rather than re-derived: this function made it,
  # so the stored history can name it without a git walk.
  .datom_publish_artifacts(
    conn, name,
    commit_sha = commit_sha,
    recheck_manifest = isTRUE(pulled_in)
  )

  commit_sha
}

#' Take Back a Commit the Remote Will Never Hold
#'
#' A write whose push the remote refused leaves the clone as it was. Otherwise
#' a branch started from here would carry the record of a write that never
#' landed into a pull request. Only the commit just made is taken back: one
#' that an earlier run left, or one with a merge on top of it, stays.
#'
#' @param path Repository path.
#' @param commit_sha The commit the write made.
#' @param to HEAD before that commit.
#' @param files The files to put back to `to` as well. Any other file in the
#'   commit keeps its edits, uncommitted again.
#' @return Invisibly, `TRUE` when it was taken back.
#' @keywords internal
.datom_take_back_commit <- function(path, commit_sha, to, files) {
  repo <- git2r::repository(path)
  is_last <- identical(.datom_git_head_sha(repo), commit_sha)
  if (!is_last || identical(commit_sha, to)) return(invisible(FALSE))
  git2r::reset(git2r::lookup(repo, to), "mixed")
  .datom_restore_files(path, files)
  invisible(TRUE)
}

#' The Repair: Finish Every Artifact's Unfinished Work and Publish It All
#'
#' Brings storage in line with git for **every artifact of either kind**
#' ([.datom_clone_artifact_names()]), in this order:
#'
#' 1. heal's reset and the pull, on every artifact (`all = TRUE`): datom's
#'    files an interrupted write left uncommitted are put back to the last
#'    commit, never published (each such artifact gets a warning: that write is
#'    not run again); the clone is pulled;
#' 2. a set's payload missing from storage is restored from the clone
#'    (`.datom_restore_set_payload()`), before anything publishes the set's
#'    documents: a set's data file first. One that cannot be restored stops the
#'    repair before anything is published;
#' 3. heal's publish: a committed version storage lacks is pushed and
#'    published. Where a write stops on another artifact's work, the repair
#'    acts: calling it is the consent. A stored version this clone has never
#'    seen is replaced by the clone's, and a stored row for an artifact the
#'    clone lacks is dropped, each with a warning ([.datom_heal_publish()]);
#' 4. every artifact is published through the one publish path,
#'    [.datom_publish_artifacts()]: first any commit the git remote still lacks
#'    is pushed, without pulling again (heal pushes only to finish a differing
#'    manifest row, and every document readers follow is on GitHub first); then
#'    the snapshot, the history, `metadata.json` last, then the manifest, and the
#'    manifest only if every artifact published, so a failure leaves the
#'    manifest naming versions whose documents are in storage.
#'
#' Republishing every artifact, not only those whose manifest row differs, is
#' what corrects two publishes that crossed (the stored manifest naming one
#' version while the stored `metadata.json` holds another), and what puts back
#' a current version's snapshot storage lost. The artifacts heal finds behind
#' are published twice, once by heal and once here: both write the same
#' committed documents, and heal stays the same on every route.
#'
#' **Two public routes reach this**, and both behave the same:
#' `datom_write(conn)` with no `data` and no `name` (the mirror-everything
#' route, which asks first), and `datom_validate(fix = TRUE)`. Heal runs here,
#' after the prompt, and nowhere else on either route, so answering "no"
#' changes nothing.
#'
#' Data-only: governance files (dispatch.json, ref.json, migration_history.json)
#' are not touched here. Governance sync is owned by the governance layer
#' (`gov_sync_dispatch()`).
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param .confirm If `TRUE` (default), requires interactive confirmation
#'   before proceeding. Set to `FALSE` for non-interactive use.
#'
#' @return Invisibly, a list with `repo_files` (`".metadata/manifest.json"`
#'   when the manifest was published, else empty), `manifest` (what
#'   [.datom_publish_artifacts()] reports for it) and `tables`: per artifact,
#'   named by artifact, a list with `name`, `action` (`"published"` or
#'   `"error"`), `version` (the version published, or `NULL`), `reset` and
#'   `pushed` (logical) and `error` (the failure's text, or `NULL`). An
#'   artifact whose never-committed first write was reset is listed with
#'   `action = "reset"`: there is nothing of it to publish.
#' @keywords internal
.datom_sync_data_metadata <- function(conn, .confirm = TRUE) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "The repair requires {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "The repair requires a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }

  # The write entry, here rather than only at datom_write()'s door, because this
  # function has a second caller that does not go through that door:
  # `datom_validate(fix = TRUE)` calls it directly (`R/validate.R`). Left
  # ungated there, a build the repo has declared too old could still publish this
  # repo's documents to storage -- through a command that reads as a repair.
  #
  # It runs on the datom_write() route too, where the door has already run. That
  # is deliberate: every step is a local file read and none of them mutates
  # anything, so the cost of the second pass is nothing, and gating the function
  # rather than each caller means the next caller cannot forget.
  #
  # `NULL` because this route touches every artifact in the clone, not one.
  .datom_check_write_entry(conn, NULL)

  repo_path <- conn$path
  table_names <- .datom_clone_artifact_names(conn)

  # Interactive confirmation, before heal: answering "no" must change nothing.
  if (isTRUE(.confirm)) {
    if (!interactive()) {
      cli::cli_abort(c(
        "Interactive confirmation required.",
        "i" = "Use {.code .confirm = FALSE} for non-interactive use."
      ))
    }

    # "artifact", not "table": discovery is kind-agnostic, so this count has
    # included sets since sets existed -- and for a set the operation can upload
    # a payload as well as documents, which a prompt saying "metadata" hides.
    cli::cli_alert_warning(
      "This will bring data storage in line with git for \\
       {length(table_names)} artifact{?s}: put back datom's files that an \\
       interrupted write left uncommitted, pull, push any commits the git \\
       remote lacks, then publish every artifact's documents and the \\
       manifest, restoring any set payload storage is missing."
    )

    answer <- readline("Proceed? [y/N] ")
    if (!tolower(answer) %in% c("y", "yes")) {
      cli::cli_alert_info("Cancelled. Nothing was changed.")
      return(invisible(list(
        repo_files = character(), manifest = "not_reached", tables = list()
      )))
    }
  }

  # Heal, on every artifact: the only place this route runs it. Its reset and
  # the pull first ...
  healed <- .datom_heal(conn, all = TRUE)
  .datom_pull_before_write(conn)

  # Again after them: the reset removes a first write that never committed, and
  # the pull can bring in a teammate's new artifact.
  names_now <- .datom_clone_artifact_names(conn)

  # ... then a set's data file, before anything publishes its documents,
  # heal's publish included. A payload is named by nothing until its documents
  # are published, so putting it back first is safe; one that cannot be put
  # back stops the repair before anything is published.
  .datom_repair_restore_payloads(conn, names_now)

  unpushed <- .datom_pushed_artifacts(repo_path)
  heal_publish <- .datom_heal_publish(conn, all = TRUE)

  # Heal pushes only to finish a manifest row that differs from storage's, so a
  # commit whose row agrees (a document committed outside datom, or one whose
  # publish already landed) can still be unpushed here; the publish pushes it
  # first.
  publish <- .datom_publish_artifacts(conn, names_now, on_failure = "return")
  pushed <- isTRUE(heal_publish$pushed) || isTRUE(publish$pushed)
  failed <- publish$failed

  table_results <- .datom_repair_results(
    names_now, healed$reset, publish$published, failed,
    pushed = if (pushed) unpushed else character()
  )
  .datom_report_repair(table_results, publish$manifest, failed)

  invisible(list(
    repo_files = if (identical(publish$manifest, "published")) {
      ".metadata/manifest.json"
    } else {
      character()
    },
    manifest = publish$manifest,
    tables = table_results
  ))
}

#' Put Back Every Set Payload Storage Has Lost, or Stop
#'
#' The repair's step before anything is published: a set's data file before
#' its documents. A payload that cannot be put back (storage unreachable, or
#' refusing the upload) stops the repair before anything is published, naming
#' the set and the error: publishing the set's documents would name a payload
#' storage lacks, and the other artifacts would most likely fail on the same
#' outage.
#'
#' @param conn A `datom_conn` object with a local path.
#' @param names The artifacts in the clone.
#' @return Invisibly, the storage keys uploaded.
#' @keywords internal
.datom_repair_restore_payloads <- function(conn, names) {
  # lapply(), not purrr: purrr re-raises an error from the mapped function as
  # its own, so a credential failure would reach the caller only as its cause.
  keys <- lapply(names, function(nm) {
    tryCatch(
      .datom_restore_set_payload(conn, nm),
      error = function(e) {
        .datom_pass_credentials(e)
        .datom_stop_payload_restore_failed(nm, e)
      }
    )
  })
  invisible(unlist(keys) %||% character())
}

#' Stop When the Repair Cannot Put Back a Set's Payload
#'
#' @param name The set.
#' @param e The upload's condition.
#' @return Does not return.
#' @keywords internal
.datom_stop_payload_restore_failed <- function(name, e) {
  why <- .datom_one_line(e)
  cli::cli_abort(
    c(
      "Could not put back the stored payload of set {.val {name}}, so the \\
       repair stopped before publishing anything.",
      "x" = "{why}",
      "i" = "Re-run {.code datom_validate(fix = TRUE)} once storage is \\
             reachable."
    ),
    class = "datom_payload_restore_failed",
    parent = e
  )
}

#' What the Repair Did, Per Artifact
#'
#' @param names The artifacts in the clone after heal.
#' @param reset The artifacts heal's reset put back.
#' @param published The versions published, named by artifact.
#' @param failed The failures, named by artifact.
#' @param pushed The artifacts whose commits the repair (or heal) pushed.
#' @return A list of per-artifact records, named by artifact; see
#'   [.datom_sync_data_metadata()].
#' @keywords internal
.datom_repair_results <- function(names, reset, published, failed, pushed) {
  record <- function(nm) {
    error <- failed[[nm]]
    list(
      name = nm,
      action = if (!is.null(error)) "error" else "published",
      version = if (nm %in% names(published)) unname(published[[nm]]),
      reset = nm %in% reset,
      pushed = nm %in% pushed,
      # Without styling: a returned field gets printed as data.
      error = if (!is.null(error)) .datom_one_line(error)
    )
  }
  # A first write that never committed: put back means removed.
  gone <- setdiff(reset, names)
  gone_records <- purrr::map(gone, function(nm) {
    list(name = nm, action = "reset", version = NULL, reset = TRUE,
         pushed = FALSE, error = NULL)
  })

  stats::setNames(
    c(purrr::map(names, record), gone_records),
    c(names, gone)
  )
}

#' Say What the Repair Did, Per Artifact
#'
#' One line per artifact, then what became of the
#' manifest. A failure names its file and its error, and the way out.
#'
#' @param results What [.datom_repair_results()] returned.
#' @param manifest What [.datom_publish_artifacts()] reported for the manifest.
#' @param failed The failures, named by artifact.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_report_repair <- function(results, manifest, failed) {
  lines <- purrr::map_chr(results, function(r) {
    done <- c(if (isTRUE(r$reset)) "reset", if (isTRUE(r$pushed)) "pushed")
    if (identical(r$action, "reset")) {
      return(cli::format_inline(
        "{.val {r$name}}: reset; it had never been committed, so nothing is \\
         left to publish"
      ))
    }
    if (identical(r$action, "error")) {
      key <- failed[[r$name]]$datom_storage_key
      where <- if (!is.null(key)) cli::format_inline(" at {.file {key}}") else ""
      return(cli::format_inline(
        "{.val {r$name}}: {paste(c(done, 'failed'), collapse = ', ')}{where}: \\
         {r$error}"
      ))
    }
    version <- substr(r$version %||% "", 1L, 8L)
    cli::format_inline(
      "{.val {r$name}}: {paste(c(done, 'published'), collapse = ', ')} \\
       version {.val {version}}"
    )
  })
  bullets <- purrr::set_names(
    .datom_cli_literal(lines),
    ifelse(purrr::map_chr(results, "action") == "error", "x", "*")
  )

  n <- length(results)
  manifest_line <- switch(manifest,
    published = c("v" = "Published the manifest."),
    not_reached = c(
      "!" = "Did not publish the manifest, because {cli::qty(length(failed))}\\
             {?an artifact/some artifacts} failed: readers still see the \\
             versions it names.",
      "i" = "Re-run {.code datom_validate(fix = TRUE)} once storage is \\
             reachable."
    ),
    character()
  )

  cli::cli_inform(
    c(
      "Repair of {n} artifact{?s}:",
      bullets,
      manifest_line
    ),
    class = "datom_repair_report"
  )
  invisible(NULL)
}

#' Put a Set's Payload Back When Storage Has Lost It
#'
#' A set write stores its payload before anything in the clone changes, so a
#' write of this release never leaves a committed version without one. A write
#' by datom 0.2.0 or earlier can (it uploaded after the push, so a break between
#' the two left the payload only in the clone), and so can a payload deleted
#' from storage by hand. For a set that is repairable: git holds
#' `{name}/set.json`, and those are the same bytes the upload would have sent.
#'
#' **It restores, and never overwrites.** The bytes at `{name}/{data_sha}.json`
#' are written once: the recorded `document_sha` pins them, and putting a fresh
#' spelling at that address would leave a valid version refusing its own payload
#' on read. So the upload happens only when the stored object is **absent**, and
#' only when the clone's bytes hash to the hash already recorded -- which is
#' read, never recomputed. Both conditions are needed: refusing only the
#' recompute still permits the worst outcome, an overwritten object keeping the
#' old hash. The absence is checked first, so a stored payload is never hashed
#' against the clone, and checked again by the upload itself
#' ([.datom_storage_upload_absent()]), so a payload another writer stores in
#' between is kept and nothing is reported as restored.
#'
#' **Declining is loud.** A silent decline is indistinguishable from a repair
#' that worked, which is the failure the whole check exists to remove.
#'
#' @param conn A `datom_conn` object with a local path.
#' @param name Artifact name. A table returns immediately -- it has no
#'   `set.json`.
#' @return The storage key uploaded, or `character()` when nothing was.
#' @noRd
.datom_restore_set_payload <- function(conn, name) {
  payload_path <- fs::path(conn$path, name, "set.json")
  if (!fs::file_exists(payload_path)) return(character())

  meta_path <- fs::path(conn$path, name, "metadata.json")
  if (!fs::file_exists(meta_path)) return(character())

  meta <- tryCatch(
    jsonlite::read_json(meta_path, simplifyVector = TRUE),
    error = function(e) NULL
  )

  # Declared kind rather than "there is a set.json here": the file is evidence,
  # the document is the statement.
  if (!identical(.datom_declared_artifact_kind(meta), "set")) return(character())

  if (!.datom_is_text_scalar(meta$data_sha) ||
      !.datom_is_text_scalar(meta$document_sha)) {
    return(character())
  }

  key <- tryCatch(
    .datom_artifact_payload_key(name, meta$data_sha, "set"),
    error = function(e) NULL
  )
  if (is.null(key)) return(character())

  if (.datom_storage_exists(conn, key)) return(character())

  actual <- digest::digest(file = payload_path, algo = "sha256")
  if (!identical(actual, meta$document_sha)) {
    cli::cli_alert_warning(
      "The payload in the clone for set {.val {name}} does not match the hash \\
       its metadata records, so it was not uploaded."
    )
    cli::cli_alert_info(
      "Publish the current payload by writing the set again with \\
       {.fn datom_write_set}."
    )
    return(character())
  }

  outcome <- .datom_storage_upload_absent(conn, payload_path, key, sha256 = actual)
  if (identical(outcome, "exists")) return(character())

  cli::cli_alert_success(
    "Restored the stored payload for set {.val {name}} from the clone."
  )

  key
}

#' Update a single artifact entry in local .datom/manifest.json
#'
#' `kind` is a parameter rather than a constant because both write verbs land
#' here, and the two kinds do not carry the same counters: a table's row declares
#' `size_bytes`, a set's declares `member_count` **instead**. Not both -- a set
#' row carrying `size_bytes = 0` reads as an artifact of zero bytes, and the
#' summary's tables-only byte total would then be right by luck rather than by
#' rule.
#'
#' @param member_count Required for a `"set"` row: the count **after** tidying,
#'   which is the canonical member count and can differ from what the caller
#'   passed, because tidying drops an exact duplicate member.
#' @noRd
.datom_update_manifest_entry <- function(conn, name, metadata_sha, data_sha,
                                        original_file_sha = NULL,
                                        format = NULL,
                                        kind = "table",
                                        member_count = NULL) {
  manifest_path <- fs::path(conn$path, ".datom", "manifest.json")
  fs::dir_create(fs::path_dir(manifest_path))

  # Read stays direct rather than going through .datom_read_manifest(): this is
  # mid-write, and a compatibility refusal belongs at the front door, before any
  # work starts, not partway through. Only the empty shape is shared.
  #
  # A document read from disk is converted before it is edited, so a new entry
  # is never added under the current key while an older key sits untouched
  # beside it -- that leaves a repo of twelve tables reporting one, in a file
  # half in each format. The declared version comes from the same check every
  # reader uses: it is the only thing that knows how to read the number, and it
  # cannot fire here for a write that came through datom_write(), which refuses
  # a too-new manifest at the door before any hashing.
  declared <- .datom_supported_schema
  manifest <- if (fs::file_exists(manifest_path)) {
    from_disk <- jsonlite::read_json(manifest_path)
    declared <- .datom_check_schema_version(from_disk, manifest_path, operation = "write")
    .datom_manifest_upgrade(from_disk, declared)
  } else {
    .datom_manifest_skeleton(conn$project_name)
  }

  # Count versions from version_history.json, through the shared reader of
  # datom's own files in the clone.
  vh <- .datom_read_clone_json(conn$path, paste0(name, "/version_history.json"))
  version_count <- if (is.null(vh)) 1L else length(vh)

  entry <- list(
    kind = kind,
    current_version = metadata_sha,
    current_data_sha = data_sha,
    last_updated = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  )

  if (identical(kind, "set")) {
    if (is.null(member_count)) {
      cli::cli_abort(
        "{.arg member_count} is required for a {.val set} manifest entry."
      )
    }
    entry$member_count <- as.integer(member_count)
  } else {
    # Read size_bytes from local metadata.json (already written at this point).
    # A set's metadata has no size_bytes at all, which is why this read sits on
    # the table branch: reading it there would default a real absence to 0.
    meta_path <- fs::path(conn$path, name, "metadata.json")
    # as.numeric (not as.integer): tables > 2 GB overflow the 2^31 integer
    # limit, yielding NA that then poisons summary$total_size_bytes.
    entry$size_bytes <- if (fs::file_exists(meta_path)) {
      m <- jsonlite::read_json(meta_path)
      as.numeric(m$size_bytes %||% 0)
    } else {
      0
    }
  }

  entry$version_count <- as.integer(version_count)

  if (!is.null(original_file_sha)) entry$original_file_sha <- original_file_sha
  if (!is.null(format)) entry$original_format <- format

  # The row above was rebuilt from scratch, so a field this build cannot place
  # would be deleted from it. Carry those forward. The existing row is taken from
  # the already-converted document, so an upgrade step that moved or typed it has
  # run first.
  #
  # The document's TOP level needs nothing equivalent, and that is worth knowing
  # before restructuring this function: it is read from disk, three keys are
  # edited, and it is written back, so an unfamiliar key beside `artifacts`
  # survives because it is never touched. Rebuilding the document here instead of
  # editing it would silently end that.
  entry <- .datom_carry_unknown_fields(
    entry,
    manifest$artifacts[[name]],
    .datom_manifest_entry_known_fields
  )

  manifest$artifacts[[name]] <- entry

  # By here the document has been through the upgrade, which types every entry,
  # so an untyped entry means the conversion was skipped, and the visibly wrong
  # count the summary then gives is the point.
  manifest$updated_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  manifest$summary <- .datom_manifest_summary(manifest$artifacts)

  .datom_notify_manifest_upgraded(declared, "this repo's manifest")

  jsonlite::write_json(manifest, manifest_path, auto_unbox = TRUE, pretty = TRUE)

  invisible(manifest)
}

#' Pull, Then Check the Writer Floor
#'
#' The floor check at the start of the `datom_repo_*` commands that commit or
#' push (R3.8): [datom_repo_set_data_store()], [datom_repo_attach_governance()],
#' [datom_repo_commit()] and [datom_repo_push()], which checked no floor until
#' 0.3.0. The pull first, so a floor a teammate has raised binds this command.
#' The write routes get the same two steps from their entry check and their
#' opening pull.
#'
#' @param conn A developer `datom_conn`.
#' @param pull `FALSE` to check the clone as it is, for
#'   `datom_repo_commit(push = FALSE)`: a local commit should not need the
#'   network, and its later push goes through [datom_repo_push()], which pulls
#'   and checks.
#' @return Invisibly `NULL`. Aborts when the floor is above the installed
#'   version.
#' @keywords internal
.datom_writer_floor_gate <- function(conn, pull = TRUE) {
  if (isTRUE(pull)) .datom_git_pull(conn$path, pat = conn$github_pat)
  .datom_check_writer_floor(conn)
}

#' Everything a Write Must Clear Before It Starts
#'
#' The one entry sequence for every write route. Ordered, and the order matters:
#'
#' 1. **The floor** -- refuse if this repo has declared this build too old.
#' 2. **The publish branch** ([.datom_check_publish_branch()]) -- refuse unless
#'    the clone is on the branch the repo records, or when it records none.
#'    After the floor, which is what refuses a `project.yaml` that will not
#'    parse or declares a newer format, so a repo needing a newer datom is told
#'    to upgrade rather than to switch branches.
#'
#' Steps 3-5 are [.datom_check_write_documents()]:
#'
#' 3. **The manifest, read through the one shared reader**, which checks the
#'    declared format and then converts an older document in memory. Refusing a
#'    format from the future has to happen before the conversion, because there
#'    is no conversion step for a version this build has never heard of.
#' 4. **The shape the conversion reached.** If the artifact list is still absent
#'    after the chain has run, this document belongs to a lineage this build
#'    cannot produce -- refuse rather than overwrite it in an older shape.
#' 5. **The vocabulary**, on the manifest's top level, on each of its artifact
#'    entries, and on each per-artifact metadata document this write will touch.
#'
#' **Why step 4 is worded as "still absent after the chain" and not "absent".**
#' A current build meeting a pre-rename repo finds no artifact list either, and a
#' rule that refused on that would deadlock the very upgrade it exists to
#' protect: no repo could ever move forward. The discriminator is not the key, it
#' is whether the chain can *reach* the shape. Note the deliberate asymmetry with
#' the reader, which will one day *rebuild* on this same condition -- same
#' evidence, opposite response, because reads limp and writes stop.
#'
#' **Which per-artifact documents get checked depends on the route**, which is
#' why `artifact` exists. A table write or a metadata-only sync touches one
#' artifact; the mirror-everything route touches all of them, and it is the route
#' with no artifact name in its arguments at all. Both cases enumerate through
#' [.datom_clone_artifact_names()], the same helper the mirror route itself uses,
#' so the door cannot end up inspecting a different set than the one that gets
#' written.
#'
#' **Callable more than once, and one route calls it twice.** Nothing here
#' mutates anything, so re-running it is free. The metadata-only route pulls from
#' the remote as its first act -- after this check has already read the clone --
#' so a collaborator's newer document can arrive in that pull; that route runs
#' the sequence again afterwards. See `.datom_sync_metadata()`.
#'
#' **Split in two so a pull can skip the branch.** The manifest-conflict step of
#' a pull ([.datom_resolve_manifest_conflict()]) runs the floor and
#' [.datom_check_write_documents()] on the manifest it rebuilt, never the
#' branch: `datom_pull()` works on any branch and in a repo that records none.
#'
#' @param conn A `datom_conn` object.
#' @param artifact Names of the artifacts this write touches (one for a table or
#'   set write; every table in the preview for [datom_sync()], whose one heal may
#'   publish any of them), or `NULL` to check every artifact present in the
#'   clone.
#' @param call The frame a refusal reports as its caller. Each write command's
#'   first call comes straight from its own frame, so the error names it.
#' @return Invisibly `NULL`. Aborts on any refusal.
#' @keywords internal
.datom_check_write_entry <- function(conn, artifact = NULL, call = rlang::caller_env()) {
  .datom_check_writer_floor(conn)
  .datom_check_publish_branch(conn, call = call)
  .datom_check_write_documents(conn, artifact)
}

#' The Documents a Write Will Touch Are in a Shape This Build Can Write
#'
#' Steps 3-5 of [.datom_check_write_entry()] (see there for each step and why):
#' the manifest's format and reachable shape, then the vocabulary of the
#' manifest, its entries and each per-artifact metadata document. Called alone,
#' after the floor, by a pull's manifest-conflict step, which must not check the
#' branch.
#'
#' @inheritParams .datom_check_write_entry
#' @return Invisibly `NULL`. Aborts on any refusal.
#' @keywords internal
.datom_check_write_documents <- function(conn, artifact = NULL) {

  # No clone, nothing to inspect. A reader-role connection lands here and then
  # fails a few lines later with a clearer message about needing the developer
  # role; letting that message stand beats replacing it with a vaguer one.
  if (is.null(conn$path) || !nzchar(conn$path)) return(invisible(NULL))

  # Writes go only where governance and the data repo agree (R3.6). Decided from
  # the connection, so a connection with no governance -- and heal's merge
  # finish, which passes a path-only one -- skips it and reads no storage. Here,
  # in the one check every write route passes, rather than in each route: the
  # check it replaces sat in two routes and missed the rest.
  if (!is.null(conn$gov_root)) .datom_check_location_agrees(conn)

  read <- .datom_read_manifest(conn, "clone", operation = "write")

  # `ok = FALSE` is either an absent manifest -- a repo where nothing has been
  # written, so nothing can disagree -- or a file that will not parse, which is
  # not a compatibility failure and not this check's to report: the write fails
  # on the same file moments later with the parser's own error.
  if (read$ok) {
    if (!("artifacts" %in% names(read$manifest))) {
      installed <- as.character(utils::packageVersion("datom"))
      cli::cli_abort(
        c(
          "Cannot find an artifact list in {.file .datom/manifest.json}.",
          "x" = "The document declares schema v{read$declared} and holds no \\
                 artifact list this build can reach.",
          "x" = "Installed datom is {installed}.",
          "i" = "A newer datom may have restructured it. Writing now would \\
                 replace it with a shape this build invented.",
          .datom_upgrade_bullets(),
          "i" = "Alternatively, restore the file from git history."
        ),
        class = "datom_shape_unreachable"
      )
    }

    .datom_check_document_vocabulary(
      read$manifest, .datom_manifest_known_fields, ".datom/manifest.json"
    )

    # lapply() here and below, not purrr: purrr re-signals a refusal as its own
    # error, and a caller matching the refusal's class would miss it.
    entries <- read$manifest$artifacts %||% list()
    lapply(seq_along(entries), function(i) {
      nm <- names(entries)[i] %||% i
      .datom_check_document_vocabulary(
        entries[[i]], .datom_manifest_entry_known_fields,
        paste0(".datom/manifest.json (artifact ", nm, ")")
      )
    })
  }

  to_check <- if (is.null(artifact)) {
    .datom_clone_artifact_names(conn)
  } else {
    artifact
  }

  lapply(to_check, function(nm) {
    doc <- .datom_prior_metadata(conn, nm)
    if (is.null(doc)) return(invisible(NULL))

    source <- paste0(nm, "/metadata.json")

    # The schema check belongs here as much as the vocabulary one, and this is
    # the only place it happens for this document on a write. The metadata-only
    # route copies the clone's copy straight to storage, so before this existed a
    # document pulled from a collaborator on a newer datom went through
    # unexamined.
    .datom_check_schema_version(doc, source, operation = "write")

    .datom_check_document_vocabulary(
      doc, .datom_metadata_known_fields(), source
    )
    .datom_check_version_algo(doc, source)
  })

  invisible(NULL)
}
