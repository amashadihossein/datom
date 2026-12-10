# --- datom_conn S3 class -------------------------------------------------------


#' Create a datom Connection Object
#'
#' Internal constructor for the `datom_conn` S3 class. Two modes:
#' - **Developer**: has `path` to local repo + git access
#' - **Reader**: S3-only access, no local repo
#'
#' The primary fields (`root`, `prefix`, `region`, `client`) refer to
#' the **data store**. Governance store fields are prefixed with `gov_`.
#'
#' The repo's writer floor (`min_writer_version`) is not held here: the write
#' check reads it from the clone's `project.yaml` on every write
#' ([.datom_check_writer_floor()]), so a floor raised in a pull binds the write
#' it arrived in.
#'
#' @param project_name Project name string.
#' @param root Storage root (S3 bucket name or local directory path).
#' @param prefix Storage prefix (can be NULL).
#' @param region AWS region string (data store). Ignored for local backend.
#' @param client A storage client (paws S3 client or NULL for local).
#' @param path Local repo path (NULL for readers).
#' @param role One of `"developer"` or `"reader"`.
#' @param endpoint The data store's S3 endpoint URL, from its store component
#'   ([datom_store_s3()]). NULL for standard AWS S3.
#' @param gov_root Governance storage root (can be NULL for legacy conns).
#' @param gov_prefix Governance prefix (can be NULL).
#' @param gov_region Governance region (can be NULL).
#' @param gov_backend Governance storage backend (`"s3"` or `"local"`), set
#'   from the governance store component. NULL on solo (no-governance) conns.
#'   Independent of `backend` (the data backend): a project may keep data on
#'   one backend and governance on another.
#' @param gov_client Governance storage client (can be NULL).
#' @param gov_endpoint The governance store's S3 endpoint URL, from its own
#'   store component, so data and governance can sit on different services.
#'   NULL for standard AWS S3 or a local governance store.
#' @param gov_local_path Absolute path to the local gov clone (NULL for readers).
#' @param data_repo_url HTTPS URL of the data GitHub repository. Populated at
#'   conn-construction time from the git remote or store. NULL for readers or
#'   when not yet known.
#' @param github_pat GitHub personal access token held in memory only. Sourced
#'   from `store$github_pat` at conn-construction time. Never persisted to disk
#'   and never printed.
#' @param github_api_url GitHub API base URL. Sourced from
#'   `store$github_api_url` at conn-construction time. Defaults to
#'   `"https://api.github.com"` when not set.
#'
#' @return A `datom_conn` object.
#' @keywords internal
new_datom_conn <- function(project_name,
                          root,
                          prefix = NULL,
                          region = "us-east-1",
                          client = NULL,
                          path = NULL,
                          role = c("reader", "developer"),
                          endpoint = NULL,
                          gov_root = NULL,
                          gov_prefix = NULL,
                          gov_region = NULL,
                          gov_backend = NULL,
                          gov_client = NULL,
                          gov_endpoint = NULL,
                          gov_local_path = NULL,
                          backend = "s3",
                          data_repo_url = NULL,
                          github_pat = NULL,
                          github_api_url = NULL,
                          cred_id = NULL,
                          credentials = NULL,
                          gov_cred_id = NULL,
                          gov_credentials = NULL) {
  role <- match.arg(role)
  backend <- match.arg(backend, c("s3", "local"))

  if (!is.character(project_name) || length(project_name) != 1L ||
      is.na(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} must be a single non-empty string.")
  }

  if (!is.character(root) || length(root) != 1L ||
      is.na(root) || !nzchar(root)) {
    cli::cli_abort("{.arg root} must be a single non-empty string.")
  }

  if (!is.null(prefix)) {
    if (!is.character(prefix) || length(prefix) != 1L || is.na(prefix)) {
      cli::cli_abort("{.arg prefix} must be a single string or NULL.")
    }
  }

  # Region required for S3, optional (NULL) for local
  if (backend == "s3") {
    if (!is.character(region) || length(region) != 1L ||
        is.na(region) || !nzchar(region)) {
      cli::cli_abort("{.arg region} must be a single non-empty string.")
    }
  }

  if (!is.null(path)) {
    if (!is.character(path) || length(path) != 1L || is.na(path)) {
      cli::cli_abort("{.arg path} must be a single string or NULL.")
    }
  }

  if (!is.null(gov_local_path)) {
    if (!is.character(gov_local_path) || length(gov_local_path) != 1L ||
        is.na(gov_local_path) || !nzchar(gov_local_path)) {
      cli::cli_abort("{.arg gov_local_path} must be a single non-empty string or NULL.")
    }
  }

  if (role == "developer" && is.null(path)) {
    cli::cli_abort("Developer connections require a {.arg path} to the local repo.")
  }

  structure(
    list(
      project_name  = project_name,
      backend       = backend,
      root          = root,
      prefix        = prefix,
      region        = region,
      client        = client,
      path          = path,
      role          = role,
      endpoint      = endpoint,
      gov_root      = gov_root,
      gov_prefix    = gov_prefix,
      gov_region    = gov_region,
      gov_backend   = gov_backend,
      gov_client    = gov_client,
      gov_endpoint  = gov_endpoint,
      gov_local_path = gov_local_path,
      data_repo_url = data_repo_url,
      github_pat    = github_pat,
      github_api_url = github_api_url,
      cred_id       = cred_id,
      credentials   = credentials,
      gov_cred_id   = gov_cred_id,
      gov_credentials = gov_credentials
    ),
    class = "datom_conn"
  )
}

