# ref.json -- Data Location Reference
#
# `ref.json` lives at the **governance store** and tells readers where data
# currently lives. Always present; never absent. Single read, no recursion.
#
# Structure:
#   {
#     "current": { "type": "s3"|"local", "root": "...", "prefix": "...", "region": "...",
#                  "endpoint": "..." },
#     (one shape for every location record: .datom_location_record(); for a
#     local folder no region and no endpoint, for S3 an endpoint only when not
#     standard AWS)
#     "previous": [
#       {
#         "type": "s3"|"local", "root": "...", "prefix": "...", "region": "...",
#         "migrated_at": "2026-01-15T00:00:00Z",
#         "sunset_at": "2026-04-15T00:00:00Z"
#       }
#     ]
#   }


#' The Fields of a Data Location Record
#'
#' Every record of where a project's data lives -- `ref.json`'s `current`,
#' `project.yaml`'s `storage.data`, and the record a store is compared as --
#' holds these fields and no other location fields (R3.9). Append-only, like
#' datom's other vocabulary lists: [datom_repo_set_data_store()] removes exactly
#' these names before writing a new record and keeps every other key, which a
#' newer datom may have put there.
#'
#' @keywords internal
.datom_location_fields <- c("type", "root", "prefix", "region", "endpoint")


#' Normalise a Data Location Record
#'
#' One shape, whatever wrote the record:
#' - `type` (`"s3"` or `"local"`; a record with none is read as S3, the only
#'   backend before `type` was written), `root`, and `prefix` only when not
#'   empty;
#' - for S3, `region` always (`"us-east-1"` when absent, as before) and
#'   `endpoint` only when not empty;
#' - for a local folder, no `region` and no `endpoint`.
#'
#' Fields outside [.datom_location_fields] are dropped: they are not part of
#' where the data is.
#'
#' @param x A list carrying location fields, e.g. a parsed `ref.json`
#'   `current` or `project.yaml`'s `storage.data`.
#' @return A location record.
#' @keywords internal
.datom_location_normalize <- function(x) {
  scalar <- function(v) {
    if (is.null(v) || length(v) == 0L) return(NULL)
    v <- as.character(v)[[1L]]
    if (is.na(v) || !nzchar(v)) NULL else v
  }
  type <- scalar(x$type) %||% "s3"
  rec <- list(type = type, root = scalar(x$root))
  rec$prefix <- .datom_normalize_prefix(x$prefix)
  if (identical(type, "s3")) {
    rec$region <- scalar(x$region) %||% "us-east-1"
    rec$endpoint <- scalar(x$endpoint)
  }
  rec
}


#' The Data Location Record of a Store Component
#'
#' The one builder of a location record (R3.9, decision 17): `ref.json`'s
#' `current`, `project.yaml`'s `storage.data` at init and after a repoint, and
#' the record a store is compared as all come from here, so the comparer never
#' sees two spellings of one location.
#'
#' @param component A `datom_store_s3` or `datom_store_local` component. A
#'   credentials-only component names no location and is refused.
#' @return A location record (see [.datom_location_normalize()]).
#' @keywords internal
.datom_location_record <- function(component) {
  if (is_datom_store_s3_creds(component)) {
    cli::cli_abort("A {.fn datom_store_s3_creds} component names no data location.")
  }
  .datom_location_normalize(list(
    type     = .datom_store_backend(component),
    root     = .datom_store_root(component),
    prefix   = component$prefix,
    region   = .datom_store_region(component),
    endpoint = component$endpoint
  ))
}


#' Do Two Records Name the Same Data Location?
#'
#' Compares every location field of the two, after normalising both, so a
#' missing field and an empty one count as equal (an absent prefix and `""`),
#' and a record written by hand with a stray field compares by its location
#' alone.
#'
#' @param a,b Location records, or lists carrying location fields.
#' @return `TRUE` or `FALSE`.
#' @keywords internal
.datom_location_same <- function(a, b) {
  identical(.datom_location_normalize(a), .datom_location_normalize(b))
}


