#' Read a datom Table
#'
#' Returns a table as a data frame: the current version by default, or a past
#' version when you pass `version` (copy it from [datom_history()]). Works with
#' both developer and reader connections. To read a set, use [datom_get_set()].
#'
#' @section Notes:
#' A version's history entry can carry notes, for example to say that rows
#' were erased from its data file. `datom_read()` shows the notes recorded for
#' the data file it reads, on any version that uses that file, as one message
#' of class `datom_version_note` before the data is read. Silence it with
#' [suppressMessages()], or catch it by class; its `notes` field holds the note
#' lines. Each note is shown on one line, with control characters turned into
#' spaces, cut at 500 characters; repeated notes show once, and after 10 a line
#' says how many more there are. A note that is not well formed is skipped. The
#' full text stays in the table's `version_history.json`.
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

  # 4. Show the notes recorded for this data file (#165), before the data read,
  #    so a note still shows when the read then fails: a note may be what
  #    explains the failure. One call per read, so one message.
  .datom_show_version_notes(
    name, resolved$version,
    .datom_version_note_lines(metadata_list$history, resolved$data_sha)
  )

  # 5. Download and read parquet, verifying its integrity against parquet_sha.
  .datom_read_parquet(
    conn, name, resolved$data_sha,
    parquet_sha = resolved$object_sha
  )
}


# --- Read infrastructure ------------------------------------------------------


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


