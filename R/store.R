# Store abstraction for datom storage backends
#
# Type-specific constructors: datom_store_s3(), datom_store_local()
# Composite constructor: datom_store() bundles governance + data + git config


# --- datom_store: composite constructor ---------------------------------------

#' Create a datom Store
#'
#' A store tells datom where a project's data is kept -- a local folder
#' ([datom_store_local()]) or an S3 bucket ([datom_store_s3()]) -- and, if you
#' will be writing, where its git repo is. Pass the store to
#' [datom_init_repo()] to start a project, or to [datom_get_conn()] to connect
#' to one.
#'
#' @section Writer or reader:
#' A store with a repo address (`data_repo_url`) or a GitHub token
#' (`github_pat`) is a [developer][datom-package] store and can write; a store
#' with neither is a reader store and can only read. What the address needs:
#'
#' | `data_repo_url` | Token | Result |
#' |---|---|---|
#' | A folder: a local or network path, or a `file://` URL | not needed | Writer |
#' | `https://...` | `github_pat` | Writer |
#' | `https://...` | none | Stops: a web address needs `github_pat` |
#' | SSH (`git@host:...`, `ssh://...`) or another scheme | either | Stops: not supported |
#' | none | `github_pat` | Writer; [datom_init_repo()] can create the GitHub repo |
#' | none | none | Reader |
#'
#' A folder address points at a bare git repo, which [datom_init_repo()]
#' creates with `create_repo = TRUE`. It needs no GitHub account, and with
#' [datom_store_local()] no cloud account either.
#'
#' SSH is refused because pushing over SSH would use your SSH agent's keys,
#' and datom never picks up a credential on its own.
#'
#' @param governance A store component (e.g., `datom_store_s3()`) for governance
#'   files (dispatch, ref, migration history), or `NULL` for a no-governance
#'   store. A no-governance store represents a project that has not yet been
#'   promoted to governance (via the datomanager package); `gov_repo_url` and
#'   `gov_local_path` must also be `NULL` in that case.
#' @param data A store component (e.g., `datom_store_s3()`) for data files
#'   (manifest, tables, metadata).
#' @param github_pat GitHub personal access token, needed for an `https://`
#'   `data_repo_url` and for creating a GitHub repo. `NULL` (default) for a
#'   folder address or a reader. See "Writer or reader" below.
#' @param data_repo_url Address of the data repository's git remote: an
#'   `https://` URL (with `github_pat`), or a folder holding a bare git repo
#'   (no token needed). Any address makes the store a writer. Required by
#'   [datom_init_repo()] unless it creates a GitHub repo, and by
#'   [datom_clone()].
#' @param gov_repo_url GitHub remote URL for the shared governance repository.
#'   The governance repo is created once per org (via the datomanager package)
#'   and referenced here by every project that uses it.
#' @param gov_local_path Local directory path for the governance clone. If NULL
#'   (default), the clone is placed as a sibling of the data repo, named after
#'   the basename of `gov_repo_url` (e.g., `"acme-gov"`).
#' @param github_org GitHub organization to create the repo in. `NULL`
#'   (default) creates it in the personal account of the token's owner.
#' @param github_api_url GitHub API base URL. `NULL` (default) uses
#'   `"https://api.github.com"`, which is correct for github.com and for
#'   GitHub Enterprise Cloud (GHEC) on github.com. GHEC with data residency
#'   (a `*.ghe.com` address) uses `"https://api.SUBDOMAIN.ghe.com"`. For
#'   GitHub Enterprise Server (GHES) pass the server's API root, e.g.
#'   `"https://github.mycompany.com/api/v3"`. A trailing `/` is stripped for
#'   consistency.
#' @param validate If `TRUE` (default), validate GitHub PAT via API.
#'   Set to `FALSE` for tests or offline use. This checks only that the token
#'   authenticates (a `GET /user` call), not that it can create repositories
#'   or push to them.
#'
#' @return A `datom_store` object.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#'
#' # Writer: a folder address needs no token.
#' store <- datom_store(
#'   data = datom_store_local(path = file.path(tmp, "storage")),
#'   data_repo_url = file.path(tmp, "remote.git")
#' )
#' store
#' is_datom_store(store)
#'
#' # Reader: no address, no token.
#' datom_store(data = datom_store_local(path = file.path(tmp, "storage")))
#' unlink(tmp, recursive = TRUE)
datom_store <- function(governance = NULL,
                        data,
                        github_pat = NULL,
                        data_repo_url = NULL,
                        gov_repo_url = NULL,
                        gov_local_path = NULL,
                        github_org = NULL,
                        github_api_url = NULL,
                        validate = TRUE) {

  # --- Validate components are store objects ----------------------------------
  # governance is optional: a store with governance = NULL represents a
  # gov-on-demand project that has not yet been promoted to governance (via
  # the datomanager package). All gov_* arguments must also be NULL in that case.
  if (!is.null(governance) && !.is_datom_store_component(governance)) {
    cli::cli_abort(
      "{.arg governance} must be a datom store component (e.g., {.fn datom_store_s3}) or NULL."
    )
  }

  if (!.is_datom_store_component(data)) {
    cli::cli_abort(
      "{.arg data} must be a datom store component (e.g., {.fn datom_store_s3})."
    )
  }

  # datom_store_s3_creds carries no location; governance is mandatory so that
  # ref.json can supply the bucket/prefix/region at connection time.
  if (inherits(data, "datom_store_s3_creds") && is.null(governance)) {
    cli::cli_abort(c(
      "{.fn datom_store_s3_creds} requires a governance component.",
      "i" = "Bucket, prefix, and region are resolved from {.file ref.json} at connection time.",
      "i" = "Supply {.arg governance} so datom knows where to find the ref."
    ))
  }

  if (is.null(governance) && (!is.null(gov_repo_url) || !is.null(gov_local_path))) {
    cli::cli_abort(c(
      "{.arg gov_repo_url} and {.arg gov_local_path} must be NULL when {.arg governance} is NULL.",
      "i" = "A no-governance store cannot reference a governance repo."
    ))
  }

  # --- Validate github_pat ---------------------------------------------------
  if (!is.null(github_pat)) {
    if (!is.character(github_pat) || length(github_pat) != 1L ||
        is.na(github_pat) || !nzchar(github_pat)) {
      cli::cli_abort("{.arg github_pat} must be a single non-empty string or NULL.")
    }
  }

  # --- Validate data_repo_url ------------------------------------------------
  if (!is.null(data_repo_url)) {
    if (!is.character(data_repo_url) || length(data_repo_url) != 1L ||
        is.na(data_repo_url) || !nzchar(data_repo_url)) {
      cli::cli_abort("{.arg data_repo_url} must be a single non-empty string or NULL.")
    }
  }

  # --- Validate gov_repo_url --------------------------------------------------
  if (!is.null(gov_repo_url)) {
    if (!is.character(gov_repo_url) || length(gov_repo_url) != 1L ||
        is.na(gov_repo_url) || !nzchar(gov_repo_url)) {
      cli::cli_abort("{.arg gov_repo_url} must be a single non-empty string or NULL.")
    }
  }

  # --- Validate gov_local_path ------------------------------------------------
  if (!is.null(gov_local_path)) {
    if (!is.character(gov_local_path) || length(gov_local_path) != 1L ||
        is.na(gov_local_path) || !nzchar(gov_local_path)) {
      cli::cli_abort("{.arg gov_local_path} must be a single non-empty string or NULL.")
    }
  }

  # --- Validate github_org ---------------------------------------------------
  if (!is.null(github_org)) {
    if (!is.character(github_org) || length(github_org) != 1L ||
        is.na(github_org) || !nzchar(github_org)) {
      cli::cli_abort("{.arg github_org} must be a single non-empty string or NULL.")
    }
  }

  # --- Validate and normalise github_api_url ----------------------------------
  if (!is.null(github_api_url)) {
    if (!is.character(github_api_url) || length(github_api_url) != 1L ||
        is.na(github_api_url) || !nzchar(github_api_url)) {
      cli::cli_abort("{.arg github_api_url} must be a single non-empty string or NULL.")
    }
    if (!grepl("^https://", github_api_url)) {
      cli::cli_abort("{.arg github_api_url} must start with {.code https://}.")
    }
    github_api_url <- sub("/+$", "", github_api_url)
  }

  # Resolved base URL used for all GitHub API calls
  resolved_api_url <- github_api_url %||% "https://api.github.com"

  # --- Role derivation --------------------------------------------------------
  # Any repo address makes a writer, and so does a token alone (datom_init_repo
  # can then create the GitHub repo). The address check refuses, here and before
  # any token check or network call, every address whose credential is missing
  # or one datom will not use, so a store that gets past it can write.
  .datom_check_repo_address(data_repo_url, github_pat)

  role <- if (!is.null(github_pat) || !is.null(data_repo_url)) "developer" else "reader"

  # --- GitHub PAT validation --------------------------------------------------
  github_identity <- NULL

  if (!is.null(github_pat) && isTRUE(validate)) {
    github_identity <- .datom_validate_github_pat(github_pat, api_url = resolved_api_url)
  }

  structure(
    list(
      governance = governance,
      data = data,
      role = role,
      github_pat = github_pat,
      data_repo_url = data_repo_url,
      gov_repo_url = gov_repo_url,
      gov_local_path = gov_local_path,
      github_org = github_org,
      github_api_url = resolved_api_url,
      validated = isTRUE(validate),
      identity = list(
        github = github_identity,
        governance = if (!is.null(governance)) governance$identity else NULL,
        data = data$identity
      )
    ),
    class = "datom_store"
  )
}


