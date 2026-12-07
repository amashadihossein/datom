#' Read a datom Table
#'
#' Returns a table as a data frame: the current version by default, or a past
#' version when you pass `version` (copy it from [datom_history()]). Works with
#' both developer and reader connections. To read a set, use [datom_get_set()].
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param name Table name.
#' @param version Optional metadata_sha (datom version). If NULL, uses current.
#' @param context Reserved; currently ignored.
#' @param ... Reserved; currently ignored.
#'
#' @return A data frame.
#' @export
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   datom_write(conn, data = datom_example_data("dm"), name = "dm")
#'
#'   # Current version
#'   dm <- datom_read(conn, "dm")
#'   print(head(dm))
#'
#'   # A specific version, by its identifier -- byte-for-byte the same table
#'   v <- datom_history(conn, "dm")$version[1]
#'   print(identical(datom_read(conn, "dm", version = v), dm))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_read <- function(conn,
                      name,
                      version = NULL,
                      context = NULL,
                      ...) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  .datom_validate_name(name)

  # 1. Read metadata + version history from S3
  metadata_list <- .datom_read_metadata(conn, name)

  # 2. One name is one artifact, and this verb reads one of the two kinds. The
  #    document has just been read, so the check costs nothing; without it a set
  #    is reported as a missing parquet file, which names neither sets nor the
  #    verb that reads them.
  .datom_check_artifact_kind(
    metadata_list$current, name, "table", operation = "read"
  )

  # 3. Resolve version to data_sha (+ the expected parquet_sha for integrity)

  resolved <- .datom_resolve_version(
    metadata_list, version = version, name = name, field = "parquet_sha"
  )

  # 4. Download and read parquet, verifying its integrity against parquet_sha.
  .datom_read_parquet(
    conn, name, resolved$data_sha,
    parquet_sha = resolved$object_sha
  )
}


# --- Read infrastructure ------------------------------------------------------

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


#' Download and Read Parquet from S3
#'
#' Downloads `{table}/{data_sha}.parquet` from S3 to a temporary file and reads
#' it via `arrow::read_parquet()`. When an expected `parquet_sha` is supplied
#' (non-empty), the downloaded object's SHA-256 is verified against it BEFORE
#' parsing, so corruption or tampering aborts rather than being silently read.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name.
#' @param data_sha SHA identifying the parquet file.
#' @param parquet_sha Expected SHA-256 of the stored parquet object bytes, from
#'   the resolved metadata (see [.datom_resolve_version()]). When non-empty, the
#'   downloaded file is verified against it and a mismatch aborts. When `NULL`
#'   or empty -- which now happens only for pre-cv1 metadata -- the integrity
#'   check is skipped and the read succeeds.
#' @return Data frame.
#' @keywords internal
.datom_read_parquet <- function(conn, name, data_sha, parquet_sha = NULL) {
  .datom_validate_name(name)

  if (!is.character(data_sha) || length(data_sha) != 1L || !nzchar(data_sha)) {
    cli::cli_abort("{.arg data_sha} must be a single non-empty string.")
  }
  # data_sha is spliced into a storage key; reject path-traversal / non-hex.
  .datom_validate_sha(data_sha, arg = "data_sha")

  s3_key <- .datom_artifact_payload_key(name, data_sha, "table")
  tmp <- tempfile(fileext = ".parquet")
  on.exit(unlink(tmp), add = TRUE)

  .datom_storage_download(conn, s3_key, tmp)

  # Read-time integrity: verify the stored object bytes against the recorded
  # parquet_sha before parsing. Skipped when parquet_sha is absent/empty
  # (pre-cv1 metadata) -- a read-time grace, not a data migration.
  if (!is.null(parquet_sha) && nzchar(parquet_sha)) {
    actual <- digest::digest(file = tmp, algo = "sha256")
    if (!identical(actual, parquet_sha)) {
      cli::cli_abort(
        c(
          "Stored parquet for {.val {name}} failed its integrity check.",
          "x" = "Key: {.val {s3_key}}",
          "x" = "Expected {.field parquet_sha}: {.val {parquet_sha}}",
          "x" = "Actual SHA-256: {.val {actual}}",
          "i" = "The stored object may be corrupted or tampered with. Do not trust this data."
        ),
        class = "datom_parquet_integrity_failure"
      )
    }
  }

  arrow::read_parquet(tmp)
}


# --- Write infrastructure -----------------------------------------------------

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


