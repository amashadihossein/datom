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


# --- Exported connection functions --------------------------------------------

#' Create a New datom Project
#'
#' Run once to start a new [project][datom-package]. It creates the project
#' folder (including an `input_files/` folder for files you want to bring in),
#' sets up git, pushes a first commit to the project's git repo -- creating it
#' if `create_repo = TRUE` -- and records the new, empty project in storage.
#' The store must be a writer store: one with a repo address or a GitHub token
#' (see [datom_store()]). To join a project that already exists, use
#' [datom_clone()] instead.
#'
#' The git repo can be on GitHub (an `https://` address and a token) or in a
#' folder (a local or network path, no token). A folder address must hold an
#' empty bare git repo, or be a new or empty folder with `create_repo = TRUE`;
#' anything else stops before a single file is written. Its parent folder must
#' already exist.
#'
#' Initializes the **data repository only**. The project is left as a solo
#' project: `project.yaml` is the location authority, no `governance.json` /
#' `dispatch.json` / `ref.json` is written, and `project.yaml` omits the
#' `storage.governance` and `repos.governance` blocks. A governance store
#' component on `store`, if present, is ignored here. Governance is attached
#' later via the governance layer (`gov_attach()`).
#'
#' @section If it stops partway:
#' If `datom_init_repo()` stops before its first push, for example at the commit
#' or on a dropped connection at the push, it removes what it created, and the
#' same call run again starts afresh. If it stops after the push, while
#' connecting to storage or recording the project there, the git repo is kept
#' and the message says how to finish: connect with
#' `conn <- datom_get_conn(path, store)`, using the same store, then run
#' `datom_validate(conn, fix = TRUE)`. Running `datom_init_repo()` again in a
#' folder that already holds a project refuses before touching the git repo or
#' storage, and names both that repair and, labelled as abandoning the project,
#' how to start over.
#'
#' The new repo accepts writes only from datom 0.3.0 or later (its
#' `min_writer_version`); see "Which datom may write to a repo" in
#' [datom_write()].
#'
#' @param path Path to the project folder. Defaults to current directory.
#' @param project_name Project name, used for S3 namespace and git repo.
#' @param store A `datom_store` object (from `datom_store()`). Must have role
#'   `"developer"`: a `data_repo_url`, or a `github_pat` to create a GitHub
#'   repo.
#' @param create_repo If `TRUE`, create the repo. With a folder
#'   `data_repo_url`, creates an empty bare git repo there (reusing one that is
#'   already empty). With no `data_repo_url`, creates a GitHub repo via the API,
#'   using the store's token. Refused with an `https://` `data_repo_url`.
#' @param repo_name GitHub repo name when `create_repo = TRUE`. Defaults to
#'   `project_name`. Useful when the project name (e.g., `"STUDY_001"`) isn't
#'   a good GitHub repo name. Refused with a folder address, whose path
#'   already names the repo.
#' @param max_file_size_gb Maximum file size limit in GB. Default 1000 (1TB).
#' @param git_ignore Character vector of patterns to add to .gitignore.
#' @param mode Project mode, or `NULL` (the default) for an ordinary data repo
#'   that onboards source files. The only other accepted value is `"product"`,
#'   which declares a repo that **builds** its artifacts instead: it holds one
#'   set, writes derived tables, and refuses the file-import path. Absent is not
#'   a missing value here -- it *is* "ordinary data repo", which is why nothing
#'   is written to `project.yaml` unless you ask for a product.
#' @param set Name of the set a `mode = "product"` repo owns. Required with
#'   `mode = "product"` and refused without it: one repo holds one set, and a
#'   product repo that names none passes the mode check and then fails every set
#'   write, which is a repo that looks initialised and is not.
#' @param .force If `TRUE`, skip the storage namespace safety check. Use only for
#'   intentional takeover of an existing namespace. Default `FALSE`. Two cases it
#'   does not cover, both refusals that stand:
#'   * a namespace that cannot be **reached**, because the manifest upload later in
#'     this function needs the same storage, so skipping the check buys nothing;
#'   * a `mode = "product"` repo, whose namespace check has no override at all --
#'     passing `.force` there is an error rather than a no-op, since a dropped
#'     override leaves you believing you took a namespace over when you did not.
#'
#' @return Invisible TRUE on success.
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
#'
#'   datom_init_repo(
#'     path = file.path(tmp, "repo"),
#'     project_name = "example_project",
#'     store = store
#'   )
#'   print(list.files(file.path(tmp, "repo"), all.files = TRUE, no.. = TRUE))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_init_repo <- function(path = ".",
                           project_name,
                           store,
                           create_repo = FALSE,
                           repo_name = project_name,
                           max_file_size_gb = 1000,
                           mode = NULL,
                           set = NULL,
                           git_ignore = c(
                             ".Rprofile", ".Renviron", ".Rhistory",
                             ".Rapp.history", ".Rproj.user/",
                             ".DS_Store", "*.csv", "*.tsv",
                             "*.rds", "*.txt", "*.parquet",
                             "*.sas7bdat", ".RData", ".RDataTmp",
                             "*.html", "*.png", "*.pdf",
                             ".vscode/", "rsconnect/"
                           ),
                           .force = FALSE) {
  .datom_check_git2r()

  # --- Input validation -------------------------------------------------------
  .datom_validate_name(project_name)

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (store$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_init_repo} requires a developer store.",
      "i" = "Give {.fn datom_store} a {.arg data_repo_url}: a folder needs no token, an {.code https://} address needs {.arg github_pat}.",
      "i" = "Or give it only {.arg github_pat} and set {.code create_repo = TRUE} to create a GitHub repo."
    ))
  }

  if (!is.numeric(max_file_size_gb) || length(max_file_size_gb) != 1L ||
      is.na(max_file_size_gb) || max_file_size_gb <= 0) {
    cli::cli_abort("{.arg max_file_size_gb} must be a positive number.")
  }

  # --- Project mode ------------------------------------------------------------
  # Validated together, because each is meaningless without the other: a product
  # repo naming no set passes the set-write mode check and then fails its name
  # check on every write, and a set name with no mode is a declaration nothing
  # reads. Both fail here, at the call that could have got it right, rather than
  # at a write days later.
  if (!is.null(mode)) {
    if (!.datom_is_text_scalar(mode) || !identical(mode, "product")) {
      cli::cli_abort(c(
        "{.arg mode} must be {.val product}, or {.code NULL} for an ordinary \\
         data repo.",
        "x" = "Got: {.val {mode}}",
        "i" = "A product repo builds its artifacts and holds one set; an \\
               ordinary repo onboards source files."
      ))
    }
    if (!.datom_is_text_scalar(set)) {
      cli::cli_abort(c(
        "A {.val product} repo must name the set it owns.",
        "i" = "Pass {.arg set} as well: one repo holds one set, and the \\
               declaration is what says which.",
        "i" = "Without it, {.fn datom_write_set} refuses every write into this \\
               repo."
      ))
    }
    # The same validator the set-write gate runs, so the two cannot disagree
    # about what a legal name is.
    .datom_validate_name(set)

    # Refused rather than ignored. A product repo's namespace check has no
    # opt-out, so honouring this flag is impossible and dropping it silently
    # leaves the caller believing they overrode something -- they asked for a
    # takeover, did not get one, and were never told. Same rule as refusing a
    # version or labels supplied beside a member record that already carries
    # them: ignoring an argument reports success for an action nobody requested.
    if (isTRUE(.force)) {
      cli::cli_abort(c(
        "{.code .force = TRUE} does not apply to a {.val product} repo.",
        "x" = "Its namespace check has no override, so nothing would be forced.",
        "i" = "A whole namespace is what teardown and prefix-delete operate on, \\
               so a product sharing one with the study it was built from means \\
               deleting the product can delete the raw data.",
        "i" = "Drop {.arg .force}, and give this repo its own {.arg prefix} or \\
               location."
      ))
    }
  } else if (!is.null(set)) {
    cli::cli_abort(c(
      "{.arg set} was given without {.code mode = \"product\"}.",
      "i" = "Only a product repo owns a set. Pass both, or neither.",
      "i" = "A set name alone declares nothing: no code reads it."
    ))
  }

  # --- A folder already initialised --------------------------------------------
  # Before anything touches the remote or storage, so every re-run in such a
  # folder meets this one refusal, whatever the remote: later, a folder remote
  # refuses as "already has content" and `create_repo = TRUE` would first create
  # a GitHub repo and leave it empty. The refusal cannot tell whether an earlier
  # run stopped after its push, so it gives both ways out.
  path <- fs::path_abs(path)
  .datom_check_init_folder_free(path)

  # --- Resolve data_repo_url -------------------------------------------------
  remote_url <- store$data_repo_url
  is_folder_remote <- !is.null(remote_url) &&
    .datom_git_address_kind(remote_url) == "folder"

  # A folder address is checked in full here, before the namespace check and
  # before any local file, so a refusal leaves nothing behind. The bare repo
  # itself is created only just before the first push (see below).
  folder_remote <- NULL
  if (is_folder_remote) {
    if (!missing(repo_name)) {
      cli::cli_abort(c(
        "{.arg repo_name} does not apply to a folder address.",
        "i" = "The folder path {.path {remote_url}} already names the repo."
      ))
    }
    folder_remote <- .datom_init_folder_remote(remote_url, create = isTRUE(create_repo))
    remote_url <- folder_remote$url
  }

  if (isTRUE(create_repo) && !is.null(remote_url) && !is_folder_remote) {
    cli::cli_abort(c(
      "{.arg create_repo} and a web {.arg data_repo_url} are mutually exclusive.",
      "i" = "Either set {.code create_repo = TRUE} to create a GitHub repo, or provide {.arg data_repo_url} on the store, not both.",
      "i" = "With a folder address, {.code create_repo = TRUE} creates a bare git repo there."
    ))
  }

  if (isTRUE(create_repo) && !is_folder_remote) {
    remote_url <- .datom_create_github_repo(
      repo_name = repo_name,
      pat = store$github_pat,
      org = store$github_org,
      api_url = store$github_api_url
    )
  }

  if (is.null(remote_url)) {
    cli::cli_abort(c(
      "No remote URL available.",
      "i" = "Either provide {.arg data_repo_url} on the store or set {.code create_repo = TRUE}."
    ))
  }

  # State flags + safe-delete helper used by the data-file rollback on.exit
  # below. datom_init_repo initializes the data repo only -- no gov clone is
  # created or touched here (governance attaches later via the governance layer).
  .git_pushed <- FALSE
  .init_success <- FALSE
  .bare_created <- FALSE
  .bare_dir_created <- FALSE
  .safe_delete <- function(p, is_dir = TRUE) {
    tryCatch(
      if (is_dir) fs::dir_delete(p) else fs::file_delete(p),
      error = function(e) NULL
    )
  }

  # --- S3 namespace safety check for data store ------------------------------
  # Use data component for storage operations (where manifest lives)
  data_backend <- .datom_store_backend(store$data)
  data_root <- .datom_store_root(store$data)
  data_prefix <- store$data$prefix
  data_region <- .datom_store_region(store$data)

  # A product repo is checked on EVERY backend and cannot opt out, which is two
  # widenings of the same condition rather than one:
  #
  #   * the backend test -- the check reaches storage through the dispatch layer
  #     and works unchanged on a local store, so restricting it to s3 left local
  #     product repos with no check at all, which is the backend most product
  #     fixtures use.
  #   * `.force` -- the documented takeover override. For a product repo the
  #     override is what the guard exists to stop: teardown and prefix-delete
  #     operate on a whole namespace, so a product sharing a prefix with its
  #     source study means deleting the product can delete the raw data. An
  #     ordinary repo keeps the override, because the blast radius argument is
  #     about a product sitting on top of data it did not produce.
  #
  # Deliberately NOT widened for ordinary repos: they keep both the s3-only scope
  # and the override exactly as they had them. The local gap for an ordinary repo
  # is recorded rather than closed here -- closing it is a behaviour change for
  # every local repo, which is its own decision and not this task's.
  is_product_init <- identical(mode %||% "", "product")
  check_namespace <- if (is_product_init) TRUE else {
    data_backend == "s3" && !isTRUE(.force)
  }

  if (check_namespace) {
    # One builder for both backends, rather than an S3 client spelled out here:
    # the check reaches storage through the dispatch layer, so a local store needs
    # a conn with no client at all, and this is the function that already knows
    # which shape to make. It is the same one init uses for the real data conn.
    #
    # Only the CONSTRUCTION is tolerated, and only because it can fail before any
    # storage call is attempted -- a malformed credential shape, say. An
    # unreachable store is a refusal, not a warning: see
    # .datom_check_namespace_free(). That never yielded a working offline init
    # anyway, because the manifest upload below needs the same storage.
    #
    # The check itself runs OUTSIDE any handler, deliberately. This used to wrap
    # the whole sequence and re-raise the refusal by matching its message text,
    # which meant rewording that message would have silently turned a refusal into
    # a warning, and any other abort raised inside the check was swallowed with
    # nothing failing to say so.
    check_conn <- tryCatch(
      .datom_build_init_conn(
        project_name, store$data, path = NULL, role = "reader"
      ),
      error = function(e) {
        cli::cli_alert_warning(
          "Could not build a connection to check the namespace: {conditionMessage(e)}"
        )
        NULL
      }
    )

    # The override bullet in that refusal is the caller's policy to declare, not
    # the checker's to assume: a product repo has no opt-out, so advising one
    # would send exactly those users to a flag that changes nothing.
    if (!is.null(check_conn)) {
      .datom_check_namespace_free(check_conn, overridable = !is_product_init)
    }
  }

  # --- Create directory structure ---------------------------------------------
  datom_dir   <- fs::path(path, ".datom")
  input_dir  <- fs::path(path, "input_files")
  gitignore  <- fs::path(path, ".gitignore")
  readme_file <- fs::path(path, "README.md")
  git_dir    <- fs::path(path, ".git")

  path_existed   <- fs::dir_exists(path)
  datom_existed   <- fs::dir_exists(datom_dir)
  input_existed  <- fs::dir_exists(input_dir)
  gi_existed     <- fs::file_exists(gitignore)
  readme_existed <- fs::file_exists(readme_file)
  git_existed    <- fs::dir_exists(git_dir)

  on.exit({
    if (!.init_success && !.git_pushed) {
      if (!datom_existed  && fs::dir_exists(datom_dir))   .safe_delete(datom_dir)
      if (!input_existed && fs::dir_exists(input_dir))   .safe_delete(input_dir)
      if (!gi_existed    && fs::file_exists(gitignore))  .safe_delete(gitignore, is_dir = FALSE)
      if (!readme_existed && fs::file_exists(readme_file)) .safe_delete(readme_file, is_dir = FALSE)
      if (!git_existed   && fs::dir_exists(git_dir))     .safe_delete(git_dir)
      if (!path_existed && fs::dir_exists(path) &&
          length(fs::dir_ls(path, all = TRUE)) == 0L) {
        .safe_delete(path)
      }
      # Undo the bare repo this call created, unless someone else has pushed
      # to it meanwhile (see .datom_undo_folder_remote()).
      if (.bare_dir_created || .bare_created) {
        tryCatch(.datom_undo_folder_remote(folder_remote), error = function(e) NULL)
      }
    }
  }, add = TRUE)

  fs::dir_create(datom_dir)
  fs::dir_create(input_dir)

  # --- Create project.yaml (two-component structure) --------------------------
  # When governance is absent (gov-on-demand: not yet attached), omit
  # storage.governance and repos.governance entirely. The resolver and
  # downstream readers detect a no-gov project by is.null(cfg$storage$governance).
  has_gov <- !is.null(store$governance)

  # The one builder of a location record (R3.9), so project.yaml, ref.json and
  # the store compare equal for the same store.
  storage_block <- list()
  storage_block$data <- .datom_location_record(store$data)
  storage_block$max_file_size_gb <- max_file_size_gb

  repos_block <- list(data = list(remote_url = remote_url))

  project_config <- list(
    project_name = project_name,
    project_description = "",
    created_at = format(Sys.Date(), "%Y-%m-%d"),
    datom_version = as.character(utils::packageVersion("datom")),
    # The config's own format, not the repo-wide schema version: this file is
    # hand-edited after init, so its shape moves on its own clock. Stamped from
    # the moment the repo is created, so a repo that later raises
    # `min_writer_version` or declares `mode: product` has already said which
    # shape those fields are in. `datom_version` beside it is provenance and is
    # never gated on -- it moves on every harmless upgrade.
    schema_version = .datom_project_schema,
    # The writer floor from the first commit (R3.8): every repo this release
    # makes refuses writers older than .datom_min_writer_version.
    min_writer_version = .datom_min_writer_version,
    storage = storage_block,
    repos = repos_block,
    sync = list(
      continue_on_error = TRUE,
      parallel_uploads = 4L
    ),
    renv = FALSE
  )

  # Added here rather than as `mode = mode` inside the list() above, and the
  # difference is real: in a list() CONSTRUCTOR a NULL is a present element, which
  # yaml writes as `mode: ~` -- a declared empty value rather than an absent key.
  # Assignment is the opposite; `$<-` with NULL removes. So the `if` is not what
  # protects this (assignment alone would do), the PLACEMENT is, and the tests are
  # what would catch either spelling drifting back into the constructor. Probed:
  # moving these two into the list() above reddens two tests, while dropping the
  # `if` from this form reddens none.
  #
  # Absent already MEANS "ordinary data repo" to everything that reads this file,
  # so there is no `mode: standard` line to write for that state -- nothing would
  # consult it. The cost is that the key-set tripwire only sees keys written on
  # every init, which is why it has a second case that inits a product repo.
  if (!is.null(mode)) {
    project_config$mode <- mode
    project_config$set <- set
  }

  yaml::write_yaml(project_config, fs::path(path, ".datom", "project.yaml"))

  # --- Create manifest.json (data repo only) ----------------------------------
  # Built from the shared skeleton so the schema version is declared in one
  # place rather than spelled out again here: a repo declares its format from
  # the moment it is created, before it holds a single artifact.
  manifest <- .datom_manifest_skeleton(project_name)
  manifest$updated_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ")
  manifest$summary <- list(
    total_tables = 0L,
    total_size_bytes = 0L,
    total_versions = 0L,
    total_sets = 0L
  )

  jsonlite::write_json(manifest, fs::path(path, ".datom", "manifest.json"),
                       auto_unbox = TRUE, pretty = TRUE)

  # --- Create .gitignore ------------------------------------------------------
  # Always include input_files/ to keep data out of git
  ignore_lines <- unique(c(git_ignore, "input_files/"))
  writeLines(ignore_lines, fs::path(path, ".gitignore"))

  # --- Generate README.md -----------------------------------------------------
  readme_content <- .datom_render_readme(
    project_name = project_name,
    backend      = data_backend,
    root         = data_root,
    prefix       = data_prefix,
    region       = data_region,
    remote_url   = remote_url,
    gov          = store$governance,
    data         = store$data
  )

  writeLines(readme_content, fs::path(path, "README.md"))

  # --- Git init, remote, commit, push -----------------------------------------
  repo <- git2r::init(path)

  # The repo's own git config datom needs for fetch and push. No identity is
  # written: commits work it out at commit time, so a global one is honoured.
  .datom_git_ensure_local_config(repo)

  if (isTRUE(folder_remote$create)) {
    fs::dir_create(folder_remote$path)
    .bare_dir_created <- TRUE
    git2r::init(folder_remote$path, bare = TRUE)
    .bare_created <- TRUE
    cli::cli_alert_success("Created bare git repo {.path {folder_remote$path}}.")
  }

  git2r::remote_add(repo, name = "origin", url = remote_url)

  # Stage data-repo files only (dispatch.json and ref.json live in gov repo).
  # Through the same commit path as every write, so the init commit gets the
  # same explicit signature.
  staged_files <- c(
    ".datom/project.yaml",
    ".datom/manifest.json",
    ".gitignore",
    "README.md"
  )
  .datom_git_commit(path, staged_files, "Initialize datom repository")

  # Push initial commit (remote is brand-new/empty -- skip pre-push pull)
  .datom_git_push(path, pat = store$github_pat, pull_first = FALSE)
  .git_pushed <- TRUE

  # From this point on, the data git remote has been advertised. Failures
  # below are reported but do NOT roll back local files (user has work to
  # recover) -- they abort with a clear recovery hint.

  # --- Mirror manifest to data storage ----------------------------------------
  # Manifest is part of the data-side contract -- readers need it to clone.
  # Building the storage connection is inside the same handler: it can fail too
  # (a malformed credential), and after the push either failure leaves the same
  # state. That state is not rolled back: the remote may be a GitHub repo, which
  # datom cannot reliably delete, or one the caller supplied. A re-run of this
  # call refuses, since the folder is initialised, so the stop names the repair,
  # spelled for someone who has no connection yet; it uploads the manifest.
  tryCatch({
    data_conn <- .datom_build_init_conn(
      project_name, store$data, path, "developer",
      gov_store = NULL,
      gov_local_path = NULL,
      data_repo_url = remote_url,
      github_pat    = store$github_pat,
      github_api_url = store$github_api_url
    )
    .datom_storage_write_json(data_conn, ".metadata/manifest.json", manifest)
  }, error = function(e) {
    .datom_pass_credentials(e)
    msg <- conditionMessage(e)
    connect_cmd <- .datom_init_connect_cmd(path)
    cli::cli_abort(
      c(
        "Pushed the data repo to the git remote, but could not upload its \\
         manifest to data storage.",
        "x" = "{msg}",
        "i" = "The local clone at {.path {path}} is intact, and the git remote \\
               has its first commit.",
        "i" = "Once the cause is fixed (credentials, connectivity), connect \\
               with {.code {connect_cmd}}, giving it the same store you passed \\
               to {.fn datom_init_repo}, and run \\
               {.code datom_validate(conn, fix = TRUE)} to upload the manifest.",
        "i" = "Running {.fn datom_init_repo} again refuses: the folder is \\
               already initialised."
      ),
      class = "datom_init_manifest_failed",
      call = NULL
    )
  })

  .init_success <- TRUE

  cli::cli_alert_success(
    "Initialized datom repository {.val {project_name}} at {.path {path}}"
  )

  invisible(TRUE)
}