#' Check if Object is a datom Store
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#' store <- datom_store(
#'   data = datom_store_local(path = file.path(tmp, "storage")),
#'   data_repo_url = file.path(tmp, "remote.git")
#' )
#' is_datom_store(store)
#' is_datom_store("not a store")
#' unlink(tmp, recursive = TRUE)
is_datom_store <- function(x) {
  inherits(x, "datom_store")
}


#' Print a datom Store
#'
#' Displays store configuration with masked secrets.
#'
#' @param x A `datom_store` object.
#' @param ... Ignored.
#' @return Invisible `x`.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#' store <- datom_store(
#'   data = datom_store_local(path = file.path(tmp, "storage")),
#'   data_repo_url = file.path(tmp, "remote.git")
#' )
#' print(store)
#' unlink(tmp, recursive = TRUE)
print.datom_store <- function(x, ...) {
  cli::cli_h3("datom store")
  cli::cli_ul()
  cli::cli_li("Role: {.val {x$role}}")

  if (!is.null(x$data_repo_url)) {
    cli::cli_li("Data repo: {.url {x$data_repo_url}}")
  }

  if (!is.null(x$gov_repo_url)) {
    cli::cli_li("Gov repo: {.url {x$gov_repo_url}}")
  }

  if (!is.null(x$gov_local_path)) {
    cli::cli_li("Gov local path: {.path {x$gov_local_path}}")
  }

  if (!is.null(x$github_org)) {
    cli::cli_li("GitHub org: {.val {x$github_org}}")
  }

  if (!is.null(x$github_pat)) {
    cli::cli_li("GitHub PAT: {.val {(.datom_mask_secret(x$github_pat))}}")
  }

  if (!is.null(x$github_api_url)) {
    default_api <- "https://api.github.com"
    if (!identical(x$github_api_url, default_api)) {
      cli::cli_li("GitHub API URL: {.url {x$github_api_url}}")
    }
  }

  if (!is.null(x$identity$github)) {
    cli::cli_li("GitHub user: {.val {x$identity$github$login}}")
  }

  cli::cli_end()

  cli::cli_text("")
  cli::cli_text("{.strong Governance:}")
  if (is.null(x$governance)) {
    cli::cli_text("{.emph not attached}")
  } else {
    print(x$governance)
  }

  cli::cli_text("")
  cli::cli_text("{.strong Data:}")
  print(x$data)

  invisible(x)
}


#' Check if Object is a Store Component
#'
#' Returns TRUE for any datom store component type (datom_store_s3, future
#' datom_store_local, etc.).
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @keywords internal
.is_datom_store_component <- function(x) {
  inherits(x, "datom_store_s3") ||
    inherits(x, "datom_store_local") ||
    inherits(x, "datom_store_s3_creds")
}


#' Get Backend Type from Store Component
#'
#' @param component A store component object.
#' @return `"s3"` or `"local"`.
#' @keywords internal
.datom_store_backend <- function(component) {
  if (inherits(component, "datom_store_s3")) return("s3")
  if (inherits(component, "datom_store_s3_creds")) return("s3")
  if (inherits(component, "datom_store_local")) return("local")
  cli::cli_abort("Unknown store component type: {.cls {class(component)}}")
}


#' Get Root from Store Component
#'
#' Returns the storage root: bucket name for S3, directory path for local.
#'
#' @param component A store component object.
#' @return Root string.
#' @keywords internal
.datom_store_root <- function(component) {
  if (inherits(component, "datom_store_s3")) return(component$bucket)
  if (inherits(component, "datom_store_s3_creds")) return(NULL)
  if (inherits(component, "datom_store_local")) return(component$path)
  cli::cli_abort("Unknown store component type: {.cls {class(component)}}")
}