#' The Location Fields on Which Two Records Differ
#'
#' For messages: names the fields, with both values, so a stop or a warning
#' says what differs rather than only that something does.
#'
#' @param a,b Location records, or lists carrying location fields.
#' @param labels The two records' names for the message, e.g.
#'   `c("ref.json", "project.yaml")`.
#' @return A character vector, one line per differing field (empty when the two
#'   are the same).
#' @keywords internal
.datom_location_diff <- function(a, b, labels) {
  a <- .datom_location_normalize(a)
  b <- .datom_location_normalize(b)
  # The lines go into cli messages, which read braces as code: escape them.
  shown <- function(v) {
    if (is.null(v)) return("<none>")
    gsub("}", "}}", gsub("{", "{{", v, fixed = TRUE), fixed = TRUE)
  }
  fields <- .datom_location_fields[vapply(.datom_location_fields, function(f) {
    !identical(a[[f]], b[[f]])
  }, logical(1))]
  vapply(fields, function(f) {
    sprintf("%s: %s %s, %s %s", f, labels[[1L]], shown(a[[f]]),
            labels[[2L]], shown(b[[f]]))
  }, character(1), USE.NAMES = FALSE)
}


#' Create Initial ref.json Content
#'
#' Builds the initial `ref.json` structure from the data store component.
#' No `previous` entries on first creation. `current` is
#' [.datom_location_record()], which leaves out empty fields: a NULL prefix
#' would otherwise serialise as an empty JSON object and read back as `list()`.
#'
#' @param data_store A store component (the data portion of the store).
#' @return A list suitable for JSON serialization.
#' @keywords internal
.datom_create_ref <- function(data_store) {
  list(
    current = .datom_location_record(data_store),
    previous = list()
  )
}


#' Resolve Data Location from Governance Store
#'
#' Reads `projects/{project_name}/ref.json` from the governance store and
#' returns the current data location as a named list. Single read, no
#' recursion, no chain-walking.
#'
#' If the ref has `previous` entries, a deprecation-style warning is emitted
#' to alert users that a migration occurred and old locations may sunset.
#'
#' @param gov_conn A `datom_conn`-like object scoped to the governance store
#'   (i.e., `root`, `prefix`, `client` point to the governance store).
#'   Typically produced by `.datom_conn_for(conn, "gov")`.
#' @param project_name Project name string. Used to build the project-scoped
#'   storage key `projects/{project_name}/ref.json`.
#' @return A named list with `root`, `prefix`, `region` for the current
#'   data location.
#' @keywords internal
.datom_resolve_ref <- function(gov_conn, project_name = NULL) {
  project_name <- project_name %||% gov_conn$project_name
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required to resolve ref.json.")
  }

  storage_key <- glue::glue("projects/{project_name}/ref.json")

  ref <- tryCatch(
    .datom_storage_read_json(gov_conn, storage_key),
    error = function(e) {
      cli::cli_abort(
        c(
          "Failed to read {.file ref.json} from governance store.",
          "x" = "Root: {.val {gov_conn$root}}",
          "x" = "Key: {.val {storage_key}}",
          "i" = "Underlying error: {conditionMessage(e)}",
          "i" = "The governance store may be unreachable or {.file ref.json} may not exist."
        ),
        parent = e
      )
    }
  )

  .datom_parse_ref(ref, gov_conn$root)
}


