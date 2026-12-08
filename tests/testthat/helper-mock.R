# Test helpers — loaded automatically by testthat before tests run

#' Build a Mock datom_conn for Testing
#'
#' Creates a minimal `datom_conn` object wrapping a mock S3 client.
#' The mock client should be a list with mock methods (e.g., `put_object`,
#' `get_object`, `head_object`).
#'
#' @param mock_client A list with mock S3 methods.
#' @param bucket Bucket name (default `"test-bucket"`).
#' @param prefix Prefix (default `"proj"`). Use `NULL` for no prefix.
#' @return A `datom_conn` object.
mock_datom_conn <- function(mock_client,
                           root = "test-bucket",
                           prefix = "proj",
                           gov_root = NULL,
                           gov_prefix = NULL,
                           gov_region = NULL,
                           gov_backend = NULL,
                           gov_client = NULL) {
  structure(
    list(
      project_name = "test-project",
      backend = "s3",
      root = root,
      prefix = prefix,
      region = "us-east-1",
      client = mock_client,
      path = NULL,
      role = "reader",
      endpoint = NULL,
      gov_root = gov_root,
      gov_prefix = gov_prefix,
      gov_region = gov_region,
      gov_backend = gov_backend,
      gov_client = gov_client
    ),
    class = "datom_conn"
  )
}

#' A stand-in for the data-file upload, `.datom_storage_upload_absent()`, that
#' records the keys it was given.
#'
#' Hand `$fn` to `local_mocked_bindings(.datom_storage_upload_absent = )`;
#' `$keys()` returns the storage keys it was called with, in order. With
#' `result = NULL` it passes each call through to the real upload, so a test on
#' a real project can count uploads without faking storage.
#'
#' **Counting this function, not the plain `.datom_storage_upload()`, is what
#' makes a "no upload" assertion mean anything** since data files stopped going
#' through the plain upload: a counter left on the old function stays at zero
#' whatever the write does. Nor can a backdated modification time stand in for
#' a count any more, because this upload never touches a stored file.
#'
#' `$shas()` returns the `sha256` each call was given (`NA` where it was
#' `NULL`), so a test can check that a caller hands the upload the hash it
#' records rather than leaving the upload to hash the file again.
#'
#' @param result What the stand-in returns: `"uploaded"` (the default),
#'   `"exists"`, or `NULL` to run the real upload.
#' @return A list with `fn`, `keys` and `shas`.
mock_upload_absent <- function(result = "uploaded") {
  keys <- character()
  shas <- character()
  real <- get(".datom_storage_upload_absent", envir = asNamespace("datom"))
  list(
    fn = function(conn, local_path, key, sha256 = NULL) {
      keys <<- c(keys, key)
      shas <<- c(shas, if (is.null(sha256)) NA_character_ else sha256)
      if (is.null(result)) real(conn, local_path, key, sha256 = sha256) else result
    },
    keys = function() keys,
    shas = function() shas
  )
}

#' Evaluate a connection-creating expression, muffling only the benign,
#' well-understood conn-time warnings.
#'
#' `datom_get_conn()` / `datom_clone()` emit two expected warnings for the
#' mock / local fixtures used throughout the suite:
#'   * "... has no governance attached ..." (a `store$governance` is supplied
#'     but no governance is actually attached), plus its paired
#'     "credentials supplied will be ignored" note; and
#'   * "Could not resolve ref.json ..." (the mock governance store has no
#'     `ref.json`, so conn-time ref resolution is warn-only).
#'
#' These are incidental to what most connection tests assert (conn fields,
#' roles, endpoints, project names). This helper muffles ONLY those messages;
#' any other warning propagates so genuine regressions stay visible (the
#' suite targets WARN 0). Tests that specifically assert one of these warnings
#' pass a narrower `pattern` so the asserted warning still reaches
#' `expect_warning()`.
#'
#' @param expr Expression that creates a connection.
#' @param pattern Regex of warning messages to muffle.
#' @return The value of `expr`.
muffle_conn_warnings <- function(
    expr,
    pattern = "has no governance attached|credentials supplied will be ignored|Could not resolve ref\\.json") {
  withCallingHandlers(
    expr,
    warning = function(w) {
      if (grepl(pattern, conditionMessage(w))) invokeRestart("muffleWarning")
    }
  )
}