#' Get Region from Store Component
#'
#' Returns the AWS region for S3, NULL for local.
#'
#' @param component A store component object.
#' @return Region string or NULL.
#' @keywords internal
.datom_store_region <- function(component) {
  if (inherits(component, "datom_store_s3")) return(component$region)
  if (inherits(component, "datom_store_s3_creds")) return(NULL)
  if (inherits(component, "datom_store_local")) return(NULL)
  cli::cli_abort("Unknown store component type: {.cls {class(component)}}")
}


#' Validate GitHub PAT
#'
#' Calls GitHub `GET /user` to verify the PAT is valid.
#'
#' @param pat GitHub personal access token.
#' @param api_url GitHub API base URL (default `"https://api.github.com"`).
#' @return A list with `login` and `id`.
#' @keywords internal
.datom_validate_github_pat <- function(pat, api_url = "https://api.github.com") {
  tryCatch({
    resp <- httr2::request(paste0(api_url, "/user")) |>
      httr2::req_headers(
        Authorization = paste("Bearer", pat),
        Accept = "application/vnd.github+json"
      ) |>
      httr2::req_perform()

    body <- httr2::resp_body_json(resp)
    list(login = body$login, id = body$id)
  }, error = function(e) {
    cli::cli_abort(c(
      "GitHub PAT validation failed.",
      "x" = "GET /user returned an error.",
      "i" = "Check that {.arg github_pat} is a valid token.",
      "i" = "Underlying error: {conditionMessage(e)}"
    ), parent = e)
  })
}


#' Resolve the Local Path for the Governance Clone
#'
#' Returns the explicit `override` if supplied. Otherwise, places the gov clone
#' as a sibling of `data_local_path` named after the basename of `gov_repo_url`
#' (stripping a trailing `.git` suffix). This ensures the gov clone directory
#' name reflects the gov repo's own identity, not any specific data project.
#'
#' @param data_local_path Absolute path to the local data repo directory.
#' @param gov_repo_url GitHub URL of the governance repo
#'   (e.g., `"https://github.com/org/acme-gov.git"`).
#' @param override Optional explicit path. If non-NULL, returned as-is.
#' @return Absolute path string for the gov clone.
#' @keywords internal
.datom_resolve_gov_local_path <- function(data_local_path, gov_repo_url,
                                          override = NULL) {
  if (!is.null(override)) return(fs::path_abs(override))

  gov_name <- basename(gov_repo_url)
  gov_name <- sub("\\.git$", "", gov_name)

  sibling_dir <- dirname(fs::path_abs(data_local_path))
  fs::path(sibling_dir, gov_name)
}


#' Resolve Gov Clone Path with Store Defaults
#'
#' Convenience wrapper that derives a gov clone path from a `datom_store`:
#' returns the store's explicit `gov_local_path` if set; otherwise derives a
#' sibling-of-data default from `gov_repo_url`; otherwise returns `NULL`.
#'
#' Centralises the three-arm pattern previously duplicated in
#' `datom_init_repo()`, `datom_clone()`, and `.datom_get_conn_developer()`.
#'
#' @param store A `datom_store` object.
#' @param data_local_path Absolute path to the local data repo (used to
#'   compute the sibling default when no override is set).
#' @return Character path string or `NULL`.
#' @keywords internal
.datom_resolve_or_default_gov_path <- function(store, data_local_path) {
  if (!is.null(store$gov_local_path) && nzchar(store$gov_local_path)) {
    return(as.character(fs::path_abs(store$gov_local_path)))
  }
  if (!is.null(store$gov_repo_url) && nzchar(store$gov_repo_url)) {
    return(as.character(.datom_resolve_gov_local_path(
      data_local_path = as.character(data_local_path),
      gov_repo_url    = store$gov_repo_url
    )))
  }
  NULL
}


# --- datom_store_s3: S3 component constructor ---------------------------------

# --- GitHub repo creation -----------------------------------------------------

#' Create a GitHub Repository
#'
#' Creates a new GitHub repository via the REST API. Handles both org and
#' personal repos.
#'
#' Safety guard:
#' - Repo doesn't exist → create, return URL
#' - Repo exists + empty → reuse, return URL
#' - Repo exists + has content → abort
#'
#' When the create request fails, the error keeps GitHub's own explanation
#' (its `message`, and any `errors` details) next to the HTTP status, via
#' `.datom_github_error_body()`, and may add a token-permission hint
#' (`.datom_github_create_permission_hint()`).
#'
#' @param repo_name Repository name.
#' @param pat GitHub personal access token.
#' @param org GitHub organization. NULL for personal repos.
#' @param private Whether the repo should be private (default TRUE).
#' @param api_url GitHub API base URL (default `"https://api.github.com"`).
#' @return The clone URL of the created/reused repository.
#' @keywords internal
.datom_create_github_repo <- function(repo_name, pat, org = NULL, private = TRUE,
                                      api_url = "https://api.github.com") {
  if (!is.character(repo_name) || length(repo_name) != 1L ||
      is.na(repo_name) || !nzchar(repo_name)) {
    cli::cli_abort("{.arg repo_name} must be a single non-empty string.")
  }

  headers <- list(
    Authorization = paste("Bearer", pat),
    Accept = "application/vnd.github+json"
  )

  # --- Check if repo exists ---------------------------------------------------
  owner <- org %||% .datom_github_username(pat, api_url = api_url)
  check_url <- paste0(api_url, "/repos/", owner, "/", repo_name)

  existing <- tryCatch({
    resp <- httr2::request(check_url) |>
      httr2::req_headers(!!!headers) |>
      httr2::req_error(is_error = function(resp) FALSE) |>
      httr2::req_perform()

    status <- httr2::resp_status(resp)

    if (status == 200L) {
      httr2::resp_body_json(resp)
    } else {
      NULL
    }
  }, error = function(e) {
    cli::cli_abort(c(
      "Failed to check if GitHub repo {.val {repo_name}} exists.",
      "i" = "Underlying error: {conditionMessage(e)}"
    ), parent = e)
  })

  if (!is.null(existing)) {
    # Repo exists — check if it's empty (size == 0 and no default branch pushed)
    is_empty <- identical(existing$size, 0L) || identical(existing$size, 0)

    if (!is_empty) {
      cli::cli_abort(c(
        "GitHub repo {.val {owner}/{repo_name}} already exists and has content.",
        "x" = "Cannot reuse a non-empty repo for a new datom project.",
        "i" = "Use {.arg remote_url} to connect to an existing repo, or choose a different project name."
      ))
    }

    cli::cli_alert_info("Reusing empty GitHub repo {.val {owner}/{repo_name}}.")
    return(existing$clone_url)
  }

  # --- Create the repo --------------------------------------------------------
  create_url <- if (!is.null(org)) {
    paste0(api_url, "/orgs/", org, "/repos")
  } else {
    paste0(api_url, "/user/repos")
  }

  body <- list(
    name = repo_name,
    private = private,
    auto_init = FALSE,
    description = paste("datom project:", repo_name)
  )

  tryCatch({
    resp <- httr2::request(create_url) |>
      httr2::req_headers(!!!headers) |>
      httr2::req_body_json(body) |>
      httr2::req_method("POST") |>
      httr2::req_error(body = .datom_github_error_body) |>
      httr2::req_perform()

    result <- httr2::resp_body_json(resp)
    cli::cli_alert_success("Created GitHub repo {.val {owner}/{repo_name}}.")
    result$clone_url
  }, error = function(e) {
    cli::cli_abort(c(
      "Failed to create GitHub repo {.val {repo_name}}.",
      "i" = "Underlying error: {conditionMessage(e)}",
      .datom_github_create_permission_hint(e)
    ), parent = e)
  })
}