#' Resolve Data Location from Local Gov Clone
#'
#' Reads `projects/{project_name}/ref.json` directly from a local gov clone
#' on disk. Faster than storage reads, works offline, and reflects the last
#' gov-clone refresh. Used for developer connections.
#'
#' @param gov_local_path Absolute path to the local gov clone.
#' @param project_name Project name string.
#' @return A named list with `root`, `prefix`, `region` for the current
#'   data location.
#' @keywords internal
.datom_resolve_ref_from_clone <- function(gov_local_path, project_name) {
  if (is.null(gov_local_path) || !nzchar(gov_local_path)) {
    cli::cli_abort("{.arg gov_local_path} is required to read ref.json from clone.")
  }
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required to read ref.json from clone.")
  }

  ref_path <- fs::path(gov_local_path, "projects", project_name, "ref.json")
  if (!fs::file_exists(ref_path)) {
    cli::cli_abort(c(
      "Failed to read {.file ref.json} from local gov clone.",
      "x" = "Path: {.path {ref_path}}",
      "i" = "The project may not be registered, or the clone may be stale.",
      "i" = "Refresh the gov clone (e.g. {.code datomanager::gov_pull()}) and retry."
    ))
  }

  ref <- tryCatch(
    jsonlite::read_json(ref_path, simplifyVector = FALSE),
    error = function(e) {
      cli::cli_abort(
        c(
          "Failed to parse {.file ref.json} from local gov clone.",
          "x" = "Path: {.path {ref_path}}",
          "i" = "Underlying error: {conditionMessage(e)}"
        ),
        parent = e
      )
    }
  )

  .datom_parse_ref(ref, source = ref_path)
}


#' Parse a ref.json structure into a location list
#'
#' Common parsing logic shared by storage-backed and clone-backed ref readers.
#' Returns the same record shape as [.datom_location_record()]: until 0.3.0
#' this returned no `type` and gave every location a region, a local folder
#' included, which the comparer would read as a difference from every local
#' store.
#'
#' @param ref Parsed ref.json content (R list).
#' @param source Identifier for error messages (root, key, or path).
#' @return A location record (`type`, `root`, `prefix`, and for S3 `region` and
#'   `endpoint`).
#' @keywords internal
.datom_parse_ref <- function(ref, source) {
  current <- ref$current
  if (is.null(current) || is.null(current$root)) {
    cli::cli_abort(c(
      "Invalid {.file ref.json}: missing {.field current.root}.",
      "x" = "Source: {.val {source}}"
    ))
  }

  # Emit warning if there are previous migration entries
  previous <- ref$previous
  if (length(previous) > 0L) {
    last_migration <- previous[[1L]]
    sunset <- last_migration$sunset_at %||% "unknown"
    old_bucket <- last_migration$root %||% "unknown"
    cli::cli_warn(c(
      "Data was migrated from {.val {old_bucket}}.",
      "i" = "Previous location sunsets at: {.val {sunset}}.",
      "i" = "Update your store credentials if needed."
    ))
  }

  .datom_location_normalize(current)
}


#' Normalize a prefix value to NULL or a non-empty string
#'
#' A NULL prefix serializes to JSON as an empty object ({}) and reads back as
#' an empty list, not NULL. Empty strings can also creep in. This collapses
#' all empty-ish forms (NULL, `list()`, `""`, `NA`) to NULL so that location
#' equality checks survive a JSON round-trip.
#'
#' @param prefix A raw prefix value from a parsed ref.json.
#' @return NULL or a single non-empty character string.
#' @keywords internal
.datom_normalize_prefix <- function(prefix) {
  if (is.null(prefix) || length(prefix) == 0L) return(NULL)
  prefix <- as.character(prefix)[[1L]]
  if (is.na(prefix) || !nzchar(prefix)) return(NULL)
  prefix
}


#' Build a temporary gov conn for ref resolution.
#' @noRd
.datom_build_gov_resolve_conn <- function(store) {
  gov_backend <- .datom_store_backend(store$governance)
  gov_root    <- .datom_store_root(store$governance)
  gov_prefix  <- store$governance$prefix
  gov_region  <- .datom_store_region(store$governance)
  # The governance component's own endpoint, never the data component's.
  endpoint    <- if (gov_backend == "s3") store$governance$endpoint else NULL

  gov_client <- if (gov_backend == "s3") {
    .datom_s3_client(
      store$governance$access_key, store$governance$secret_key,
      region = gov_region %||% "us-east-1", endpoint = endpoint,
      session_token = store$governance$session_token
    )
  } else {
    NULL
  }

  new_datom_conn(
    project_name = "ref-resolve",
    root = gov_root,
    prefix = gov_prefix,
    region = gov_region %||% "us-east-1",
    client = gov_client,
    path = NULL,
    role = "reader",
    endpoint = endpoint,
    backend = gov_backend
  )
}