#' Refuse to Initialise a Folder That Already Holds a datom Repository
#'
#' [datom_init_repo()] runs this before anything touches the remote or storage,
#' so every re-run in such a folder meets this refusal, whatever the remote.
#' It cannot tell whether an earlier run stopped after its push (the git remote
#' has the repo, storage lacks the manifest) or finished, so it names both ways
#' out: the repair, which finishes the first case, and starting over, which
#' needs the git remote's repository deleted too. The second is labelled as
#' abandoning the project: the same refusal meets a re-run in a healthy,
#' published project, where following it discards the history.
#'
#' @param path The folder, as an absolute path.
#' @return Invisibly `NULL` when the folder holds no `.datom/project.yaml`;
#'   otherwise does not return.
#' @keywords internal
.datom_check_init_folder_free <- function(path) {
  if (!fs::file_exists(fs::path(path, ".datom", "project.yaml"))) {
    return(invisible(NULL))
  }
  connect_cmd <- .datom_init_connect_cmd(path)
  cli::cli_abort(
    c(
      "A datom repository already exists at {.path {path}}.",
      "i" = "If an earlier {.fn datom_init_repo} here stopped after its push, \\
             connect with {.code {connect_cmd}}, giving it the same store you \\
             passed to {.fn datom_init_repo}, and run \\
             {.code datom_validate(conn, fix = TRUE)} instead: it uploads the \\
             manifest.",
      "i" = "To abandon this project and start over, which loses its history: \\
             delete this folder's {.file .datom} and {.file .git} and the git \\
             remote's repository, then re-run."
    ),
    class = "datom_init_folder_taken"
  )
}