#' GitHub's Own Explanation of a Failed Request
#'
#' The `body` callback for [httr2::req_error()] on GitHub API requests, so a
#' failed request's error carries the reason GitHub gave rather than only the
#' HTTP status line.
#'
#' @param resp The failed `httr2_response`.
#' @return GitHub's `message` field, followed by one line per entry of its
#'   `errors` field when present (each entry's own `message`, or its fields
#'   pasted together). `NULL` when the body is not JSON or its `message` is
#'   not a non-empty string, so httr2 falls back to the status line alone.
#' @keywords internal
.datom_github_error_body <- function(resp) {
  body <- tryCatch(
    httr2::resp_body_json(resp, check_type = FALSE),
    error = function(e) NULL
  )
  msg <- if (is.list(body)) body$message
  # No length or NA check: `resp_body_json()` keeps JSON arrays as lists and
  # `null` as NULL, so a `message` that is character is a single, non-NA
  # string. A number, array, `null` or `""` falls to the status line alone.
  if (!is.character(msg) || !nzchar(msg)) return(NULL)

  details <- purrr::map_chr(body$errors %||% list(), function(entry) {
    if (is.list(entry) && is.character(entry$message)) return(entry$message[[1]])
    paste(unlist(entry), collapse = " ")
  })
  c(msg, details)
}


#' Hint at Token Permissions When Creating a GitHub Repo Fails
#'
#' Extra lines for the "Failed to create GitHub repo" error when GitHub
#' answered 403 or 404, the statuses a token without permission to create the
#' repository gets. Classified by the condition class httr2 raises
#' (`httr2_http_403`, `httr2_http_404`), not by matching the message text.
#' Any other failure -- 401 (the token itself is bad), 422 (the name is taken
#' or invalid), or an error that is not an HTTP response at all -- gets no
#' hint, because a permission hint would point the user the wrong way.
#'
#' A 403 whose response says the rate limit is used up (header
#' `x-ratelimit-remaining` is `"0"`) gets no hint either: the token works, and
#' GitHub's own text in the error says what happened. A 404 gets one more
#' line: it can also mean the organisation name or the API URL is wrong.
#'
#' Hedged on purpose: a 403 can also come from an organisation's policies.
#'
#' @param e The condition caught from the create request. httr2 attaches the
#'   response as `e$resp`.
#' @return A named character vector of `"i"` lines, or `character(0)`.
#' @keywords internal
.datom_github_create_permission_hint <- function(e) {
  if (!inherits(e, c("httr2_http_403", "httr2_http_404"))) return(character(0))

  # httr2 attaches the response to every condition it raises, so the NULL
  # check guards only a caller passing a hand-built condition: without it,
  # reading the header would fail inside the create error's own handler.
  remaining <- if (!is.null(e$resp)) {
    httr2::resp_header(e$resp, "x-ratelimit-remaining")
  }
  if (identical(remaining, "0")) return(character(0))

  hint <- c(
    "i" = "This often means the token lacks permission to create the repository.",
    "i" = paste0(
      "Classic token: needs the {.code repo} scope ({.code public_repo} is not ",
      "enough: datom creates private repos). For an org repo, you must ",
      "also be a member allowed to create repositories there, and the token ",
      "may need SSO authorisation."
    ),
    "i" = paste0(
      "Fine-grained token: needs the {.field Administration} repository ",
      "permission set to write."
    )
  )
  if (!inherits(e, "httr2_http_404")) return(hint)

  c(hint,
    "i" = "A 404 can also mean the organisation name or the API URL is wrong.")
}


#' Delete a GitHub Repository
#'
#' Deletes a GitHub repository via the REST API. Requires a PAT with the
#' `delete_repo` scope.
#'
#' @param repo_full Repository in `"owner/repo"` form.
#' @param pat GitHub personal access token (must have `delete_repo` scope).
#' @param api_url GitHub API base URL (default `"https://api.github.com"`).
#' @return Invisible `TRUE` on success; aborts on failure.
#' @keywords internal
.datom_delete_github_repo <- function(repo_full, pat,
                                      api_url = "https://api.github.com") {
  if (!is.character(repo_full) || length(repo_full) != 1L ||
      is.na(repo_full) || !nzchar(repo_full) || !grepl("/", repo_full)) {
    cli::cli_abort("{.arg repo_full} must be in {.code owner/repo} form.")
  }
  if (!is.character(pat) || length(pat) != 1L ||
      is.na(pat) || !nzchar(pat)) {
    cli::cli_abort("{.arg pat} must be a single non-empty string.")
  }

  url <- paste0(api_url, "/repos/", repo_full)
  headers <- list(
    Authorization = paste("Bearer", pat),
    Accept = "application/vnd.github+json"
  )

  tryCatch({
    httr2::request(url) |>
      httr2::req_headers(!!!headers) |>
      httr2::req_method("DELETE") |>
      httr2::req_perform()
    invisible(TRUE)
  }, error = function(e) {
    msg <- conditionMessage(e)
    hint <- if (grepl("403", msg)) {
      "PAT may be missing the {.code delete_repo} scope."
    } else if (grepl("404", msg)) {
      "Repository not found (already deleted?)."
    } else {
      "Check network connectivity and PAT validity."
    }
    cli::cli_abort(c(
      "Failed to delete GitHub repo {.val {repo_full}}.",
      "i" = "Underlying error: {msg}",
      "i" = hint
    ), parent = e)
  })
}


#' Get GitHub Username from PAT
#'
#' Calls `GET /user` to get the authenticated user's login.
#'
#' @param pat GitHub personal access token.
#' @param api_url GitHub API base URL (default `"https://api.github.com"`).
#' @return Username string.
#' @keywords internal
.datom_github_username <- function(pat, api_url = "https://api.github.com") {
  # Reuse existing validation if identity is cached, but this is a lightweight

  # helper for repo creation flow
  resp <- httr2::request(paste0(api_url, "/user")) |>
    httr2::req_headers(
      Authorization = paste("Bearer", pat),
      Accept = "application/vnd.github+json"
    ) |>
    httr2::req_perform()

  httr2::resp_body_json(resp)$login
}