#' Build Metadata Object
#'
#' Constructs the metadata list for a table write, including auto-computed
#' fields (data_sha, dimensions, colnames, timestamp, datom_version) and
#' any user-supplied custom metadata.
#'
#' @param data Data frame being written.
#' @param data_sha datom-cv1 canonical content hash of the data.
#' @param custom Optional named list of user-supplied custom metadata.
#' @param table_type `"derived"` (default, from `datom_write`) or `"imported"` (from `datom_sync`).
#' @param size_bytes Size of the parquet file in bytes. NULL if not yet computed.
#' @param parents Lineage list of parent entries (each with source, table, version),
#'   or NULL if no lineage recorded.
#' @param source_lineage Pre-computed transitive source list (each entry with
#'   project, table, version_sha), or NULL.
#' @param original_file_sha SHA-256 of the source file, for imported tables.
#'   Included in the metadata **only when non-NULL**; the derived path omits it
#'   from the object entirely (not present-with-NULL).
#' @param original_format Extension of the source file (`"csv"`, `"parquet"`,
#'   ...), for imported tables. Recorded on the same only-when-non-NULL terms as
#'   `original_file_sha`, and for one reason: it was previously written onto the
#'   manifest row and nowhere else, which made it the single field a
#'   reconstructed index had to drop. It is **not** part of the version identity
#'   -- see `.datom_metadata_excluded_fields`.
#' @param project The name of the project whose namespace this artifact is being
#'   written into, from the writing repo's own `.datom/project.yaml`. Recorded on
#'   the only-when-non-NULL terms `original_file_sha` uses, and last in the
#'   signature to match the order the other optional fields were added in. Note
#'   what that does **not** buy: every existing caller passes `data` and
#'   `data_sha` positionally and everything else by name, so an argument inserted
#'   higher up would shift nothing today -- it is a convention here, not a guard.
#'
#'   Why the writer records it at all: a **reader** connection's `project_name`
#'   is a string the caller passed to [datom_get_conn()] and nothing compares it
#'   against the repo, so anything derived from that label is unverified. A write
#'   always has a clone, so the name written here is the repo's own declaration --
#'   which is what later lets [datom_member()] and [datom_parent()] cite a project
#'   without trusting a label.
#' @return Named list suitable for writing as metadata.json. Always carries
#'   `kind = "table"` (which artifact kind the document describes),
#'   `schema_version` (the format the document is written in) and
#'   `hash_algo = "datom-cv1"`, and declares `parquet_sha` (left NULL here and
#'   populated by [datom_write()] after change detection, since the stored-
#'   object hash is not knowable until then; it is excluded from `metadata_sha`
#'   so this deferred assignment is safe).
#' @keywords internal
.datom_build_metadata <- function(data, data_sha, custom = NULL,
                                 table_type = "derived", size_bytes = NULL,
                                 parents = NULL, source_lineage = NULL,
                                 original_file_sha = NULL,
                                 original_format = NULL, project = NULL) {
  if (!table_type %in% c("imported", "derived")) {
    cli::cli_abort("{.arg table_type} must be {.val imported} or {.val derived}.")
  }

  .datom_check_project_field(project)

  meta <- list(
    # The format this document is written in, declared first because every other
    # field's meaning depends on it. The value is what this build supports,
    # since a build writes the only shape it knows. It is on the documented
    # not-identity list, so stamping it mints no new version for content that
    # did not move.
    schema_version = .datom_supported_schema,
    # Which kind of artifact this document describes. Not a parameter: a table
    # write is the only thing that reaches this builder, and a set gets its own
    # builder (.datom_build_set_metadata()) because the field sets barely
    # overlap. It is IDENTITY -- a table and a set must not be able to share a
    # version -- which is why adding it re-mints one version for every existing
    # table on unchanged content. Accepted deliberately (see NEWS): the storage
    # address is data_sha, which does not move, so nothing is re-uploaded.
    kind = "table",
    data_sha = data_sha,
    hash_algo = "datom-cv1",
    parquet_sha = NULL,
    table_type = table_type,
    nrow = nrow(data),
    ncol = ncol(data),
    colnames = names(data),
    created_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    datom_version = as.character(utils::packageVersion("datom"))
  )

  # Assigned after the list rather than inside it, which is the part that matters:
  # `jsonlite` writes a NULL element as `{}` rather than dropping it, so
  # `project = project` inside the list() above would put an empty object where a
  # project name belongs, for every caller that supplies none. Out here the field
  # is simply absent -- assigning NULL to a list element removes it, so the
  # explicit guard below is a statement of intent rather than the mechanism.
  if (!is.null(project)) meta$project <- project

  if (!is.null(original_file_sha)) meta$original_file_sha <- original_file_sha
  if (!is.null(original_format)) meta$original_format <- original_format
  if (!is.null(parents)) meta$parents <- parents
  if (!is.null(source_lineage)) meta$source_lineage <- source_lineage
  if (!is.null(size_bytes)) meta$size_bytes <- size_bytes

  if (!is.null(custom)) {
    if (!is.list(custom) || is.null(names(custom))) {
      cli::cli_abort("{.arg metadata} must be a named list.")
    }
    .datom_check_custom_storable(custom)
    meta$custom <- custom
  }

  meta
}