#' The Parents and Source Lineage a Table Write Records
#'
#' One version for one meaning: the order the parents were given in, and a
#' parent listed twice, change nothing. The records are sorted by `source`,
#' `table`, `version` and `data_sha` in C-locale byte order, the same in every
#' session; the lineage is derived from them in that order; then each is reduced
#' to those four fields and repeats are dropped. A repeat is equal in all four.
#'
#' Every value recorded is a plain string. A name or a class on one (a version
#' taken from a named vector, `I()`) would be kept in memory and not come back
#' from the file as it was.
#'
#' @param parents A non-empty list of parent records that passed
#'   `.datom_validate_parents()`.
#' @return A list of `parents` and `source_lineage`, as the metadata records
#'   them.
#' @keywords internal
.datom_record_parents <- function(parents) {
  sort_key <- function(field) {
    vapply(parents, function(p) enc2utf8(as.character(p[[field]])), character(1L))
  }
  parents <- parents[order(sort_key("source"), sort_key("table"),
                           sort_key("version"), sort_key("data_sha"),
                           method = "radix")]
  lineage <- datom_lineage_union(lapply(parents, function(p) p$source_lineage))

  plain <- function(record) lapply(record, as.character)
  list(
    parents = unique(lapply(parents, function(p) {
      plain(p[c("source", "table", "version", "data_sha")])
    })),
    source_lineage = lapply(lineage, plain)
  )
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

  # An empty list, named or not, is no custom metadata.
  if (is.list(custom) && length(custom) == 0L) custom <- NULL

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
#' in `.datom/project.yaml`. From 0.3.0, [datom_init_repo()] sets it to 0.3.0,
#' and nothing lowers a higher one. Every command that commits or pushes first
#' pulls, then stops, changing nothing, when the installed datom is older. Ask
#' everyone who writes to a repo to upgrade together.
#'
#' Older releases are not all stopped. datom 0.2.0 checks the floor only in its
#' writes, and only as it was when [datom_get_conn()] connected, so a session
#' already connected keeps writing until R is restarted; its `datom_repo_*`
#' commands are never stopped. Releases before 0.2.0 never read it. A write
#' already running when a teammate raises the floor still lands; the next
#' command stops. A repo made before 0.3.0 has no floor, and datom 0.3.0 does
#' not write to it (see "Which branch writes to storage" below).
#'
#' @section Which branch writes to storage:
#' A project has one publish branch, recorded as `publish_branch` in
#' `.datom/project.yaml` by [datom_init_repo()] (`"main"` unless you chose
#' another), and only work on it reaches storage. On any other branch, or a
#' detached HEAD, `datom_write()`, [datom_write_set()], [datom_sync()],
#' [datom_validate()] with `fix = TRUE`, [datom_repo_set_data_store()] and
#' [datom_repo_attach_governance()] stop before writing to storage or pushing,
#' and name the
#' branch to go back to with [datom_repo_switch()]. Reads, [datom_pull()],
#' [datom_repo_commit()], [datom_repo_push()], [datom_repo_switch()],
#' [datom_storage_copy()] and [datom_storage_delete_prefix()] work on any
#' branch.
#'
#' A project created before datom 0.3.0 records no publish branch, so those
#' commands stop on every branch, saying so; datom does not assume `"main"`.
#' It still reads as before. To keep writing it, install the datom release it
#' was made with, or create a new project with this release and write its
#' tables into it; version history is not carried over.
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
  .datom_check_message_text(message)

  # Parents must be resolved datom_parent() records; an empty list means none.
  # They are checked as given, then recorded in one order with their lineage.
  # When there are none, use the internal .source_lineage (imported path).
  if (is.list(parents) && length(parents) == 0L) parents <- NULL
  if (!is.null(parents)) {
    .datom_validate_parents(parents)
    recorded <- .datom_record_parents(parents)
    parents <- recorded$parents
    source_lineage <- recorded$source_lineage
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

#' Publish One Table's Committed Version: `datom_write(conn, name =)`
#'
#' The metadata-only route. It rewrites none of the table's files: it publishes
#' the table's committed version -- snapshot, `version_history.json` and
#' `metadata.json`, then the manifest -- when storage lacks it. It makes no
#' commit. The case it is for: a write whose push succeeded and whose metadata
#' upload failed, so GitHub has the new version and readers still see the old.
#'
#' Heal runs here with **two lists**: the table is one the route publishes, and
#' none whose files it writes again. So heal's publish pushes and publishes the
#' table's committed version (the case above), while any uncommitted change to
#' its files or its manifest row stops the route before anything changes,
#' naming `datom_validate(fix = TRUE)`: datom's own files are not edited by hand
#' (an uncommitted change to one is treated as an unfinished write). To change a
#' table's custom metadata, write it with
#' `datom_write(conn, data, name, metadata = )`.
#'
#' In order: heal's reset (which starts with the merge check), the route's own
#' pull (the format check runs again after a merge), the check that the table
#' exists, heal's publish (a push first when the clone holds commits the remote
#' lacks, so storage never names a version GitHub does not have), then change
#' detection against the stored `metadata.json`, which catches what heal's
#' comparison of manifest rows cannot see: a stored `metadata.json` that differs
#' while the stored manifest row agrees. Everything goes up through the one
#' publish path, [.datom_publish_artifacts()], which pushes first when the clone
#' is ahead (heal pushed only for a differing row), with each history entry's
#' commit worked out from git.
#'
#' @param conn Connection object.
#' @param name Table name.
#' @return Invisibly, a list with `name`, `metadata_sha` (the committed version)
#'   and `action`: `"published"` when this call published the table, `"none"`
#'   when storage already held it.
#' @keywords internal
.datom_sync_metadata <- function(conn, name) {
  .datom_validate_name(name)

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "Metadata sync requires {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "Metadata sync requires a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }

  repo_path <- conn$path
  table_dir <- fs::path(repo_path, name)

  # Heal publishes this table and rewrites none of its files, so an uncommitted
  # change to them stops the route. The pull then brings the clone up to date. A
  # collaborator on a newer datom can land their manifest or this table's
  # metadata.json in it, so after a merge the forward-compatibility checks run
  # again on every artifact, against what the pull left on disk; without a merge
  # nothing new arrived, and the check at datom_write()'s door already read this
  # table.
  .datom_heal(conn, artifact = name, rewrite = character())
  .datom_pull_before_write(conn)

  # After the pull, which can bring the table in; before heal's publish, so a
  # mistyped name pushes nothing.
  metadata_path <- fs::path(table_dir, "metadata.json")
  if (!fs::file_exists(metadata_path)) {
    cli::cli_abort(c(
      "No metadata found for table {.val {name}}.",
      "i" = "Expected {.path {metadata_path}} to exist."
    ))
  }

  # The case this route exists for -- the table's committed version pushed or
  # not, its stored manifest row behind -- is heal's publish.
  published <- .datom_heal_publish(conn, artifact = name)$published
  if (name %in% names(published)) {
    return(invisible(list(
      name = name,
      metadata_sha = published[[name]],
      action = "published"
    )))
  }

  metadata <- .datom_read_clone_json(repo_path, paste0(name, "/metadata.json"))
  metadata_sha <- .datom_compute_metadata_sha(metadata)

  # The stored metadata.json can differ while the stored manifest row agrees
  # (two publishes that crossed, or a document committed outside datom); heal
  # compares manifest rows only, so the route checks the document itself.
  change_type <- .datom_has_changes(conn, name, metadata$data_sha, metadata_sha)$change_type

  if (change_type == "none") {
    cli::cli_alert_info("No metadata changes for {.val {name}}. Skipping sync.")
    return(invisible(list(
      name = name,
      metadata_sha = metadata_sha,
      action = "none"
    )))
  }

  # The publish pushes first when the clone is ahead (heal pushed only for a
  # differing manifest row, which this case is not), so storage never names a
  # version GitHub lacks. The route makes no commit, so it has none to hand on:
  # every history entry's `commit_sha` is worked out from git. See
  # `R/version-commit.R`.
  .datom_publish_artifacts(conn, name)

  cli::cli_alert_success("Published {.val {name}}'s committed version to storage.")

  invisible(list(
    name = name,
    metadata_sha = metadata_sha,
    action = "published"
  ))
}