#' The Connect Command a Stop of datom_init_repo() Names
#'
#' @param path The folder, as an absolute path.
#' @return One string, `conn <- datom_get_conn("<path>", store)`. Built here
#'   rather than inside `{.code}`, which would quote the path a second time.
#' @keywords internal
.datom_init_connect_cmd <- function(path) {
  paste0("conn <- datom_get_conn(\"", path, "\", store)")
}


#' Clone a datom Repository
#'
#' Clones a remote datom repository and returns a connection. This is the
#' recommended way for teammates to join an existing datom project -- it wraps
#' `git2r::clone()` and immediately returns a ready-to-use `datom_conn`.
#'
#' When `store$gov_repo_url` is set the governance repo is also cloned (or
#' verified if it already exists locally). An existing clone with uncommitted
#' changes causes an error to avoid surprising state.
#'
#' @param path Local path to clone into.
#' @param store A `datom_store` object (from `datom_store()`). Must have
#'   `data_repo_url` set (with `github_pat` if it is an `https://` address).
#' @param ... Additional arguments passed to [git2r::clone()].
#'
#' @return A `datom_conn` object (developer role).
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
#'
#'   # A teammate joins the project from the remote alone.
#'   conn <- datom_clone(path = file.path(tmp, "teammate"), store = store)
#'   print(datom_list(conn))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
#' @export
datom_clone <- function(path, store, ...) {
  .datom_check_git2r()

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (store$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_clone} requires a developer store.",
      "i" = "Give {.fn datom_store} the project's {.arg data_repo_url}: a folder needs no token, an {.code https://} address needs {.arg github_pat}."
    ))
  }

  remote_url <- store$data_repo_url
  if (is.null(remote_url) || !nzchar(remote_url)) {
    cli::cli_abort(c(
      "{.arg store} must have a {.field data_repo_url} for cloning.",
      "i" = "Provide {.arg data_repo_url} when creating the store."
    ))
  }

  if (!is.character(path) || length(path) != 1L ||
      is.na(path) || !nzchar(path)) {
    cli::cli_abort("{.arg path} must be a single non-empty string.")
  }

  path <- fs::path_abs(path)

  if (fs::dir_exists(path) && length(fs::dir_ls(path, all = TRUE)) > 0L) {
    cli::cli_abort(c(
      "Target directory {.path {path}} already exists and is not empty.",
      "i" = "Use an empty or non-existent directory."
    ))
  }

  # A folder address is given to git as a plain absolute path, as in
  # datom_init_repo(): git cannot use `file://C:\...` and does not expand `~`.
  if (.datom_git_address_kind(remote_url) == "folder") {
    remote_url <- .datom_folder_remote_path(remote_url)
  }

  # Clone with git credentials (PAT from store; no env-var fallback)
  cred <- .datom_git_credentials(remote_url, pat = store$github_pat)

  tryCatch(
    git2r::clone(url = remote_url, local_path = path, credentials = cred, ...),
    error = function(e) {
      cli::cli_abort(c(
        "Failed to clone {.url {remote_url}}.",
        "x" = conditionMessage(e)
      ))
    }
  )

  # Verify this is actually a datom repo
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort(c(
      "Cloned repository is not a datom repository.",
      "i" = "No {.file .datom/project.yaml} found at {.path {path}}.",
      "i" = "Use {.fn datom_init_repo} to initialize a new datom project."
    ))
  }

  # The repo's own git config datom needs for fetch and push. No identity is
  # written: commits work it out at commit time, so a global one is honoured.
  .datom_git_ensure_local_config(git2r::repository(as.character(path)))

  # --- Clone or verify gov repo when gov_repo_url is set ---------------------
  if (!is.null(store$gov_repo_url) && nzchar(store$gov_repo_url)) {
    gov_local_path <- .datom_resolve_or_default_gov_path(store, path)

    # Refuse if the existing gov clone has uncommitted changes
    if (.datom_gov_clone_exists(as.character(gov_local_path))) {
      gov_repo  <- git2r::repository(as.character(gov_local_path))
      gov_status <- git2r::status(gov_repo,
                                   staged   = TRUE,
                                   unstaged = TRUE,
                                   untracked = FALSE)
      if (length(unlist(gov_status)) > 0L) {
        cli::cli_abort(c(
          "Gov clone at {.path {gov_local_path}} has uncommitted changes.",
          "i" = "Commit or stash before cloning."
        ))
      }
    }

    .datom_gov_clone_init(store$gov_repo_url, as.character(gov_local_path),
                          pat = store$github_pat)
  }

  conn <- datom_get_conn(path = path, store = store)

  cli::cli_alert_success(
    "Cloned {.val {conn$project_name}} to {.path {path}}"
  )

  conn
}