#' Resolve Data Location via Ref (Conn-Time Helper)
#'
#' Called during `datom_get_conn()` for both readers and developers when a
#' governance store is given. Reads `ref.json`, the location every connection
#' uses (R3.4, DD1), and returns it as a location record.
#'
#' **Where `ref.json` is read** (decision E): from governance storage first,
#' for a developer as for a reader, the same source the write check reads, so
#' a connection and a write cannot disagree because a developer's governance
#' clone is behind (datom cannot update that clone). The clone is read only
#' when storage cannot be, with a warning of its own; when neither can be
#' read, the store's own location is used, with the older warning.
#'
#' **A developer's move detection compares `ref.json` with `project.yaml`**,
#' not with the store (decision C): the store's own location is not used once
#' `ref.json` is read, and a credentials-only store names none. On a
#' difference the clone is pulled and the two compared again; if they still
#' differ, this stops, naming every field that differs.
#'
#' **The caller decides whether governance is attached** (no `governance.json`
#' in the clone means none): a developer's call passes a store whose
#' `governance` is set only then, so a project with no governance never
#' follows another governance's `ref.json`.
#'
#' @param store A `datom_store` object.
#' @param role `"developer"` or `"reader"`.
#' @param project_name Project name (required when governance is present).
#' @param path Local repo path (developers only; NULL for readers).
#' @param gov_local_path Absolute path to the local gov clone (developers
#'   only; NULL for readers or when the clone does not yet exist).
#' @return A location record from `ref.json`, or NULL when there is no
#'   governance or `ref.json` could not be read (the store's location is then
#'   used).
#' @keywords internal
.datom_resolve_data_location <- function(store, role, project_name = NULL,
                                          path = NULL, gov_local_path = NULL) {
  # No governance component -> skip ref resolution
  if (is.null(store$governance)) return(NULL)

  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required when a governance store is configured.")
  }

  ref_location <- .datom_read_ref_location(store, project_name, gov_local_path)

  if (is.null(ref_location)) {
    # Credentials-only store has no fallback location; abort rather than
    # silently proceeding with a NULL root.
    if (is_datom_store_s3_creds(store$data)) {
      cli::cli_abort(c(
        "Cannot connect: {.fn datom_store_s3_creds} data store has no location.",
        "x" = "ref.json could not be resolved for project {.val {project_name}}.",
        "i" = "Ensure governance is reachable and the gov clone is up to date (e.g. {.code datomanager::gov_pull()})."
      ))
    }
    return(NULL)
  }

  if (role == "developer" && !is.null(path)) {
    .datom_follow_ref_in_clone(store, path, ref_location)
  } else if (!is_datom_store_s3_creds(store$data) &&
             !.datom_location_same(ref_location, .datom_location_record(store$data))) {
    # Reader: the connection follows ref.json; say the store is out of date.
    store_root <- .datom_store_root(store$data)
    cli::cli_warn(c(
      "Data has been migrated to a new location.",
      "i" = "ref.json points to {.val {ref_location$root}} but your store has {.val {store_root}}.",
      "i" = "Update your store config to stop this warning."
    ))
  }

  ref_location
}