# --- datom_store_s3: S3 component constructor ---------------------------------

#' Create an S3 Store Component
#'
#' Constructs a validated S3 storage component for use as either the governance
#' or data component of a `datom_store`. Validates credentials and bucket access
#' at construction time (unless `validate = FALSE`).
#'
#' Give the credentials one of two ways: `credentials`, a function that returns
#' them, or `access_key` and `secret_key` (and `session_token`). Never both.
#' See "Credentials" below.
#'
#' @param bucket S3 bucket name.
#' @param prefix S3 key prefix (e.g., `"project/"`). NULL for no prefix.
#' @param region AWS region (default `"us-east-1"`).
#' @param access_key AWS access key ID. Leave out when you give `credentials`.
#' @param secret_key AWS secret access key. Leave out when you give
#'   `credentials`.
#' @param session_token Optional AWS session token (for temporary credentials).
#'   Leave out when you give `credentials`.
#' @param validate If `TRUE` (default), validate credentials and bucket access
#'   at construction time. Set to `FALSE` for tests or offline use.
#' @param endpoint The address of an S3-compatible service, such as MinIO, or
#'   of an AWS region with no standard address, such as `cn-north-1`, e.g.
#'   `"https://minio.example.org"`. `NULL` (the default) for standard AWS S3,
#'   whose address datom builds from `region`. With an endpoint any region is
#'   accepted; keep the one the service signs with (MinIO accepts
#'   `"us-east-1"`).
#'
#'   **Where requests go is decided by the store alone.** datom never takes the
#'   address from `AWS_ENDPOINT_URL_S3`, `AWS_ENDPOINT_URL` or `endpoint_url` in
#'   `~/.aws/config`. With no endpoint, the store refuses to build while either
#'   variable is set, and refuses a region with no standard AWS address; both
#'   messages name `endpoint` as the way out. (Before datom 0.3.0 the endpoint
#'   was an argument of [datom_get_conn()].)
#'
#'   A data file is uploaded only if nothing is stored at its key (S3's
#'   conditional write, `If-None-Match`), with a whole-file SHA-256 checksum.
#'   On an S3-compatible service:
#'   * one that rejects either header (400 or 501) stops every write at its
#'     first step, the data file upload, with the service's own error, and
#'     nothing changes. paws alone can cause this: from `paws.common` 0.9.0
#'     every upload carries a checksum by default, metadata uploads included;
#'   * one that ignores conditional writes lets two writers storing the same
#'     new content at the same moment both upload. The second file replaces
#'     the first, and reads of one of the two versions are then refused by the
#'     hash check.
#' @param credentials A function that takes no arguments and returns the keys,
#'   for single sign-on and other keys that expire. `NULL` (the default) to
#'   give `access_key` and `secret_key` instead. See "Credentials" below.
#'
#' @section Credentials:
#' A credential function returns a named list: `access_key`, `secret_key`,
#' and optionally `session_token` and `expiration`, when the keys stop working
#' (a date-time, or a string such as `"2026-12-06T18:00:00Z"` with its time
#' zone). Leave `expiration` out for keys that do not expire.
#'
#' datom calls the function when it first needs keys: when the store checks
#' the bucket (`validate = TRUE`), otherwise at the first request. It calls it
#' again before a request once the keys it holds have 15 minutes or less left,
#' so a long job renews as it goes. For keys kept in your system's keychain:
#'
#' ```r
#' my_credentials <- function() {
#'   list(
#'     access_key = keyring::key_get("aws_access_key"),
#'     secret_key = keyring::key_get("aws_secret_key")
#'   )
#' }
#' store <- datom_store_s3("my-bucket", credentials = my_credentials)
#' ```
#'
#' Write the function so it works on its own: call packages as
#' `keyring::key_get()`, and use no variables from your session. A parallel
#' worker started as a fresh R process calls it without them.
#'
#' **Requests are signed only with the keys the store gives.** datom never reads
#' AWS environment variables (`AWS_ACCESS_KEY_ID`, `AWS_PROFILE` and the rest),
#' `~/.aws/credentials`, `~/.aws/config` or instance metadata. To use one of
#' those, read it inside your function.
#'
#' **What datom keeps.** With a function, the keys stay in memory inside datom,
#' never in the store or the connection, so `saveRDS()`, a saved workspace
#' (`.RData`) or a knitr cache writes no key; a new R session calls the
#' function again. Keys passed directly are held in the store and the
#' connection, so saving either writes them to disk. That form is the simplest,
#' and the way out if a function misbehaves. Either way, it is safest never to
#' save the workspace: `usethis::use_blank_slate()`.
#'
#' @section When credentials run out or leak:
#' * **A login that has expired** (single sign-on, say) stops the command with
#'   "The credential function failed", your function's own error attached. Log
#'   in again (for example `aws sso login`) and re-run the command. With
#'   `validate = TRUE` this already happens here.
#' * **It expires partway through a command.** Readers keep seeing the version
#'   they saw. Log in and run the same command again: it finishes what the
#'   first run left (see "If a write stops partway" in [datom_write()]).
#'   [datom_sync()] first says which tables it synced and which it did not
#'   reach. For [datom_init_repo()], the re-run stops and names the repair.
#' * **Unusable keys**: a result that is not a named list, lacks a key, has an
#'   `expiration` without a time zone, or has already expired stops with
#'   `datom_credentials_invalid`, naming the field and never its value. A
#'   function that needs an argument is refused here.
#' * **Keys that live 15 minutes or less**, or a source that hands back the
#'   same keys until just before they expire: datom calls the function before
#'   every request until it returns fresher keys. One that assumes a role on
#'   each call may then be slowed down by AWS.
#' * **A computer clock wrong by more than 15 minutes**: AWS refuses requests
#'   signed with good keys. Correct the clock.
#' * **Keys AWS no longer accepts** (revoked, or a session token passed directly
#'   that has run out): datom only sees AWS's reply, so these are ordinary
#'   storage errors.
#' * **Parallel workers** started as fresh R processes call the function once
#'   each; on macOS the keychain may ask in each one. A function that uses your
#'   session's variables fails there with "object not found".
#' * **Saved sessions**: with a function, no key is in the file. Keys passed
#'   directly, keys you keep in your own variables, and keys written inside the
#'   function are saved with the session.
#' * **Where the data lives, and which datom may write**: a location from
#'   governance that is not standard AWS, or that disagrees with the clone's,
#'   is described in [datom_get_conn()] and [datom_repo_set_data_store()]; the
#'   oldest datom a repo accepts writes from, and what older releases still
#'   do, in "Which datom may write to a repo" in [datom_write()].
#'
#' @return A `datom_store_s3` object.
#' @export
#'
#' @examples
#' s3 <- datom_store_s3(
#'   bucket = "my-datom-bucket",
#'   prefix = "project/",
#'   region = "us-east-1",
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
#'   validate = FALSE
#' )
#' s3
#' is_datom_store_s3(s3)
#'
#' # An S3-compatible service
#' minio <- datom_store_s3(
#'   bucket = "my-datom-bucket",
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
#'   endpoint = "https://minio.example.org",
#'   validate = FALSE
#' )
#'
#' # Keys from a function, called when datom first needs them
#' my_credentials <- function() {
#'   list(
#'     access_key = Sys.getenv("MY_AWS_KEY"),
#'     secret_key = Sys.getenv("MY_AWS_SECRET")
#'   )
#' }
#' fn_store <- datom_store_s3(
#'   bucket = "my-datom-bucket",
#'   credentials = my_credentials,
#'   validate = FALSE
#' )
#' fn_store
datom_store_s3 <- function(bucket,
                           prefix = NULL,
                           region = "us-east-1",
                           access_key,
                           secret_key,
                           session_token = NULL,
                           validate = TRUE,
                           endpoint = NULL,
                           credentials = NULL) {
  # --- Either a function or keys ----------------------------------------------
  .datom_check_cred_form(
    credentials,
    keys_given = !missing(access_key) || !missing(secret_key) || !is.null(session_token),
    fn = "datom_store_s3"
  )

  # --- Structural validation --------------------------------------------------
  if (!is.character(bucket) || length(bucket) != 1L ||
      is.na(bucket) || !nzchar(bucket)) {
    cli::cli_abort("{.arg bucket} must be a single non-empty string.")
  }

  if (!is.null(prefix)) {
    if (!is.character(prefix) || length(prefix) != 1L || is.na(prefix)) {
      cli::cli_abort("{.arg prefix} must be a single string or NULL.")
    }
  }

  if (!is.character(region) || length(region) != 1L ||
      is.na(region) || !nzchar(region)) {
    cli::cli_abort("{.arg region} must be a single non-empty string.")
  }
  if (is.null(credentials)) .datom_check_store_keys(access_key, secret_key, session_token)
  if (!is.null(endpoint)) {
    if (!is.character(endpoint) || length(endpoint) != 1L || is.na(endpoint) ||
        !grepl("^https?://[^/]", endpoint)) {
      cli::cli_abort(c(
        "{.arg endpoint} must be a single URL starting with {.val https://} or {.val http://}, or NULL.",
        "i" = "For example {.val https://minio.example.org}."
      ))
    }
  }

  # --- Where requests go ------------------------------------------------------
  # Before the bucket check, which is the first request: a refused address
  # sends nothing.
  .datom_s3_check_address(region, endpoint)

  # --- Function form: an id, and the first call only to check the bucket ------
  # The keys go under the id, never into the store, and are kept for the first
  # request. Got before the bucket check's handler, so a credential failure
  # reaches the caller as itself.
  if (!is.null(credentials)) {
    cred_id <- .datom_cred_new_id()
    if (isTRUE(validate)) {
      keys <- .datom_cred_keys(cred_id, credentials)
      client <- .datom_s3_client(
        keys$access_key, keys$secret_key,
        region = region, endpoint = endpoint, session_token = keys$session_token
      )
      .datom_validate_s3_store(client, bucket)
    }
    return(structure(
      list(
        bucket = bucket,
        prefix = prefix,
        region = region,
        endpoint = endpoint,
        cred_id = cred_id,
        credentials = credentials,
        validated = isTRUE(validate)
      ),
      class = "datom_store_s3"
    ))
  }

  # --- Connectivity validation ------------------------------------------------
  if (isTRUE(validate)) {
    client <- .datom_s3_client(
      access_key, secret_key,
      region = region, endpoint = endpoint, session_token = session_token
    )
    .datom_validate_s3_store(client, bucket)
  }

  structure(
    list(
      bucket = bucket,
      prefix = prefix,
      region = region,
      endpoint = endpoint,
      access_key = access_key,
      secret_key = secret_key,
      session_token = session_token,
      validated = isTRUE(validate)
    ),
    class = "datom_store_s3"
  )
}