#' Get a Pointer to a datom Project
#'
#' Returns a pointer to the project, called a [connection][datom-package]
#' (`conn`): a record of which project you are working on, where its data is
#' kept, and whether you can write. Almost every other datom function takes it
#' as its first argument. Nothing stays open; it only checks once that the
#' storage (and, for a developer, the git repository) can be reached.
#' Developers pass `path` (their local copy) and `store`; readers, who have no
#' local copy, pass `store` and `project_name`.
#'
#' **Developer** (local repo + store): provide `path` and `store`. Reads
#' project identity from `.datom/project.yaml`; uses store for credentials and
#' S3 config. Cross-checks bucket/prefix between yaml and store. When git finds
#' no complete identity to commit with, a note says so (once per R session),
#' before anything is committed; no git config is changed.
#'
#' **Reader** (no local repo): provide `store` and `project_name`. Store
#' provides everything.
#'
#' @param path Path to datom repository. If provided, reads config from
#'   `.datom/project.yaml`.
#' @param store A `datom_store` object. Required for all connections.
#'   The data component provides bucket, prefix, region, and credentials.
#' @param project_name Project name. Required for readers (no local repo).
#'   Ignored when `path` is provided (read from yaml).
#'
#' @section The server address:
#' The address of an S3-compatible service is given to the store, as
#' `datom_store_s3(endpoint = )`, not to this function; see [datom_store_s3()].
#' When governance gives the data's location, the region it names is checked
#' here as the store's is when it is built: a region with no standard AWS
#' address, or `AWS_ENDPOINT_URL*` set with no endpoint, stops the connection.
#'
#' When the location comes from governance's `ref.json` and is not standard AWS
#' S3 (an `endpoint`, or a local folder), connecting says so. Readers have no
#' second record to check it against, so keep write access to the governance
#' store tight, with versioning and an audit log on it. A developer whose
#' `.datom/project.yaml` names a different location than `ref.json`, even after
#' the pull, is warned and connected; every write then stops until they agree
#' (see [datom_repo_set_data_store()]).
#'
#' A reader on datom before 0.3.0 ignores an `endpoint` that `ref.json` records
#' and goes to standard AWS. After governance moves data to another service
#' that kept the bucket name, such a reader can read the old copy, until its
#' sunset, with only the "Data was migrated" warning. Upgrade readers before
#' such a move.
#'
#' @return A `datom_conn` object.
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
#'
#'   # Developer: local repo plus store.
#'   conn <- datom_get_conn(path = file.path(tmp, "repo"), store = store)
#'   print(conn)
#'
#'   # Reader: store plus project name, no local repo.
#'   reader_store <- datom_store(data = datom_store_local(file.path(tmp, "storage")))
#'   print(datom_get_conn(store = reader_store, project_name = "example_project"))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_get_conn <- function(path = NULL,
                          store = NULL,
                          project_name = NULL) {

  if (is.null(store)) {
    cli::cli_abort(c(
      "{.arg store} is required.",
      "i" = "Create one with {.code datom_store(governance = datom_store_s3(...), data = datom_store_s3(...))}."
    ))
  }

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (is.null(path)) {
    return(.datom_get_conn_reader(store, project_name))
  }

  conn <- .datom_get_conn_developer(path, store)

  # A writer with no git identity would otherwise learn so at the first
  # commit, which then carries the placeholder for good. Read only: removing
  # an old placeholder from the repo's config waits for that commit. The
  # result is dropped (the once-per-session note is the point), and nothing
  # here may stop a connection.
  if (identical(conn$role, "developer")) {
    tryCatch(
      .datom_git_signature(git2r::repository(as.character(path)), cleanup = FALSE),
      error = function(e) NULL
    )
  }

  conn
}