#' One artifact as storage holds it: its current-state document and its history.
#'
#' Only the fields a manifest rebuild copies are populated. The point is that a
#' reconstruction has a real recorded `version` to read rather than a hash it
#' computed for itself, which is the property AC37(e) pins.
#'
#' @param version The recorded version of the current state.
#' @param data_sha Content identity of the current state.
#' @param created_at Timestamp the history entry copies verbatim.
#' @param size_bytes Stored size, aggregated by the summary counters.
#' @param older Extra, older history entries -- each a list with at least
#'   `version` and `data_sha`. Prepend order matches datom's: newest first.
#' @param extra_meta Extra top-level metadata fields (e.g. `original_format`).
#' @return A list with `metadata` and `history`.
mock_stored_artifact <- function(version = strrep("b", 64L),
                                 data_sha = strrep("a", 64L),
                                 created_at = "2026-01-01T00:00:00Z",
                                 size_bytes = 128,
                                 older = list(),
                                 extra_meta = list()) {
  # modifyList, not c(): `extra_meta` has to be able to OVERRIDE a field, and
  # concatenating leaves two entries under one name where the first silently wins.
  metadata <- utils::modifyList(
    list(
      schema_version = 2L,
      data_sha = data_sha,
      hash_algo = "datom-cv1",
      table_type = "derived",
      created_at = created_at,
      size_bytes = size_bytes
    ),
    extra_meta
  )

  history <- c(
    list(list(version = version, data_sha = data_sha, timestamp = created_at)),
    older
  )

  list(metadata = metadata, history = history)
}

#' Mock a store a manifest rebuild can actually read.
#'
#' Mocks the two storage entry points a rebuild uses -- the recursive listing and
#' the JSON read -- so a test can hand a reader a manifest it must reconstruct and
#' still get a correct answer back.
#'
#' The listing returns **full** keys, including the `{prefix}/datom/` portion,
#' because that is what both real backends return. A mock that returned relative
#' keys would let a rebuild that forgot to strip the namespace root pass.
#'
#' @param manifest The document served for `.metadata/manifest.json`.
#' @param artifacts Named list of [mock_stored_artifact()] results.
#' @param prefix The conn prefix the keys are built under.
#' @param .env Frame the mock is scoped to.
#' @return Invisibly `NULL`.
mock_rebuildable_store <- function(manifest,
                                   artifacts = list(),
                                   prefix = "proj",
                                   .env = parent.frame()) {
  root <- paste0(c(prefix, "datom"), collapse = "/")
  keys <- unlist(lapply(names(artifacts), function(nm) {
    paste0(root, "/", nm, "/.metadata/",
           c("metadata.json", "version_history.json"))
  }), use.names = FALSE)
  if (is.null(keys)) keys <- character()

  testthat::local_mocked_bindings(
    .datom_storage_list_objects = function(conn, prefix) keys,
    .datom_storage_read_json = function(conn, s3_key) {
      if (identical(s3_key, ".metadata/manifest.json")) return(manifest)

      parts <- regmatches(
        s3_key,
        regexec("^([^/]+)/\\.metadata/(metadata|version_history)\\.json$", s3_key)
      )[[1]]

      art <- if (length(parts) == 3L) artifacts[[parts[[2]]]] else NULL
      if (is.null(art)) stop("no such object: ", s3_key)

      if (identical(parts[[3]], "metadata")) art$metadata else art$history
    },
    .env = .env
  )

  invisible(NULL)
}

#' Declare the lowest datom version a fixture repo accepts writes from.
#'
#' The writer floor is read from the clone's `.datom/project.yaml` on every
#' write, so a test sets it there, as a repo would, rather than on a connection.
#' Other fields of an existing file are kept.
#'
#' @param repo_dir The clone's root.
#' @param version The value of `min_writer_version`, written as given (a test of
#'   an unusable value passes one).
#' @return Invisibly the path written.
write_writer_floor <- function(repo_dir, version) {
  datom_dir <- fs::path(repo_dir, ".datom")
  fs::dir_create(datom_dir)
  path <- fs::path(datom_dir, "project.yaml")

  existing <- if (fs::file_exists(path)) yaml::read_yaml(path) else list()
  existing["min_writer_version"] <- list(version)

  yaml::write_yaml(existing, path)

  invisible(path)
}