#' A Store Takes Either a Credential Function or Keys
#'
#' R1.1, R1.3: never both, never neither.
#'
#' @param credentials The `credentials` argument.
#' @param keys_given Whether any of `access_key`, `secret_key` or
#'   `session_token` was given.
#' @param fn The constructor's name, for the message.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_check_cred_form <- function(credentials, keys_given, fn) {
  forms <- c(
    "i" = "Give either {.code credentials = <a function returning keys>}, or \\
           {.arg access_key} and {.arg secret_key} (and optionally \\
           {.arg session_token})."
  )
  if (!is.null(credentials) && keys_given) {
    cli::cli_abort(
      c("{.fn {fn}} takes a credential function or keys, not both.", forms),
      class = "datom_store_credentials_form", call = NULL
    )
  }
  if (is.null(credentials) && !keys_given) {
    cli::cli_abort(
      c("{.fn {fn}} needs credentials: none were given.", forms),
      class = "datom_store_credentials_form", call = NULL
    )
  }
  # datom calls it with no arguments: refuse one with an argument that has no
  # default now, rather than at the first request, where the failure would
  # read as a login problem.
  required <- if (is.function(credentials)) {
    f <- formals(credentials)
    names(f)[vapply(f, function(v) identical(v, quote(expr = )), logical(1)) &
               names(f) != "..."]
  }
  if (!is.null(credentials) && (!is.function(credentials) || length(required) > 0L)) {
    cli::cli_abort(
      c("{.arg credentials} must be a function that takes no arguments.", forms),
      class = "datom_store_credentials_form", call = NULL
    )
  }
  invisible(NULL)
}


# The keys form's argument checks, shared by both S3 constructors.
.datom_check_store_keys <- function(access_key, secret_key, session_token) {
  if (!is.character(access_key) || length(access_key) != 1L ||
      is.na(access_key) || !nzchar(access_key)) {
    cli::cli_abort("{.arg access_key} must be a single non-empty string.", call = NULL)
  }
  if (!is.character(secret_key) || length(secret_key) != 1L ||
      is.na(secret_key) || !nzchar(secret_key)) {
    cli::cli_abort("{.arg secret_key} must be a single non-empty string.", call = NULL)
  }
  if (!is.null(session_token)) {
    if (!is.character(session_token) || length(session_token) != 1L ||
        is.na(session_token) || !nzchar(session_token)) {
      cli::cli_abort("{.arg session_token} must be a single non-empty string or NULL.",
                     call = NULL)
    }
  }
  invisible(NULL)
}


#' Check if Object is an S3 Store Component
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @export
#'
#' @examples
#' s3 <- datom_store_s3(
#'   bucket = "my-datom-bucket",
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
#'   validate = FALSE
#' )
#' is_datom_store_s3(s3)
#' is_datom_store_s3("not a store")
is_datom_store_s3 <- function(x) {
  inherits(x, "datom_store_s3")
}