#' Read `ref.json`: Governance Storage First, Then the Clone
#'
#' Decision E: storage is the source the write check reads, so it is read
#' first. The governance clone serves only when storage cannot be read, and
#' then a warning says so and that writes stop until storage can be read (the
#' write check needs storage). When neither can be read, `NULL`: the caller
#' uses the store's own location, under the older warning.
#'
#' @param store A `datom_store` object with a governance component.
#' @param project_name Project name.
#' @param gov_local_path The local governance clone, or `NULL`.
#' @return A location record, or `NULL`.
#' @keywords internal
.datom_read_ref_location <- function(store, project_name, gov_local_path) {
  from_storage <- tryCatch(
    .datom_resolve_ref(.datom_build_gov_resolve_conn(store), project_name),
    error = function(e) e
  )
  if (!inherits(from_storage, "error")) return(from_storage)

  clone_has_ref <- !is.null(gov_local_path) && nzchar(gov_local_path) &&
    fs::file_exists(fs::path(gov_local_path, "projects", project_name, "ref.json"))
  if (clone_has_ref) {
    from_clone <- tryCatch(
      .datom_resolve_ref_from_clone(gov_local_path, project_name),
      error = function(e) e
    )
    if (!inherits(from_clone, "error")) {
      cli::cli_warn(
        c(
          "Could not read {.file ref.json} for project {.val {project_name}} \\
           from governance storage; the data location comes from the \\
           governance clone instead.",
          "i" = "Underlying error: {conditionMessage(from_storage)}",
          "!" = "Writes stop until governance storage can be read."
        ),
        class = "datom_ref_from_clone"
      )
      return(from_clone)
    }
  }

  cli::cli_warn(c(
    "Could not resolve ref.json for project {.val {project_name}}.",
    "i" = "Underlying error: {conditionMessage(from_storage)}",
    "i" = "Proceeding with store-configured data location."
  ))
  NULL
}


#' A Developer's Clone Follows `ref.json`
#'
#' Compares `ref.json` with the clone's `project.yaml` (decision C). When they
#' differ the clone is pulled, since a proper move updates `project.yaml` too,
#' and the two are compared again. A clone with no `storage.data` has nothing
#' to compare.
#'
#' @param store A `datom_store` object (for the GitHub token).
#' @param path The clone.
#' @param ref_location The location `ref.json` gave.
#' @return Invisibly `NULL`. Stops when the two still differ after the pull.
#' @keywords internal
.datom_follow_ref_in_clone <- function(store, path, ref_location) {
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  recorded <- function() {
    if (!fs::file_exists(yaml_path)) return(NULL)
    cfg <- yaml::read_yaml(yaml_path)
    # The pull below may replace this file, so the copy checked when the
    # connection started is not necessarily the one read here. A
    # `min_writer_version` the pull brings in needs nothing here: the write
    # check reads it from this file on every write.
    .datom_check_project_schema(cfg, source = yaml_path)
    cfg$storage$data
  }

  before <- recorded()
  if (is.null(before) || .datom_location_same(ref_location, before)) {
    return(invisible(NULL))
  }

  cli::cli_alert_info("ref.json and project.yaml name different data locations -- pulling git to sync.")
  tryCatch(
    .datom_git_pull(path, pat = store$github_pat),
    error = function(e) {
      cli::cli_abort(c(
        "Failed to auto-pull git after detecting migration.",
        "i" = "ref.json points to {.val {ref_location$root}} but {.file project.yaml} names {.val {before$root %||% \"<none>\"}}.",
        "i" = "Git pull error: {conditionMessage(e)}"
      ), parent = e)
    }
  )

  after <- recorded()
  if (is.null(after) || .datom_location_same(ref_location, after)) {
    return(invisible(NULL))
  }
  diff <- .datom_location_diff(ref_location, after, c("ref.json", "project.yaml"))
  cli::cli_abort(c(
    "ref.json and project.yaml disagree after git pull.",
    stats::setNames(diff, rep("x", length(diff))),
    "i" = "This may indicate a conflict. Resolve manually."
  ))
}