#' Declare a fixture repo a product repo that owns one named set.
#'
#' The gates on a set write read `.datom/project.yaml` directly.
#' `datom_init_repo(mode = "product", set = <name>)` now writes both fields, so
#' this helper is no longer the only route -- it stays because these fixtures build
#' their conn by hand rather than by running init, and because a repo created
#' before that argument existed declares its mode exactly this way.
#'
#' Shared rather than duplicated per test file, unlike the project fixtures: this
#' is a fact about the format of one file, and three files need it.
#'
#' @param repo_dir The clone's root.
#' @param project_name Project name, matching the conn's.
#' @param set_name The one set this repo owns.
#' @return Invisibly the path written.
write_product_config <- function(repo_dir, project_name, set_name) {
  datom_dir <- fs::path(repo_dir, ".datom")
  fs::dir_create(datom_dir)
  path <- fs::path(datom_dir, "project.yaml")

  existing <- if (fs::file_exists(path)) yaml::read_yaml(path) else list()
  existing$project_name <- project_name
  existing$mode <- "product"
  existing$set <- set_name

  yaml::write_yaml(existing, path)

  invisible(path)
}


#' Restore the Real S3 Client Factory Past the Egress Guard
#'
#' `setup.R` replaces `.datom_s3_client()` with a function that aborts, so a
#' test that forgets to mock it cannot send a request. A test that needs a real
#' paws client (to see what paws would send, never to send it) restores the
#' original for its own scope with this helper. `setup.R` keeps the original
#' as `.datom_s3_client_orig` only while the guard is on; with
#' `DATOM_ALLOW_REAL_NETWORK` set the real factory is already in place, so
#' there is nothing to restore and a bare reference would fail with "object not
#' found".
#'
#' Pair it with [local_capture_s3_requests()], so the client is built for real
#' but nothing leaves the machine.
#'
#' @param env Environment whose exit undoes the restore.
#' @return Invisibly `NULL`.
local_real_s3_client_factory <- function(env = parent.frame()) {
  # Looked up from the calling test's frame: setup.R's objects are not on this
  # helper's own search path, so a lookup from here finds nothing and the
  # guard stays on for every call datom makes internally (found in task 7;
  # task 1's tests passed only because they call the factory by name).
  orig <- get0(".datom_s3_client_orig", envir = env, inherits = TRUE)
  if (is.null(orig)) {
    if (!nzchar(Sys.getenv("DATOM_ALLOW_REAL_NETWORK"))) {
      stop("local_real_s3_client_factory(): the saved factory was not found.")
    }
    return(invisible(NULL))
  }
  testthat::local_mocked_bindings(.datom_s3_client = orig, .package = "datom",
                                  .env = env)
  invisible(NULL)
}


#' Capture the Requests paws Would Send, and Send None
#'
#' Replaces paws.common's `issue()`, the last step before paws sends a request:
#' by then the request is built and signed. The stand-in records the request and
#' raises an error, so nothing is sent. A test must first check that a request
#' was captured (`length(cap$requests) > 0`): an error from anything earlier --
#' the egress guard, a change in paws -- is also an error, and a handler in datom
#' may turn it into a warning, so without that check a test could pass having
#' captured nothing.
#'
#' @param env Environment whose exit restores paws.common.
#' @return An environment whose `requests` holds each captured request, in order.
local_capture_s3_requests <- function(env = parent.frame()) {
  testthat::skip_if_not_installed("paws.common")
  cap <- new.env(parent = emptyenv())
  cap$requests <- list()
  testthat::local_mocked_bindings(
    issue = function(http_request) {
      cap$requests[[length(cap$requests) + 1L]] <- http_request
      stop("datom test: request captured and not sent")
    },
    .package = "paws.common",
    .env = env
  )
  cap
}