# --- Internal connection builders ---------------------------------------------

#' Build a datom_conn from Store Components
#'
#' Backend-aware helper that creates the appropriate client (S3 client or NULL)
#' and assembles a `datom_conn`. Used by `datom_init_repo()`,
#' `.datom_get_conn_developer()`, and `.datom_get_conn_reader()`.
#'
#' @param project_name Project name string.
#' @param data_store A store component (datom_store_s3 or datom_store_local).
#' @param path Local repo path (NULL for readers).
#' @param role One of "developer" or "reader".
#' @param gov_store A store component for governance (can be NULL). Each
#'   component's endpoint is its own (`data_store$endpoint`,
#'   `gov_store$endpoint`), so data and governance can sit on different
#'   services; a local component has none.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_build_init_conn <- function(project_name, data_store, path, role,
                                   gov_store = NULL,
                                   gov_local_path = NULL,
                                   data_repo_url = NULL,
                                   github_pat = NULL,
                                   github_api_url = NULL) {
  backend <- .datom_store_backend(data_store)
  data_root <- .datom_store_root(data_store)
  data_prefix <- data_store$prefix
  data_region <- .datom_store_region(data_store) %||% "us-east-1"
  endpoint <- if (backend == "s3") data_store$endpoint else NULL

  # A keys-form S3 component gets its client now; a function-form one carries
  # its id and function instead, and a client is built for each request.
  client <- if (backend == "s3" && is.null(data_store$cred_id)) {
    .datom_s3_client(
      data_store$access_key, data_store$secret_key,
      region = data_region, endpoint = endpoint,
      session_token = data_store$session_token
    )
  }

  # Governance store
  gov_root <- NULL
  gov_prefix <- NULL
  gov_region <- NULL
  gov_backend <- NULL
  gov_client <- NULL
  gov_endpoint <- NULL

  if (!is.null(gov_store)) {
    gov_backend <- .datom_store_backend(gov_store)
    gov_root <- .datom_store_root(gov_store)
    gov_prefix <- gov_store$prefix
    gov_region <- .datom_store_region(gov_store)

    if (gov_backend == "s3") {
      gov_endpoint <- gov_store$endpoint
      if (is.null(gov_store$cred_id)) {
        gov_client <- .datom_s3_client(
          gov_store$access_key, gov_store$secret_key,
          region = gov_region %||% "us-east-1", endpoint = gov_endpoint,
          session_token = gov_store$session_token
        )
      }
    }
  }

  new_datom_conn(
    project_name  = project_name,
    root          = data_root,
    prefix        = data_prefix,
    region        = data_region,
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
    backend       = backend,
    data_repo_url = data_repo_url,
    github_pat    = github_pat,
    github_api_url = github_api_url,
    cred_id       = if (backend == "s3") data_store$cred_id,
    credentials   = if (backend == "s3") data_store$credentials,
    gov_cred_id   = if (identical(gov_backend, "s3")) gov_store$cred_id,
    gov_credentials = if (identical(gov_backend, "s3")) gov_store$credentials
  )
}