#' Print an S3 Store Component
#'
#' Displays store configuration with masked secrets.
#'
#' @param x A `datom_store_s3` object.
#' @param ... Ignored.
#' @return Invisible `x`.
#' @export
#'
#' @examples
#' s3 <- datom_store_s3(
#'   bucket = "my-datom-bucket",
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
#'   validate = FALSE
#' )
#' print(s3)
print.datom_store_s3 <- function(x, ...) {
  cli::cli_h3("datom S3 store component")
  cli::cli_ul()
  cli::cli_li("Bucket: {.val {x$bucket}}")

  if (!is.null(x$prefix)) {
    cli::cli_li("Prefix: {.val {x$prefix}}")
  }

  cli::cli_li("Region: {.val {x$region}}")
  if (!is.null(x$endpoint)) {
    cli::cli_li("Endpoint: {.val {x$endpoint}}")
  }
  .datom_print_store_credentials(x)
  cli::cli_li("Validated: {.val {x$validated}}")
  cli::cli_end()
  invisible(x)
}


# The credential lines of an S3 component's print: masked keys, or a note that
# they come from a function.
.datom_print_store_credentials <- function(x) {
  if (!is.null(x$cred_id)) {
    cli::cli_li("Credentials: from a function")
    return(invisible(NULL))
  }
  cli::cli_li("Access key: {.val {(.datom_mask_secret(x$access_key))}}")
  cli::cli_li("Secret key: {.val {(.datom_mask_secret(x$secret_key, reveal_prefix = FALSE))}}")
  if (!is.null(x$session_token)) {
    cli::cli_li("Session token: {.val {(.datom_mask_secret(x$session_token, reveal_prefix = FALSE))}}")
  }
  invisible(NULL)
}


# --- datom_store_s3_creds: credentials-only S3 component constructor ---------

#' Create a Credentials-Only S3 Store Component
#'
#' Constructs an S3 store component that carries only AWS credentials -- no
#' bucket, prefix, or region. The data location is resolved at connection time
#' from `ref.json` stored in the governance repo. This is the recommended
#' construction style for readers when a governance store is in place.
#'
#' A `datom_store_s3_creds` component **must** be paired with a governance
#' component inside `datom_store()`. Attempting to create a composite store
#' without governance will abort with a clear message.
#'
#' Give the credentials as `credentials`, a function that returns them, or as
#' `access_key` and `secret_key`; never both. The function works as in
#' [datom_store_s3()] (see "Credentials" and "When credentials run out or
#' leak" there), except that it is first called at the first request: this
#' component has no bucket to check. It takes no `endpoint`: everything about
#' where the data lives comes from `ref.json`.
#'
#' @param access_key AWS access key ID. Leave out when you give `credentials`.
#' @param secret_key AWS secret access key. Leave out when you give
#'   `credentials`.
#' @param session_token Optional AWS session token (for temporary credentials).
#' @param credentials A function that takes no arguments and returns the keys;
#'   see [datom_store_s3()]. `NULL` (the default) to give `access_key` and
#'   `secret_key` instead.
#'
#' @return A `datom_store_s3_creds` object.
#' @export
#'
#' @examples
#' creds <- datom_store_s3_creds(
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
#' )
#' creds
#' is_datom_store_s3_creds(creds)
datom_store_s3_creds <- function(access_key,
                                 secret_key,
                                 session_token = NULL,
                                 credentials = NULL) {
  .datom_check_cred_form(
    credentials,
    keys_given = !missing(access_key) || !missing(secret_key) || !is.null(session_token),
    fn = "datom_store_s3_creds"
  )
  # Function form: an id, and no call. This component has no bucket to check,
  # so the function is first called at the first storage request.
  if (!is.null(credentials)) {
    return(structure(
      list(cred_id = .datom_cred_new_id(), credentials = credentials),
      class = "datom_store_s3_creds"
    ))
  }
  .datom_check_store_keys(access_key, secret_key, session_token)
  structure(
    list(
      access_key    = access_key,
      secret_key    = secret_key,
      session_token = session_token
    ),
    class = "datom_store_s3_creds"
  )
}


#' Check if Object is a Credentials-Only S3 Store Component
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @export
#'
#' @examples
#' creds <- datom_store_s3_creds(
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
#' )
#' is_datom_store_s3_creds(creds)
#' is_datom_store_s3_creds("not a store")
is_datom_store_s3_creds <- function(x) {
  inherits(x, "datom_store_s3_creds")
}


#' Print a Credentials-Only S3 Store Component
#'
#' Displays masked credentials and a note that location is resolved from
#' ref.json at connection time.
#'
#' @param x A `datom_store_s3_creds` object.
#' @param ... Ignored.
#' @return Invisible `x`.
#' @export
#'
#' @examples
#' creds <- datom_store_s3_creds(
#'   access_key = "AKIAIOSFODNN7EXAMPLE",
#'   secret_key = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
#' )
#' print(creds)
print.datom_store_s3_creds <- function(x, ...) {
  cli::cli_h3("datom S3 credentials-only store component")
  cli::cli_ul()
  cli::cli_li("Bucket / prefix / region: {.emph <resolved from ref.json>}")
  .datom_print_store_credentials(x)
  cli::cli_end()
  invisible(x)
}


# --- datom_store_local: local filesystem component constructor ----------------

