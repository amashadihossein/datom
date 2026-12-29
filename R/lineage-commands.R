# --- Parent constructor --------------------------------------------------

#' Name an Input for a Table You Are About to Write
#'
#' Use before [datom_write()] when the table you are writing was made from other
#' datom tables. Each call names one input -- one table at one exact version --
#' and returns a note that [datom_write()] saves with the new table, so its
#' [lineage][datom-package] records what it was made from. For several inputs,
#' make one call each and pass them together as a list to `parents`. If the
#' inputs are members of a set, pass the set as `x` and name several tables at
#' once; each gets the version the set pins.
#'
#' The parent's data fingerprint is read from the parent's own saved record; you
#' cannot supply it, so a lineage entry cannot claim data the parent never had.
#' The record is plain data with no connection inside, so it can be saved and
#' reused.
#'
#' Same-project and cross-project parents are declared identically -- the
#' only difference is which connection is passed. `source` is always derived
#' from the connection's `project_name`.
#'
#' @section Taking the version from a set:
#' When the inputs of a derivation are members of a set, pass the set as `x`
#' instead of a `version`: each `table` is looked up among the set's members and
#' declared at the version the set pins. That keeps the parents a derived table
#' records in step with the set it is derived through, without looking each
#' version up by hand.
#'
#' The member is chosen exactly as [datom_fetch_member()] chooses it. A name
#' held by two members -- a current table beside a locked baseline, say -- stops
#' and lists both; narrow with `tags`. A member that is itself a set stops too,
#' since only a table can be a parent.
#'
#' With `x`, `table` may name several tables and the result is **always a
#' list** of parent records, even for one table, so it can be passed straight to
#' the `parents` argument of [datom_write()]. Without `x` the result is one
#' record, as it always was.
#'
#' @param conn A `datom_conn` scoped to the parent's project store, from
#'   [datom_get_conn()].
#' @param table Parent table name (single non-empty validated string). With `x`,
#'   a character vector of one or more member names.
#' @param version Parent version (metadata_sha; single non-empty string).
#'   Exactly one of `version` and `x` is required.
#' @param x Optional `datom_set` from [datom_get_set()] (or one being built)
#'   whose members supply the versions. Exactly one of `version` and `x` is
#'   required.
#' @param tags Optional named list of labels narrowing a member name the set
#'   holds more than once, e.g. `list(type = "input")`. Only with `x`.
#' @return Without `x`, a list with exactly `source`, `table`, `version`,
#'   `data_sha`, and `source_lineage`. `source` is the project the parent's own
#'   metadata says it belongs to, falling back to the project manifest and then
#'   to the connection's name (see `.datom_declared_project()`) -- **not** simply
#'   the name on `conn`, which on a reader connection is an unverified label and
#'   which `source` cannot afford, since it is part of the declaring table's
#'   version. `source_lineage` is `NULL` when the snapshot carries none. With
#'   `x`, an unnamed list of such records, one per `table`, in the order given.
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
#'   # Resolve a parent declaration to pass to the parents argument of
#'   # datom_write.
#'   print(datom_parent(conn, "dm", subset(datom_history(conn, "dm"), current)$version))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_parent <- function(conn, table, version = NULL, x = NULL, tags = NULL) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort(
      "{.arg conn} must be a {.cls datom_conn} from {.fn datom_get_conn}."
    )
  }

  # Both or neither is refused rather than resolved by precedence: with both,
  # one of them would be silently ignored, and the parent recorded -- which is
  # part of the declaring table's version -- might not be the one intended.
  if (is.null(version) == is.null(x)) {
    cli::cli_abort(
      c(
        "Give exactly one of {.arg version} and {.arg x}.",
        "i" = "{.arg version} declares the parent at a version you name; \\
               {.arg x} takes the version from a set's member of that name."
      ),
      class = "datom_parent_version_or_set"
    )
  }

  if (is.null(x)) {
    if (!is.null(tags)) {
      cli::cli_abort(
        c(
          "{.arg tags} narrows a set's members, and no set was given.",
          "i" = "Pass the set as {.arg x}, or drop {.arg tags}."
        ),
        class = "datom_parent_tags_without_set"
      )
    }
    return(.datom_parent_record(conn, table, version))
  }

  .datom_parents_from_set(conn, table, x, tags)
}