#' Check the Address of a Location Taken From `ref.json`
#'
#' The checks [datom_store_s3()] makes when a store is built
#' ([.datom_s3_check_address()]), made at connect on the location governance
#' gave, with that source, so a refusal names the way out that works there
#' (governance records the endpoint; unset the variable) rather than the
#' store's `endpoint` argument, which plays no part once `ref.json` is read.
#'
#' Runs before [.datom_data_component_for()] builds anything. That rebuild calls
#' [datom_store_s3()], whose own checks would pass the same location again; run
#' first here, the refusal a user sees is this one. A keys store whose location
#' `ref.json` moved, and one whose location `ref.json` repeats, are checked here
#' too (the variable may have been set after the store was built). Only for S3:
#' a local folder has no address.
#'
#' @param ref_location The location record `ref.json` gave.
#' @return Invisibly `NULL`. Aborts on either refusal.
#' @keywords internal
.datom_check_ref_address <- function(ref_location) {
  if (!identical(ref_location$type, "s3")) return(invisible(NULL))
  .datom_s3_check_address(ref_location$region, ref_location$endpoint,
                          source = "ref.json")
}


#' The Data Store Component a Connection Uses, Given `ref.json`
#'
#' With governance, `ref.json` is the location every connection uses (R3.4,
#' DD1); the store supplies only credentials. So a component is built for the
#' location `ref.json` names, of the kind its `type` names (decision A):
#'
#' - the store's own component, when it already names that exact location;
#' - a local folder: [datom_store_local()], which needs no credentials, so any
#'   store connects to it;
#' - S3: [datom_store_s3()] at `ref.json`'s bucket, prefix, region and
#'   endpoint, with the store's keys. A store with no S3 credentials (a local
#'   store) stops before connecting, naming the location.
#'
#' Until 0.3.0 only a credentials-only store was rebuilt (always as S3), and a
#' store naming a bucket kept its own client with bucket, prefix and region
#' copied onto the connection afterwards, so it kept its own endpoint.
#'
#' @param store_data The store's data component.
#' @param ref_location The location record `ref.json` gave.
#' @return A store component.
#' @keywords internal
.datom_data_component_for <- function(store_data, ref_location) {
  .datom_check_ref_address(ref_location)

  if (!is_datom_store_s3_creds(store_data) &&
      .datom_location_same(ref_location, .datom_location_record(store_data))) {
    return(store_data)
  }

  type <- ref_location$type
  if (identical(type, "local")) {
    return(datom_store_local(path = ref_location$root,
                             prefix = ref_location$prefix, validate = FALSE))
  }
  if (!identical(type, "s3")) {
    cli::cli_abort(c(
      "Governance's {.file ref.json} names a data location of type {.val {type}}, which this datom cannot use.",
      "i" = "A newer datom may support it."
    ))
  }
  if (identical(.datom_store_backend(store_data), "local")) {
    cli::cli_abort(
      c(
        "Governance's {.file ref.json} names an S3 data location, but the store has no S3 credentials.",
        "x" = "Bucket {.val {ref_location$root}}, region {.val {ref_location$region}}.",
        "i" = "Connect with an S3 data store for it, e.g. {.fn datom_store_s3_creds}."
      ),
      class = "datom_location_needs_s3_store"
    )
  }
  if (!is.null(store_data$cred_id)) {
    # The function form keeps the store's id, so the keys it already holds
    # serve this location too and the function is not called again.
    rebuilt <- datom_store_s3(
      bucket      = ref_location$root,
      prefix      = ref_location$prefix,
      region      = ref_location$region,
      endpoint    = ref_location$endpoint,
      credentials = store_data$credentials,
      validate    = FALSE
    )
    rebuilt$cred_id <- store_data$cred_id
    return(rebuilt)
  }
  datom_store_s3(
    bucket        = ref_location$root,
    prefix        = ref_location$prefix,
    region        = ref_location$region,
    access_key    = store_data$access_key,
    secret_key    = store_data$secret_key,
    session_token = store_data$session_token,
    endpoint      = ref_location$endpoint,
    validate      = FALSE
  )
}