#' Scope-Selecting Connection Accessor
#'
#' Returns the connection shaped for either the data or governance store.
#' The storage dispatch layer (`.datom_storage_*`) reads `conn$root`,
#' `conn$prefix`, and `conn$client`; this accessor swaps those fields when
#' callers need to operate on the governance store.
#'
#' Single source of truth for "which store am I talking to right now?" --
#' replaces ad-hoc `conn$gov_client` peeking and the prior `.datom_gov_conn()`
#' helper.
#'
#' @param conn A `datom_conn` object.
#' @param scope Either `"data"` (default; returns `conn` unchanged) or
#'   `"gov"` (returns a sub-conn with governance fields swapped in).
#' @return A `datom_conn` object scoped to the requested store.
#' @keywords internal
.datom_conn_for <- function(conn, scope = c("data", "gov")) {
  scope <- match.arg(scope)

  if (scope == "data") return(conn)

  # scope == "gov" -- gov-only callers are responsible for the user-facing
  # "no governance attached" error before reaching here. This accessor is a
  # pure shape transform. The gov sub-conn's backend comes from gov_backend
  # (the governance store's backend), which is independent of conn$backend
  # (the data backend) -- a project may keep data and gov on different backends.
  structure(
    list(
      project_name = conn$project_name,
      backend      = conn$gov_backend,
      root         = conn$gov_root,
      prefix       = conn$gov_prefix,
      region       = conn$gov_region,
      client       = conn$gov_client,
      path         = conn$path,
      role         = conn$role,
      endpoint     = conn$gov_endpoint,
      cred_id      = conn$gov_cred_id,
      credentials  = conn$gov_credentials
    ),
    class = "datom_conn"
  )
}

#' Require Governance Attached on a Connection
#'
#' Guard helper used by gov-only commands (e.g. `datom_projects`) to fail with
#' a single uniform message when called on a no-governance connection.
#'
#' @param conn A `datom_conn` object.
#' @param what Character. The user-facing name of the calling function
#'   (e.g. `"datom_projects()"`), used in the error message.
#' @return Invisible `TRUE` when gov is attached. Aborts otherwise.
#' @keywords internal
.datom_require_gov <- function(conn, what) {
  if (!is.null(conn$gov_root)) return(invisible(TRUE))

  cli::cli_abort(c(
    "{what} requires governance, but this project has no governance attached.",
    "i" = "Governance is attached with {.fn gov_attach} from the datomanager package, which is planned and not yet released."
  ))
}

#' Check if Object is a datom Connection
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @keywords internal
is_datom_conn <- function(x) {
  inherits(x, "datom_conn")
}

#' Print a datom Connection
#'
#' Displays a clean summary without exposing credentials or the S3 client.
#'
#' @param x A `datom_conn` object.
#' @param ... Ignored.
#' @return Invisible `x`.
#' @export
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
#'   print(conn)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
print.datom_conn <- function(x, ...) {
  cli::cli_h3("datom connection")
  cli::cli_ul()
  cli::cli_li("Project: {.val {x$project_name}}")
  cli::cli_li("Backend: {.val {x$backend}}")
  cli::cli_li("Role: {.val {x$role}}")
  cli::cli_li("Data root: {.val {x$root}}")

  if (!is.null(x$prefix)) {
    cli::cli_li("Data prefix: {.val {x$prefix}}")
  }

  if (!is.null(x$region) && x$backend != "local") {
    cli::cli_li("Data region: {.val {x$region}}")
  }

  if (!is.null(x$gov_root)) {
    cli::cli_li("Gov root: {.val {x$gov_root}}")
    if (!is.null(x$gov_prefix)) {
      cli::cli_li("Gov prefix: {.val {x$gov_prefix}}")
    }
    if (!is.null(x$gov_region) && !identical(x$gov_region, x$region)) {
      cli::cli_li("Gov region: {.val {x$gov_region}}")
    }
    if (!is.null(x$gov_endpoint) && !identical(x$gov_endpoint, x$endpoint)) {
      cli::cli_li("Gov endpoint: {.val {x$gov_endpoint}}")
    }
  } else {
    cli::cli_li("Governance: not attached")
  }

  if (!is.null(x$endpoint)) {
    cli::cli_li("Endpoint: {.val {x$endpoint}}")
  }
  fn_parts <- c(data = !is.null(x$cred_id), governance = !is.null(x$gov_cred_id))
  if (any(fn_parts)) {
    parts <- names(fn_parts)[fn_parts]
    cli::cli_li("Credentials ({paste(parts, collapse = ' and ')}): from a function")
  }
  if (!is.null(x$path)) {
    cli::cli_li("Path: {.path {normalizePath(x$path, mustWork = FALSE)}}")
  }

  if (!is.null(x$data_repo_url)) {
    cli::cli_li("Data repo: {.url {x$data_repo_url}}")
  }

  cli::cli_end()
  invisible(x)
}