#' Refuse Custom Metadata That Cannot Survive Storage
#'
#' A missing value (`NA` of any type), `NaN` or `Inf`, anywhere in the user's
#' metadata, is refused. None of them comes back from the JSON file as it went
#' in: `NA` and `NA_character_` are saved as `null`, which reads back as
#' nothing, and the others as the text `"NA"`, `"NaN"` or `"Inf"`. The first
#' kind also changes the version id the document hashes to once it has been
#' read back, so every lookup of that version by id fails. Absence is spelled
#' by leaving the field out, as a set's tags already require.
#'
#' Runs while the metadata is built, before any hashing of it, any heal and any
#' file write, so a refusal changes nothing.
#'
#' @param custom The user's named list.
#' @return Invisibly `NULL`. Aborts naming every place such a value sits.
#' @keywords internal
.datom_check_custom_storable <- function(custom) {
  paths <- .datom_unstorable_paths(custom, "metadata")
  if (length(paths) == 0L) return(invisible(NULL))

  cli::cli_abort(
    c(
      "{.arg metadata} holds {cli::qty(length(paths))}{?a value/values} datom \\
       cannot store: a missing value ({.code NA}), {.code NaN} or {.code Inf}.",
      "x" = "At {.field {paths}}.",
      "i" = "Leave the field out instead. A missing value would be saved as \\
             nothing, or as the text {.val NA}, so it could not be read back as \\
             written. Nothing was written."
    ),
    class = "datom_custom_value_unstorable"
  )
}