#' Create a Local Filesystem Store Component
#'
#' Constructs a validated local filesystem storage component for use as either
#' the governance or data component of a `datom_store`. Validates that the path
#' exists (or is creatable) and is writable.
#'
#' A data file is stored only if nothing is stored at its key yet: it is copied
#' under a temporary name beginning with `.` and ending in `.tmp`, beside the
#' final key, then hard-linked into place, and the temporary name removed. A
#' crash in between can leave that temporary file. Readers never see it, and
#' [datom_storage_copy()] and [datom_storage_verify()] skip it, though
#' [datom_storage_list()] shows it; it takes space only if the crash came
#' mid-copy. On a file system without hard links the file is checked for, then
#' moved into place, so two writers storing the same new content at the same
#' moment can replace each other's file, and reads of one of the two versions
#' are then refused by the hash check.
#'
#' @param path Directory path for the store root.
#' @param prefix Key prefix within the root (e.g., `"project/"`). NULL for no
#'   prefix.
#' @param validate If `TRUE` (default), validate that `path` exists and is
#'   writable. Set to `FALSE` for tests or deferred creation.
#'
#' @return A `datom_store_local` object.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#' store <- datom_store_local(path = tmp, validate = TRUE)
#' store
#' is_datom_store_local(store)
#' unlink(tmp, recursive = TRUE)
datom_store_local <- function(path,
                              prefix = NULL,
                              validate = TRUE) {

  # --- Structural validation --------------------------------------------------
  if (!is.character(path) || length(path) != 1L ||
      is.na(path) || !nzchar(path)) {
    cli::cli_abort("{.arg path} must be a single non-empty string.")
  }

  if (!is.null(prefix)) {
    if (!is.character(prefix) || length(prefix) != 1L || is.na(prefix)) {
      cli::cli_abort("{.arg prefix} must be a single string or NULL.")
    }
  }

  # Normalize the path
  path <- fs::path_abs(path)

  # --- Directory validation ---------------------------------------------------
  if (isTRUE(validate)) {
    if (!fs::dir_exists(path)) {
      # Try to create it
      tryCatch({
        fs::dir_create(path, recurse = TRUE)
        cli::cli_alert_info("Created store directory {.path {path}}.")
      }, error = function(e) {
        cli::cli_abort(c(
          "Store directory {.path {path}} does not exist and could not be created.",
          "i" = "Underlying error: {conditionMessage(e)}"
        ), parent = e)
      })
    }

    # Check writable
    if (!fs::file_access(path, mode = "write")) {
      cli::cli_abort(c(
        "Store directory {.path {path}} is not writable.",
        "i" = "Check filesystem permissions."
      ))
    }
  }

  structure(
    list(
      path = as.character(path),
      prefix = prefix,
      validated = isTRUE(validate)
    ),
    class = "datom_store_local"
  )
}


#' Check if Object is a Local Store Component
#'
#' @param x Object to test.
#' @return TRUE or FALSE.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#' store <- datom_store_local(path = tmp, validate = TRUE)
#' is_datom_store_local(store)
#' is_datom_store_local("not a store")
#' unlink(tmp, recursive = TRUE)
is_datom_store_local <- function(x) {
  inherits(x, "datom_store_local")
}


#' Print a Local Store Component
#'
#' Displays store configuration.
#'
#' @param x A `datom_store_local` object.
#' @param ... Ignored.
#' @return Invisible `x`.
#' @export
#'
#' @examples
#' tmp <- tempfile("datom_store_")
#' store <- datom_store_local(path = tmp, validate = TRUE)
#' print(store)
#' unlink(tmp, recursive = TRUE)
print.datom_store_local <- function(x, ...) {
  cli::cli_h3("datom local store component")
  cli::cli_ul()
  cli::cli_li("Path: {.path {x$path}}")

  if (!is.null(x$prefix)) {
    cli::cli_li("Prefix: {.val {x$prefix}}")
  }

  cli::cli_li("Validated: {.val {x$validated}}")
  cli::cli_end()
  invisible(x)
}


# --- Internal helpers ---------------------------------------------------------

#' Mask a Secret for Display
#'
#' By default shows the first 4 characters followed by `****`. That prefix is
#' fine for GitHub PATs (the `ghp_`/`github_pat_` prefix is a public type tag),
#' but for AWS secret access keys and session tokens the first characters are
#' real entropy -- pass `reveal_prefix = FALSE` to mask them fully.
#'
#' @param secret A string.
#' @param reveal_prefix If `TRUE` (default), reveal the first 4 characters. If
#'   `FALSE`, mask the whole secret (no characters revealed).
#' @return Masked string.
#' @keywords internal
.datom_mask_secret <- function(secret, reveal_prefix = TRUE) {
  if (is.null(secret) || !nzchar(secret)) return("(not set)")
  if (!isTRUE(reveal_prefix)) return("****")
  n <- nchar(secret)
  if (n <= 4L) return("****")
  paste0(substr(secret, 1L, 4L), "****")
}


#' Validate S3 Store Connectivity
#'
#' Checks bucket access via HeadBucket. This validates both credentials and
#' bucket existence/permissions in a single call.
#'
#' Takes a client built by [.datom_s3_client()] rather than building its own,
#' so the bucket check goes to the store's address like every other request
#' (it used to pass paws no address at all, leaving paws to read one from the
#' machine), and comes under the test suite's egress guard.
#'
#' @param client A paws S3 client.
#' @param bucket Bucket name.
#' @return Invisible TRUE on success.
#' @keywords internal
.datom_validate_s3_store <- function(client, bucket) {
  # --- HeadBucket (validates credentials + bucket access) ---------------------
  tryCatch({
    client$head_bucket(Bucket = bucket)
  }, error = function(e) {
    msg <- conditionMessage(e)
    if (grepl("403|Forbidden|AccessDenied", msg)) {
      cli::cli_abort(c(
        "AWS credentials are invalid or lack access to bucket {.val {bucket}}.",
        "x" = "HeadBucket returned 403 / Access Denied.",
        "i" = "Check {.arg access_key}, {.arg secret_key}, and IAM permissions."
      ), parent = e)
    } else if (grepl("404|NoSuchBucket|NotFound", msg)) {
      cli::cli_abort(c(
        "Bucket {.val {bucket}} does not exist.",
        "x" = "HeadBucket returned 404 / Not Found.",
        "i" = "Create the bucket first or check the bucket name."
      ), parent = e)
    } else {
      cli::cli_abort(c(
        "Failed to verify access to bucket {.val {bucket}}.",
        "i" = "Underlying error: {conditionMessage(e)}"
      ), parent = e)
    }
  })

  invisible(TRUE)
}

#' Build a Store-Constructor Snippet for a Component
#'
#' Renders a copy/paste `datom_store_local(...)` or `datom_store_s3(...)` call
#' string for a store component, for embedding in a generated README. Secrets
#' are shown as placeholders.
#'
#' @param component A store component (`datom_store_local`, `datom_store_s3`,
#'   or `datom_store_s3_creds`).
#' @return Character scalar — an R constructor call as text.
#' @keywords internal
.datom_store_constructor_snippet <- function(component) {
  backend <- .datom_store_backend(component)
  prefix  <- component$prefix
  prefix_code <- if (is.null(prefix)) "NULL" else paste0('"', prefix, '"')

  if (backend == "local") {
    return(paste0('datom_store_local("', .datom_store_root(component), '", ',
                  prefix_code, ')'))
  }

  # s3 / s3_creds
  keys_code <- if (is.null(component$cred_id)) {
    'access_key = "...", secret_key = "..."'
  } else {
    "credentials = my_credentials"
  }
  if (inherits(component, "datom_store_s3_creds")) {
    return(paste0("datom_store_s3_creds(", keys_code, ")"))
  }

  region <- .datom_store_region(component) %||% "us-east-1"
  endpoint_code <- if (is.null(component$endpoint)) "" else {
    paste0(', endpoint = "', component$endpoint, '"')
  }
  paste0('datom_store_s3("', .datom_store_root(component), '", ', prefix_code,
         ', "', region, '", ', keys_code, endpoint_code, ')')
}