#' Declare Parents at the Versions a Set Pins
#'
#' The `x =` route of [datom_parent()]. Each name is resolved by
#' [datom_find_member()], the resolver [datom_fetch_member()] uses for a name,
#' so the two verbs cannot pick different members for the same name and labels.
#' Tag validation is the same call with the same remedy, for the same reason.
#'
#' @param conn A `datom_conn` scoped to the parents' project.
#' @param table Character vector of member names.
#' @param x A `datom_set`.
#' @param tags Optional label filter.
#' @return An unnamed list of parent records, one per `table`.
#' @keywords internal
.datom_parents_from_set <- function(conn, table, x, tags) {
  members <- .datom_set_members(x)

  if (!is.null(tags)) {
    .datom_validate_tag_map(
      tags, "tags",
      remedy = "Narrow by labels a member carries, e.g. \\
                {.code list(type = \"input\")}."
    )
  }

  if (!is.character(table) || length(table) == 0L || anyNA(table)) {
    cli::cli_abort(
      c(
        "{.arg table} must be one or more member names.",
        "i" = "For example: {.code table = c(\"dm\", \"lb\")}."
      )
    )
  }

  # lapply rather than purrr::map: the resolver's conditions (an ambiguous name,
  # a member that is not a table) must reach the caller with their own class,
  # and purrr re-signals a mapped function's error as its own.
  lapply(table, function(name) {
    .datom_validate_name(name)
    record <- datom_find_member(members, name, tags)
    id <- .datom_member_id(record)

    if (!identical(id$kind, "table")) {
      cli::cli_abort(
        c(
          "Member {.val {name}} is a {id$kind}, and only a table can be a \\
           parent.",
          "i" = "A set is cited as a member of another set, not declared as \\
                 a table's parent."
        ),
        class = "datom_parent_not_a_table"
      )
    }

    .datom_parent_record(conn, name, id$version)
  })
}

#' Get Parent Lineage for a Table
#'
#' Reads the `parents` field from a table's metadata. Returns the lineage
#' entries recorded at write time by [datom_write()]. For imported tables or
#' derived tables with no recorded lineage, returns `NULL`.
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param name Table name.
#' @param version Optional metadata_sha (datom version). If NULL, reads
#'   current metadata. If provided, fetches the versioned metadata snapshot
#'   from S3.
#'
#' @return List of parent entries (each with `source`, `table`, `version`,
#'   `data_sha`), or `NULL` if no lineage is recorded. The `data_sha` field
#'   is the parent's authoritative data SHA recorded via [datom_parent()],
#'   and together with `source` and `version` is sufficient to select the
#'   parent's project connection and its pinned version. The entries are sorted
#'   by `source`, `table`, `version` and `data_sha`, each listed once, whatever
#'   order [datom_write()] was given them in; a version written before datom
#'   0.3.0 keeps the order given.
#' @seealso [datom_get_lineage()] for a unified interface that also exposes
#'   the transitive `source_lineage` field via `depth = "source"`.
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
#'   dm <- datom_example_data("dm")
#'   datom_write(conn, data = dm, name = "dm")
#'   datom_write(
#'     conn,
#'     data    = dm[dm$SEX == "F", ],
#'     name    = "dm_female",
#'     parents = list(datom_parent(conn, "dm", subset(datom_history(conn, "dm"), current)$version))
#'   )
#'   print(datom_get_parents(conn, "dm_female"))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_get_parents <- function(conn, name, version = NULL) {
  datom_get_lineage(conn, name, version = version, depth = "parents")
}

#' Show a Table's Original Sources or Direct Inputs
#'
#' Answers "where did this table come from?" from the table's own record. By
#' default (`depth = "source"`) it lists the original imported tables at the
#' start of the chain, skipping the tables in between; `depth = "parents"`
#' lists only its direct inputs, one step back. Works for any version, and with
#' reader connections.
#'
#' It needs access to this table's project only, not to the projects its
#' sources live in.
#'
#' The two fields answer different questions:
#' - `"source"`: "what raw datasets does this table ultimately depend on?"
#'   (audit, regulatory disclosure, reproducibility scope). Derived at write
#'   time as the deduplicated union of the parents' `source_lineage` fields.
#' - `"parents"`: "what did this table come from one step back?"
#'   (debugging, diff, replay). Equivalent to [datom_get_parents()].
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param name Table name.
#' @param version Optional metadata_sha (datom version). If NULL, reads
#'   current metadata. If provided, fetches the versioned metadata snapshot.
#' @param depth One of `"source"` (default) or `"parents"`.
#'
#' @return For `depth = "source"`: the table's recorded `source_lineage` --
#'   a list of source-table descriptors (each with `project`, `table`,
#'   `version_sha`), or `NULL` if the field is absent.
#'   For `depth = "parents"`: list of parent entries (each with `source`,
#'   `table`, `version`, `data_sha`), or `NULL` if no lineage is recorded.
#' @seealso [datom_get_parents()] for a direct shorthand for the `"parents"` depth.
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
#'   print(datom_get_lineage(conn, "dm", depth = "parents"))
#'   print(datom_get_lineage(conn, "dm", depth = "source"))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_get_lineage <- function(conn, name, version = NULL,
                              depth = c("source", "parents")) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  .datom_validate_name(name)
  depth <- match.arg(depth)

  if (is.null(version)) {
    metadata_key <- .datom_artifact_meta_key(name, "metadata")
  } else {
    if (!is.character(version) || length(version) != 1L || !nzchar(version)) {
      cli::cli_abort("{.arg version} must be a single non-empty string or NULL.")
    }
    # version is spliced into a storage key; reject path-traversal / non-hex.
    .datom_validate_sha(version, arg = "version")
    metadata_key <- .datom_artifact_snapshot_key(name, version)
  }

  metadata <- tryCatch(
    .datom_storage_read_json(conn, metadata_key),
    error = function(e) {
      .datom_pass_credentials(e)
      if (is.null(version)) {
        cli::cli_abort(c(
          "No metadata found for table {.val {name}}.",
          "i" = "The table may not exist.",
          "i" = "Underlying error: {conditionMessage(e)}"
        ))
      } else {
        cli::cli_abort(c(
          "Version {.val {version}} not found for table {.val {name}}.",
          "i" = "Use {.fn datom_history} to see available versions.",
          "i" = "Underlying error: {conditionMessage(e)}"
        ))
      }
    }
  )

  if (depth == "source") {
    metadata$source_lineage
  } else {
    metadata$parents
  }
}