#' A Developer's Store Must Name the Location `project.yaml` Records
#'
#' Runs only when the connection uses the store's own location: no governance
#' attached, or `ref.json` could not be read (decision D). Compares every field
#' (bucket or folder, prefix, region, endpoint) and stops on a difference. With
#' `ref.json` read the store's location is not used, so it is not compared.
#'
#' @param store_data The store's data component.
#' @param cfg The parsed `project.yaml`.
#' @param yaml_path Its path, for messages.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_check_store_matches_config <- function(store_data, cfg, yaml_path) {
  storage <- cfg$storage
  if (is.null(storage)) return(invisible(NULL))
  recorded <- storage$data %||% storage
  if (is.null(recorded$root)) return(invisible(NULL))
  store_record <- .datom_location_record(store_data)
  if (.datom_location_same(store_record, recorded)) return(invisible(NULL))

  diff <- .datom_location_diff(store_record, recorded, c("store", "project.yaml"))
  cli::cli_abort(c(
    "Store/config mismatch: the store and {.file project.yaml} name different data locations.",
    stats::setNames(diff, rep("x", length(diff))),
    "i" = "Ensure the store matches the project configuration.",
    "i" = "Two projects can share a bucket under different prefixes."
  ))
}


#' Build Connection from Local Repo + Store (Developer Path)
#'
#' Reads `.datom/project.yaml` for project identity and cross-checks against
#' the store config. Uses the store for credentials.
#'
#' @param path Path to datom repository.
#' @param store A `datom_store` object.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_get_conn_developer <- function(path, store) {
  path <- fs::path_abs(path)

  yaml_path <- fs::path(path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort(c(
      "No datom config found at {.path {yaml_path}}.",
      "i" = "Run {.code datom_init_repo()} to initialize, or check your path."
    ))
  }

  cfg <- yaml::read_yaml(yaml_path)

  # Refuse a config whose format this build does not know, before a single field
  # is read out of it. Absent means v1 -- every repo written so far -- so nothing
  # existing changes behaviour, and an unrecognised KEY is still tolerated
  # (see .datom_check_project_schema() for why that is deliberate).
  #
  # Reader-role connections never reach this parse: a reader has no clone and
  # never opens this file. That is the right scope rather than a gap -- the harm
  # this prevents is a WRITE into a repo whose policy this build cannot read --
  # but it does mean "one gate covers every role" would be wrong here.
  .datom_check_project_schema(cfg, source = yaml_path)

  project_name <- cfg$project_name
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("Invalid {.file project.yaml}: missing {.field project_name}.")
  }

  # The check of the store against project.yaml is not made here, before
  # ref.json is read, but below, and only when the connection uses the store's
  # own location (decisions C and D): with governance, ref.json is the location.

  role <- store$role

  # --- Governance attachment detection (four-state matrix) -------------------
  # governance.json (in the local clone) is the canonical gov-attachment signal.
  # project.yaml no longer carries governance coordinates, so it cannot be
  # consulted for attachment state.
  gov_json <- .datom_read_governance_json_local(path)
  has_gov_json  <- !is.null(gov_json)
  has_gov_store <- !is.null(store$governance)

  if (has_gov_json && !has_gov_store) {
    cli::cli_abort(c(
      "Project {.val {project_name}} is gov-attached but no governance store was supplied.",
      "i" = "Add {.code governance = datom_store_*(...)} to your {.fn datom_store} call.",
      "i" = "Supply credentials only -- data location is auto-resolved from {.fn ref.json}.",
      "i" = "Gov repo:     {.url {gov_json$gov_repo_url}}",
      "i" = "Gov storage:  {gov_json$gov_storage$type} / {gov_json$gov_storage$root}"
    ))
  }

  if (!has_gov_json && has_gov_store) {
    cli::cli_warn(c(
      "Project {.val {project_name}} has no governance attached.",
      "i" = "The governance store credentials supplied will be ignored.",
      "i" = "Governance is attached with {.fn gov_attach} from the datomanager package, which is planned and not yet released."
    ))
  }

  # Effective governance store: NULL when no gov.json (includes warn case above)
  effective_gov_store <- if (has_gov_json) store$governance else NULL

  if (has_gov_json && has_gov_store) {
    # Cross-check gov_repo_url from governance.json against store, when supplied
    expected_url <- store$gov_repo_url
    recorded_url <- gov_json$gov_repo_url
    if (!is.null(expected_url) && nzchar(expected_url) &&
        !identical(expected_url, recorded_url)) {
      cli::cli_abort(c(
        "Governance URL mismatch for project {.val {project_name}}.",
        "x" = "governance.json: {.url {recorded_url}}",
        "x" = "store gov_repo_url: {.url {expected_url}}",
        "i" = "Run {.fn datom_pull} to sync your local clone, or check your store."
      ))
    }
  }

  # gov_local_path: derive only when gov is actually attached; otherwise NULL.
  gov_local_path <- if (!is.null(effective_gov_store)) {
    .datom_resolve_or_default_gov_path(store, as.character(path))
  } else {
    NULL
  }

  # Resolve data location via ref.json, only when governance is attached: the
  # lookup is given the store's governance part only then, so a project with
  # no governance.json never follows another governance's ref.json.
  ref_store <- store
  ref_store$governance <- effective_gov_store
  ref_location <- .datom_resolve_data_location(
    ref_store, role,
    project_name = project_name,
    path = as.character(path),
    gov_local_path = gov_local_path
  )

  if (is.null(ref_location)) {
    # The store's own location is the one used (no governance attached, or
    # ref.json could not be read): it must be the one project.yaml records.
    if (is_datom_store_s3_creds(store$data)) {
      cli::cli_abort(c(
        "Cannot connect: {.fn datom_store_s3_creds} data store has no location.",
        "x" = "Project {.val {project_name}} has no governance attached to give one.",
        "i" = "Pass a data store that names the location, e.g. {.fn datom_store_s3} or {.fn datom_store_local}."
      ))
    }
    .datom_check_store_matches_config(store$data, cfg, yaml_path)
    effective_data_store <- store$data
    migrated <- FALSE
  } else {
    # ref.json is the location; the store supplies only credentials.
    effective_data_store <- .datom_data_component_for(store$data, ref_location)
    migrated <- !is_datom_store_s3_creds(store$data) &&
      !.datom_location_same(ref_location, .datom_location_record(store$data))
    .datom_note_location_source(ref_location, store$data, project_name)
  }

  conn <- .datom_build_init_conn(
    project_name, effective_data_store,
    if (role == "developer") as.character(path) else NULL,
    role,
    gov_store = effective_gov_store,
    gov_local_path = gov_local_path
  )

  # Populate identity fields from store and git remote
  conn$github_pat <- store$github_pat
  conn$github_api_url <- store$github_api_url

  # The repo's declared minimum writer version is deliberately NOT copied onto
  # the connection: the write check reads it from project.yaml on every write
  # (.datom_check_writer_floor()), because a pull -- the one every write makes,
  # or the migration pull above -- can raise it after this parse.

  # The repo's declared mode, for the ONE consumer that only reports: the mode
  # line in datom_status(). Absent means an ordinary data repo.
  #
  # Everything that AUTHORISES A WRITE reads the file itself instead, and the two
  # must not be merged: a gate has to see the file as it is now, because a hand
  # edit or a pull can replace it after this parse. See
  # .datom_refuse_import_on_product() and .datom_check_set_write_gates(), and the
  # rule that decides which source a new site uses -- does it authorise a write?
  # then it reads the file.
  conn$mode <- cfg$mode
  conn$data_repo_url <- tryCatch({
    repo <- git2r::repository(as.character(path))
    remotes <- git2r::remotes(repo)
    if (length(remotes) > 0L) git2r::remote_url(repo, remotes[[1L]]) else NULL
  }, error = function(e) NULL)

  # Validate data store reachability
  .datom_check_data_reachable(conn, migrated = migrated)

  # Validate git remote reachability
  .datom_check_git_reachable(conn)

  conn
}