#' Validate Data Store Reachability
#'
#' Checks that the data store at the ref-resolved location is reachable.
#' For S3: HeadBucket. For local: dir_exists. Provides actionable error
#' messages when data is unreachable after migration.
#'
#' @param conn A `datom_conn` object (already ref-resolved).
#' @param migrated Logical, whether a migration was detected.
#' @return Invisible TRUE on success. Warns on network error (offline use ok).
#' @keywords internal
.datom_check_data_reachable <- function(conn, migrated = FALSE) {
  backend <- conn$backend %||% "s3"

  if (backend == "s3") {
    # Skip if client is NULL or not a real paws client
    if (is.null(conn$client) || !is.function(conn$client$head_bucket)) {
      return(invisible(TRUE))
    }
    tryCatch({
      conn$client$head_bucket(Bucket = conn$root)
    }, error = function(e) {
      msg <- conditionMessage(e)
      if (grepl("403|Forbidden|AccessDenied", msg)) {
        if (migrated) {
          cli::cli_abort(c(
            "Data was migrated to {.val {conn$root}} but your credentials can't access it.",
            "x" = "HeadBucket returned 403 / Access Denied.",
            "i" = "Update your store credentials for the new data location."
          ), parent = e)
        } else {
          cli::cli_abort(c(
            "Data store {.val {conn$root}} is unreachable.",
            "x" = "HeadBucket returned 403 / Access Denied.",
            "i" = "Check your AWS credentials and IAM permissions."
          ), parent = e)
        }
      } else if (grepl("404|NoSuchBucket|NotFound", msg)) {
        cli::cli_abort(c(
          "Data store bucket {.val {conn$root}} does not exist.",
          "x" = "HeadBucket returned 404 / Not Found."
        ), parent = e)
      } else {
        # Network error -- warn, don't fail (offline use)
        cli::cli_warn(c(
          "Could not verify data store reachability.",
          "i" = "Underlying error: {conditionMessage(e)}",
          "i" = "Proceeding anyway -- operations may fail later."
        ))
      }
    })
  } else if (backend == "local") {
    if (!fs::dir_exists(conn$root)) {
      if (migrated) {
        cli::cli_abort(c(
          "Data was migrated to {.val {conn$root}} but the directory does not exist.",
          "i" = "Update your store config or create the directory."
        ))
      } else {
        cli::cli_abort(c(
          "Data store directory {.val {conn$root}} does not exist.",
          "i" = "Check the path in your store configuration."
        ))
      }
    }
  }

  invisible(TRUE)
}


#' Check ref.json Matches Connection (Write-Time Guard)
#'
#' Re-resolves `ref.json` from the governance store and compares against the
#' current connection's data location. Errors if they disagree, preventing
#' writes to the wrong location after a migration.
#'
#' @param conn A `datom_conn` object.
#' @return Invisible TRUE if current, or skips silently if no governance fields.
#' @keywords internal
.datom_check_ref_current <- function(conn) {
  # No governance fields -> legacy conn, skip
  if (is.null(conn$gov_root)) return(invisible(TRUE))

  gov_conn <- .datom_conn_for(conn, "gov")

  ref_location <- tryCatch(
    .datom_resolve_ref(gov_conn, conn$project_name),
    error = function(e) {
      cli::cli_abort(
        c(
          "Cannot write: ref.json could not be read from governance store.",
          "i" = "Underlying error: {conditionMessage(e)}",
          "i" = "Writing without a verified data location risks orphaning data.",
          "i" = "Check governance store connectivity and retry."
        ),
        parent = e
      )
    }
  )

  if (!identical(ref_location$root, conn$root) ||
      !identical(ref_location$prefix %||% NULL, conn$prefix %||% NULL)) {
    cli::cli_abort(c(
      "Data location changed since connection was created.",
      "x" = "ref.json: root={.val {ref_location$root}}, prefix={.val {ref_location$prefix}}",
      "x" = "conn: root={.val {conn$root}}, prefix={.val {conn$prefix}}",
      "i" = "Run {.fn datom_pull} to refresh your gov clone, then rebuild your connection with {.fn datom_get_conn}."
    ))
  }

  invisible(TRUE)
}