#' Where a Value Datom Cannot Store Sits in a Nested List
#'
#' @param x A value from the user's metadata.
#' @param path Its place, as `metadata$a$b` (or `[[i]]` for an unnamed element).
#' @return The places of every `NA`, `NaN` or `Inf`, possibly none.
#' @keywords internal
.datom_unstorable_paths <- function(x, path) {
  if (is.list(x)) {
    nms <- names(x)
    places <- purrr::imap(unname(x), function(el, i) {
      key <- if (!is.null(nms) && nzchar(nms[[i]])) {
        paste0(path, "$", nms[[i]])
      } else {
        paste0(path, "[[", i, "]]")
      }
      .datom_unstorable_paths(el, key)
    })
    return(unlist(places, use.names = FALSE) %||% character())
  }
  if (!is.atomic(x) || length(x) == 0L) return(character())

  bad <- is.na(x)
  if (is.double(x)) bad <- bad | is.infinite(x)
  if (any(bad)) path else character()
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


#' Detect Changes Against Current Metadata
#'
#' Compares the proposed metadata_sha against the current version in S3.
#' Returns the type of change detected.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name.
#' @param new_data_sha SHA of the new data.
#' @param new_metadata_sha SHA of the new metadata (from `.datom_compute_metadata_sha()`).
#' @return Named list with two elements: `change_type` -- `"none"` (no change),
#'   `"metadata_only"` (data same, metadata changed), or `"full"` (data
#'   changed) -- and `current`, the already-read current metadata (or `NULL`
#'   for a brand-new table). Returning `current` lets [datom_write()] reuse it
#'   (the `metadata_only` `parquet_sha` carry-forward and the revert-to-older
#'   history scan) without a second storage read.
#' @keywords internal
.datom_has_changes <- function(conn, name, new_data_sha, new_metadata_sha) {
  metadata_key <- .datom_artifact_meta_key(name, "metadata")

  # If metadata doesn't exist yet, it's a new table -> full write, no current.
  if (!.datom_storage_exists(conn, metadata_key)) {
    return(list(change_type = "full", current = NULL))
  }

  current <- .datom_storage_read_json(conn, metadata_key)
  current_metadata_sha <- .datom_compute_metadata_sha(current)

  change_type <- if (identical(current_metadata_sha, new_metadata_sha)) {
    "none"
  } else if (identical(current$data_sha, new_data_sha)) {
    "metadata_only"
  } else {
    "full"
  }

  list(change_type = change_type, current = current)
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


#' Store a Table's Data File and Decide Which parquet_sha to Record
#'
#' The first step of a table write that is not a no-op: it runs before any file
#' in the clone changes. It makes sure the data file is in storage, uploading the
#' freshly serialized parquet only if nothing is stored at its address yet, and
#' returns the `parquet_sha` the new version records: always the hash of the
#' bytes that are actually stored.
#'
#' **Why first.** The pointers readers follow (metadata and manifest in storage)
#' are published only after the commit and push, but the data file goes up
#' before the clone, git or storage records anything about the version. So any
#' version a clone records already has its data file stored, and a write that
#' breaks at any later step leaves a version a re-run can finish. When the upload
#' came after the push, a break between the two left a pushed version with no
#' data file, and a re-run then skipped the upload because the clone's history
#' already named the hash.
#'
#' Cases:
#' * `metadata_only` -- the `data_sha` is unchanged, so the data file is already
#'   stored; carry the current metadata's `parquet_sha` forward (it may be NULL
#'   for a table written before datom-cv1, leaving the read's integrity check
#'   skipped). No upload.
#' * `full`, and the clone's history already names a `parquet_sha` for this exact
#'   `data_sha` (a revert to older content, or a re-run after a break) -- record
#'   that hash. No upload, and the stored file is not re-checked: a version this
#'   code records had its file stored first. (A history left by an interrupted
#'   write of datom 0.2.0 or earlier can name a file that was never stored; that
#'   state is not repaired here.) This branch also spares a revert
#'   from hashing the stored file, which on S3 means a download for any file
#'   uploaded without a stored checksum (every file written by datom 0.2.0 or
#'   earlier).
#' * `full` otherwise -- upload through [.datom_store_data_file()], which never
#'   replaces a stored file. `"uploaded"` records the fresh bytes' hash.
#'   `"exists"` records the stored file's hash ([.datom_storage_object_sha256()]):
#'   an earlier run that broke, or a colleague, stored this content first, and
#'   possibly in different bytes (another arrow version). There is no separate
#'   existence check first: the upload makes it, so one path covers "stored
#'   before this call" and "stored during it".
#'
#' **A behaviour change in the last case:** a full write whose content matches a
#' stored file with no recorded hash (one written before datom-cv1) now keeps
#' that file and records its hash. The old code overwrote it with fresh bytes.
#'
#' **`size_bytes` describes the fresh parquet, not necessarily the stored one.**
#' When the recorded hash is a stored file's (an existing file, a metadata-only
#' carry, or a revert), that file can differ in size if a different arrow
#' version wrote it. Nothing reads `size_bytes` beyond the manifest's counters.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name.
#' @param data_sha Canonical content hash (the storage address).
#' @param tmp_path The freshly serialized parquet file.
#' @param change_type `"metadata_only"` or `"full"` (never `"none"`).
#' @param current The current metadata (from [.datom_has_changes()]), or NULL.
#' @return List with `parquet_sha` (character, or NULL for a carried pre-cv1
#'   table) and `outcome`, which says where it came from: `"carried"`,
#'   `"history"`, `"uploaded"` or `"exists"`.
#' @keywords internal
.datom_resolve_parquet_sha <- function(conn, name, data_sha, tmp_path,
                                       change_type, current) {
  if (identical(change_type, "metadata_only")) {
    return(list(parquet_sha = current$parquet_sha, outcome = "carried"))
  }

  # A fresh serialization can differ byte-for-byte from the stored file, so a
  # hash the history already pins is reused, never recomputed: recording the
  # fresh bytes' hash would make the read's integrity check refuse a valid
  # version.
  reused <- .datom_lookup_history_parquet_sha(conn, name, data_sha)
  if (!is.null(reused)) {
    return(list(parquet_sha = reused, outcome = "history"))
  }

  stored <- .datom_store_data_file(
    conn, tmp_path, .datom_artifact_payload_key(name, data_sha, "table")
  )
  list(parquet_sha = stored$sha, outcome = stored$outcome)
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


#' Most-recent version_history parquet_sha for a data_sha
#'
#' The table half of [.datom_lookup_history_object_sha()]. Returns NULL for a
#' pre-cv1 history, whose entries predate `parquet_sha` being recorded.
#'
#' @inheritParams .datom_lookup_history_object_sha
#' @return Character `parquet_sha`, or NULL.
#' @keywords internal
.datom_lookup_history_parquet_sha <- function(conn, name, data_sha) {
  .datom_lookup_history_object_sha(conn, name, data_sha, "parquet_sha")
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
  jsonlite::write_json(metadata, metadata_path, auto_unbox = TRUE, pretty = TRUE)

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


#' Push Metadata Files to S3
#'
#' Uploads the version snapshot, then `version_history.json`, then
#' `metadata.json` **last**. Called by the one publish path,
#' [.datom_publish_artifacts()], after the commit and push; a table's data file
#' is already stored by then, uploaded before any clone file changed. A failed
#' upload names its key ([.datom_storage_write_json_at()]).
#'
#' **Why `metadata.json` last.** Change detection ([.datom_has_changes()]) reads
#' the stored `metadata.json`, so its arrival is the mark that this step is
#' done. A break before it leaves the previous version there, and a re-run of
#' the same write sees the change and finishes the job. With `metadata.json`
#' first, a break after it made the re-run report "no changes" and leave the
#' history and snapshot behind for good.
#'
#' **The stored history carries one field the clone's copy cannot**, and this is
#' the reason `commit_sha` exists as an argument here: the clone's
#' `version_history.json` is inside the commit that would name it, so only a
#' storage-bound copy can say which commit produced a version. The upload sends
#' the clone's file wholesale, so without the merge below the field would survive
#' on the newest version only -- the second write of an artifact would erase the
#' first version's commit id.
#'
#' `commit_sha` is **derived, never authored**. It reaches this function as an
#' argument only because the caller one layer up already holds the commit it just
#' made; no exported verb accepts it, and every other entry's value is worked out
#' from git. See `R/version-commit.R`.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name.
#' @param metadata Named list for metadata.json.
#' @param metadata_sha SHA of the metadata (the datom "version").
#' @param commit_sha The commit that produced `metadata_sha`, or `NULL` from a
#'   caller that made no commit.
#' @return Invisible character vector of S3 keys written.
#' @keywords internal
.datom_push_metadata_s3 <- function(conn, name, metadata, metadata_sha,
                                    commit_sha = NULL) {
  # The clone's version_history.json, as committed.
  history <- .datom_read_clone_json(conn$path, paste0(name, "/version_history.json")) %||%
    list()

  # In memory, on the way out. The tracked file stays exactly as committed.
  history <- .datom_history_with_commit_shas(
    conn, name, history, version = metadata_sha, commit_sha = commit_sha
  )

  s3_metadata_key <- .datom_artifact_meta_key(name, "metadata")
  s3_history_key <- .datom_artifact_meta_key(name, "version_history")
  s3_versioned_key <- .datom_artifact_snapshot_key(name, metadata_sha)

  # metadata.json last: see the docstring.
  .datom_storage_write_json_at(conn, s3_versioned_key, metadata)
  .datom_storage_write_json_at(conn, s3_history_key, history)
  .datom_storage_write_json_at(conn, s3_metadata_key, metadata)

  invisible(c(s3_versioned_key, s3_history_key, s3_metadata_key))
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
  commit_sha <- .datom_git_commit(conn$path, git_files, message)
  pulled_in <- .datom_git_push(conn$path, pat = conn$github_pat)

  # The commit is threaded through rather than re-derived: this function made it,
  # so the stored history can name it without a git walk.
  .datom_publish_artifacts(
    conn, name,
    commit_sha = commit_sha,
    recheck_manifest = isTRUE(pulled_in)
  )

  commit_sha
}


#' Write Metadata Files to Git and S3 (Legacy Wrapper)
#'
#' Calls [.datom_write_metadata_local()] then [.datom_push_metadata_s3()].
#' Kept for backward compatibility. Does NOT commit or push.
#'
#' **It makes no commit, so it has no `commit_sha` to hand on**, and that matters
#' for anything asserted about the history it produces: the stored entries carry a
#' commit only where one can be worked out from git. A test that means "every
#' stored entry names its commit" has to drive a real write.
#'
#' @inheritParams .datom_write_metadata_local
#' @return Invisible list with metadata_sha, git_paths, and s3_keys.
#' @keywords internal
.datom_write_metadata <- function(conn, name, metadata, metadata_sha, message = NULL) {
  local_result <- .datom_write_metadata_local(
    conn, name, metadata, metadata_sha, message = message
  )
  s3_keys <- .datom_push_metadata_s3(
    conn, name, metadata, metadata_sha, commit_sha = NULL
  )

  invisible(list(
    metadata_sha = metadata_sha,
    git_paths = local_result$git_paths,
    s3_keys = s3_keys
  ))
}


#' Save a Data Frame as a datom Table
#'
#' Saves a data frame as a new version of a named [table][datom-package]: the
#' data goes to storage, and a record of the change is committed and pushed to
#' the project's GitHub repository. If nothing has changed since the last
#' version, nothing is saved. To bring in files rather than data frames, use
#' [datom_sync()].
#'
#' @section If a write stops partway:
#' If `datom_write()` stops partway, for example on a dropped connection or
#' Ctrl-C, run the same call again: it finishes that version rather than saving
#' it twice. Every write first pulls what teammates have pushed; when two clones
#' disagree only in the project's manifest, datom rebuilds that file and finishes
#' the merge itself. If GitHub cannot be reached, another table or set has
#' unfinished work, or a merge is in progress, the write stops before changing
#' anything and says what to run (for another artifact's unfinished work,
#' `datom_validate(fix = TRUE)`, which finishes every table and set).
#'
#' The data file goes into storage before anything is committed, so a write
#' that stops before its commit can leave a data file that no version names: it
#' costs space, and for sensitive data the bytes are in the bucket. datom's own
#' files (each table's `metadata.json` and `version_history.json`, a set's
#' `set.json`, and `.datom/manifest.json`) are written only by datom commands;
#' an edit by hand is treated as an unfinished write: a write of that table
#' undoes it, and other writes stop on it. Commit your own
#' files with [datom_repo_commit()] rather than a plain `git commit`, which can
#' capture a datom write halfway through. Two R sessions writing through one
#' clone at the same time are not supported.
#'
#' @section Which datom may write to a repo:
#' A repo records the oldest datom that may write to it, as `min_writer_version`
#' in `.datom/project.yaml`. From 0.3.0, [datom_init_repo()] sets it to 0.3.0;
#' the first write by datom 0.3.0 or later, or [datom_repo_set_data_store()],
#' raises it to 0.3.0 in its own commit, and nothing lowers a higher one. Every
#' command that commits or pushes first pulls, then stops, changing nothing,
#' when the installed datom is older. Ask everyone who writes to a repo to
#' upgrade together.
#'
#' Older releases are not all stopped. datom 0.2.0 checks the floor only in its
#' writes, and only as it was when [datom_get_conn()] connected, so a session
#' already connected keeps writing until R is restarted; its `datom_repo_*`
#' commands are never stopped. Releases before 0.2.0 never read it. A write
#' already running when a teammate raises the floor still lands; the next
#' command stops. A repo made by 0.2.0 that no 0.3.0 build has written to or
#' repointed has no floor yet.
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param data Data frame to write. If `NULL` with `name`, publishes what is
#'   committed for that table (its metadata and history, then the manifest),
#'   pushing first when GitHub lacks the commit; it commits nothing, and stops
#'   on an uncommitted change to that table's datom files. To change custom
#'   metadata, write the data again with `metadata =`.
#' @param name Table name. If NULL with NULL data, runs the repair of
#'   `datom_validate(fix = TRUE)` after asking: it puts back datom's files an
#'   interrupted write left uncommitted, pulls, puts back a **set**'s missing
#'   payload, may push commits the git remote lacks, and publishes every
#'   artifact of either kind from the clone (its current version snapshot,
#'   history and metadata), then the manifest. See [datom_validate()] for the
#'   details.
#' @param metadata Optional named list of custom metadata. A missing value
#'   (`NA`), `NaN` or `Inf` anywhere in it is refused, because it cannot be
#'   read back as written: leave the field out instead.
#' @param message Optional commit message.
#' @param parents Optional list of parent records produced by
#'   [datom_parent()], each carrying `source`, `table`, `version`,
#'   `data_sha`, and `source_lineage`. When supplied, the table's
#'   `source_lineage` is derived as the deduplicated union of the parents'
#'   `source_lineage` and each parent is recorded lean (`source`, `table`,
#'   `version`, `data_sha`). NULL if no lineage is recorded. There is no
#'   public `source_lineage` parameter; it is always derived from `parents`.
#' @param .source_lineage Internal. Flat list of transitive non-derived
#'   source descriptors (each with `project`, `table`, `version_sha`) for the
#'   imported self-entry path, set by [datom_sync()]. Unused on the derived
#'   (parents) path.
#' @param .table_type Internal. `"derived"` (default) or `"imported"`
#'   (set by `datom_sync()`).
#' @param .original_file_sha Internal. SHA of source file
#'   (set by `datom_sync()`); NULL for derived.
#' @param .original_format Internal. Original file format
#'   (set by `datom_sync()`); NULL for derived.
#' @param .healed Internal. `TRUE` when the caller has already run the merge
#'   check, heal's reset, the pull and heal's publish for this call, so a sync
#'   heals and pulls once rather than once per table.
#'
#' @return List with deployment details.
#' @export
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # --- Basic write (no lineage) ---
#'   dm <- datom_example_data("dm")
#'   datom_write(conn, data = dm, name = "dm")
#'
#'   # --- Write with a single parent ---
#'   # Each parent's data_sha and lineage are resolved by datom_parent.
#'   lb <- datom_example_data("lb")
#'   datom_write(conn, data = lb, name = "lb")
#'   lb_summary <- aggregate(
#'     list(n = lb$LBTESTCD), by = list(LBTESTCD = lb$LBTESTCD), FUN = length
#'   )
#'   datom_write(
#'     conn,
#'     data    = lb_summary,
#'     name    = "lb_summary",
#'     message = "Lab test counts",
#'     parents = list(
#'       datom_parent(conn, "lb", datom_history(conn, "lb")$version[1])
#'     )
#'   )
#'
#'   # --- Write with multiple parents ---
#'   # The source lineage is derived as the union of the parents' lineages.
#'   dm_lb_merged <- merge(dm, lb, by = "USUBJID")
#'   datom_write(
#'     conn,
#'     data    = dm_lb_merged,
#'     name    = "dm_lb_merged",
#'     message = "Demographics joined with lab results",
#'     parents = list(
#'       datom_parent(conn, "dm", datom_history(conn, "dm")$version[1]),
#'       datom_parent(conn, "lb", datom_history(conn, "lb")$version[1])
#'     )
#'   )
#'
#'   print(datom_list(conn))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_write <- function(conn,
                       data = NULL,
                       name = NULL,
                       metadata = NULL,
                       message = NULL,
                       parents = NULL,
                       .source_lineage = NULL,
                       .table_type = "derived",
                       .original_file_sha = NULL,
                       .original_format = NULL,
                       .healed = FALSE) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("conn must be a datom_conn object from datom_get_conn()")
  }

  # Forward-compatibility door. Above the routing returns on purpose: one of the
  # routes mirrors the whole local manifest to storage and never reaches the
  # manifest-writing step, so a check placed after the router would not cover
  # it. Above the hashing and the local writes too, so a refusal leaves nothing
  # half-written.
  #
  # `name` is NULL on the mirror-everything route, which is what tells the check
  # to inspect every artifact in the clone rather than one.
  .datom_check_write_entry(conn, name)

  # Route based on arguments

  if (is.null(data) && is.null(name)) {
    return(.datom_sync_data_metadata(conn))
  }

  if (is.null(data) && !is.null(name)) {
    return(.datom_sync_metadata(conn, name))
  }

  if (!is.data.frame(data)) {
    cli::cli_abort("{.arg data} must be a data frame.")
  }

  .datom_validate_name(name)

  # Parents must be resolved datom_parent() records. Derive the table's
  # source_lineage from their union and record lean parent edges. When no
  # parents are given, use the internal .source_lineage (imported path).
  if (!is.null(parents)) {
    .datom_validate_parents(parents)
    parent_lineages <- lapply(parents, function(p) p$source_lineage)
    source_lineage <- datom_lineage_union(parent_lineages)
    parents <- lapply(parents, function(p) list(
      source   = p$source,
      table    = p$table,
      version  = p$version,
      data_sha = p$data_sha
    ))
  } else {
    source_lineage <- .source_lineage
    .datom_validate_source_lineage(source_lineage)
  }

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "Write operations require {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "Write operations require a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }


  # 1. Canonical content hash: data_sha (the storage address). The
  #    all-offenders abort fires here -- before any git/storage/manifest
  #    mutation -- so a refusal leaves no partial state.
  data_sha <- .datom_canonical_hash(data)$data_sha

  # 2. Serialize parquet to a temp file and capture its size. Its hash is taken
  #    in step 5 only if these are the bytes that get stored.
  tmp <- tempfile(fileext = ".parquet")
  on.exit(unlink(tmp), add = TRUE)
  arrow::write_parquet(data, tmp)
  size_bytes <- as.numeric(fs::file_size(tmp))

  # 3. Build metadata. parquet_sha is set in step 5 (after change detection);
  #    it is excluded from metadata_sha, so this deferral does not affect the
  #    version identity.
  meta <- .datom_build_metadata(
    data, data_sha,
    custom = metadata,
    table_type = .table_type,
    parents = parents,
    source_lineage = source_lineage,
    size_bytes = size_bytes,
    original_file_sha = .original_file_sha,
    original_format = .original_format,
    # The repo's own declaration, not a label: a write requires a clone (checked
    # above), and a connection built from a clone reads `project_name` out of
    # `.datom/project.yaml`. Recording it here is what lets a later citation of
    # this artifact name its project without trusting whatever string a reader
    # happened to pass to datom_get_conn().
    project = conn$project_name
  )
  metadata_sha <- .datom_compute_metadata_sha(meta)

  # 3a. The merge check, heal's reset, the pull, then heal's publish, after
  #     every check above (each needs no storage state heal can change, so a
  #     mistyped argument is refused before heal acts) and before change
  #     detection, which reads the stored metadata heal may just have published.
  #     Heal acts on this table only: another artifact's unfinished work stops
  #     the write here, before anything is pushed or published.
  if (!isTRUE(.healed)) {
    .datom_heal(conn, artifact = name)
    .datom_pull_before_write(conn)
    .datom_heal_publish(conn, artifact = name)
  }

  # 4. Change detection (reuses the already-read current metadata).
  chg <- .datom_has_changes(conn, name, data_sha, metadata_sha)
  change_type <- chg$change_type

  # 4a. One name is one artifact. Writing a table over an existing set would
  #     clobber that set's metadata and history, so it is refused here -- on the
  #     document change detection has just read, before anything is written.
  .datom_check_artifact_kind(chg$current, name, "table")

  if (change_type == "none") {
    cli::cli_alert_info(
      "No changes detected for {.val {name}}. Skipping write."
    )
    return(invisible(list(
      name = name,
      data_sha = data_sha,
      metadata_sha = metadata_sha,
      action = "none"
    )))
  }

  # 5. The data file first: stored (only if absent) before any file in the
  #    clone changes, and the parquet_sha recorded is that of the stored bytes.
  #    Every refusal check above runs before this upload, so a refused write
  #    stores nothing.
  parquet_decision <- .datom_resolve_parquet_sha(
    conn, name, data_sha, tmp, change_type, chg$current
  )
  meta$parquet_sha <- parquet_decision$parquet_sha

  # 5a. Keep any top-level field the existing metadata document holds that this
  #     build cannot place -- step 3 rebuilt the document from scratch, which
  #     would otherwise delete it.
  #
  #     Placed here rather than in step 3 for the same reason parquet_sha is:
  #     metadata_sha has already been computed. Identity ignores fields it does
  #     not name, so either position gives the same hash today, but attaching
  #     after the fact means a carried field cannot reach a hash at all -- no
  #     later change to the identity field list can pull one in.
  meta <- .datom_carry_unknown_fields(
    meta,
    .datom_prior_metadata(conn, name),
    .datom_metadata_known_fields()
  )

  # 6. Write metadata + manifest locally
  write_result <- .datom_write_metadata_local(
    conn, name, meta, metadata_sha,
    message = message,
    original_file_sha = .original_file_sha
  )
  .datom_update_manifest_entry(
    conn, name,
    metadata_sha = metadata_sha,
    data_sha = data_sha,
    original_file_sha = .original_file_sha,
    format = .original_format
  )

  # 6a. The writer floor (R3.8), raised beside the clone's other files so it
  #     goes into this write's own commit, never a commit of its own: that would
  #     take whatever the user has staged.
  floor_file <- .datom_write_floor_local(conn)
  # 7. Commit + push, then publish metadata and manifest to storage -- in that
  #    order, shared with datom_write_set(). The data file is already stored
  #    (step 5).
  commit_sha <- .datom_commit_and_publish(
    conn, name,
    git_paths = c(write_result$git_paths, fs::path(conn$path, floor_file)),
    message = message %||% paste0("Update ", name)
  )

  cli::cli_alert_success(
    "Wrote {.val {name}} ({change_type}): {.val {substr(metadata_sha, 1, 8)}}"
  )

  invisible(list(
    name = name,
    data_sha = data_sha,
    metadata_sha = metadata_sha,
    action = change_type,
    commit_sha = commit_sha
  ))
}