#' Build Connection from Store (Reader Path)
#'
#' Constructs a connection from a store object and project_name.
#' Uses the data component of the store for S3 configuration.
#'
#' @param store A `datom_store` object.
#' @param project_name Project name string.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_get_conn_reader <- function(store, project_name) {
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required for reader connections (no local repo).")
  }

  # Resolve data location via ref.json (if governance store present).
  # Readers do not have a gov clone -- always read via gov storage client.
  ref_location <- .datom_resolve_data_location(
    store, store$role,
    project_name = project_name,
    path = NULL,
    gov_local_path = NULL
  )

  # ref.json, when read, is the location; the store supplies only credentials.
  # (A credentials-only store with no ref.json has stopped inside the lookup.)
  if (is.null(ref_location)) {
    effective_data_store <- store$data
    migrated <- FALSE
  } else {
    effective_data_store <- .datom_data_component_for(store$data, ref_location)
    migrated <- !is_datom_store_s3_creds(store$data) &&
      !.datom_location_same(ref_location, .datom_location_record(store$data))
    .datom_note_location_source(ref_location, store$data, project_name)
  }

  conn <- .datom_build_init_conn(
    project_name, effective_data_store, NULL, store$role,
    gov_store = store$governance,
    gov_local_path = NULL
  )

  conn$github_api_url <- store$github_api_url

  # --- Data-first gov-discovery probe (Style B) ------------------------------
  # When the reader supplied no governance store, probe the data storage for
  # governance.json. If present, the project is gov-attached but the reader
  # bypassed it -- warn (do not abort): the conn is usable but the data
  # coordinates may go stale after a migration.
  if (is.null(store$governance)) {
    gov_json <- tryCatch(
      .datom_storage_read_governance_json(conn),
      error = function(e) {
        .datom_pass_credentials(e)
        NULL
      }
    )
    if (!is.null(gov_json)) {
      cli::cli_warn(c(
        "Project {.val {project_name}} has governance attached, but you connected with data-store credentials only.",
        "i" = "Connection resolved using supplied coordinates; these may go stale after a data migration.",
        "i" = "To stay current, rebuild your store with {.code governance = datom_store_*(...)} and pass credentials only.",
        "i" = "Gov repo:    {.url {gov_json$gov_repo_url}}",
        "i" = "Gov storage: {gov_json$gov_storage$type} / {gov_json$gov_storage$root}"
      ))
    }
  }

  # Validate data store reachability
  .datom_check_data_reachable(conn, migrated = migrated)

  conn
}
