# Credentials from a function: where the keys live, when the function is
# called, and the one way a storage request gets an S3 client.
#
# A store built with `credentials = <function>` holds the function and an id,
# never a key. The keys the function returns, and their expiry, live only in
# `.datom_cred_registry`, an environment inside datom's namespace. R never
# writes a namespace's environments when it saves a session or an object: it
# writes a reference to the namespace by name. So `saveRDS()`, `save.image()`
# and caches hold no key. No paws client is kept either: one is built for each
# request from the held keys and dropped with it.


#' Keys Held for Function-Built Stores
#'
#' Id -> a list of `access_key`, `secret_key`, `session_token` and
#' `expiration` (`POSIXct`, or `NULL` for keys that do not expire). Nothing
#' else is kept here.
#'
#' @keywords internal
.datom_cred_registry <- new.env(parent = emptyenv())


# The counter behind .datom_cred_new_id(), kept apart from the registry so the
# registry holds keys only.
.datom_cred_state <- new.env(parent = emptyenv())


#' How Close to Expiry Held Keys Are Renewed
#'
#' Keys with this many seconds or fewer left are renewed before the next
#' request (R2.3): 15 minutes, botocore's first refresh point, which also
#' absorbs a small error in the local clock.
#'
#' @keywords internal
.datom_cred_renew_secs <- 15 * 60


#' A New Credential Id, Unique Across R Sessions
#'
#' Built from the clock to the microsecond, the process id and a counter. No
#' random numbers, so the caller's random seed is untouched. It must not repeat
#' across sessions: a connection loaded from a saved session would otherwise
#' find keys that a different store filed under the same id in the new
#' session, and sign its requests with another account's keys.
#'
#' @return A string.
#' @keywords internal
.datom_cred_new_id <- function() {
  n <- (.datom_cred_state$counter %||% 0L) + 1L
  .datom_cred_state$counter <- n
  paste(
    format(Sys.time(), "%Y%m%dT%H%M%OS6", tz = "UTC"),
    Sys.getpid(),
    n,
    sep = "-"
  )
}


#' The Keys to Sign With, Renewed When Due
#'
#' The keys held under `id` when they never expire or have more than
#' [.datom_cred_renew_secs] left. Otherwise (none held, as in a fresh R or a
#' fresh-process worker, or too close to expiry) calls `fn` through
#' [.datom_cred_call()] and files the result under `id`.
#'
#' @param id The store's credential id.
#' @param fn The store's credential function.
#' @return A list of `access_key`, `secret_key`, `session_token`, `expiration`.
#' @keywords internal
.datom_cred_keys <- function(id, fn) {
  held <- get0(id, envir = .datom_cred_registry, inherits = FALSE)
  if (!is.null(held) && !.datom_cred_due(held$expiration)) return(held)
  keys <- .datom_cred_call(fn)
  assign(id, keys, envir = .datom_cred_registry)
  keys
}


# Whether keys with this expiry must be renewed before the next request.
.datom_cred_due <- function(expiration) {
  if (is.null(expiration)) return(FALSE)
  left <- as.numeric(difftime(expiration, Sys.time(), units = "secs"))
  left <= .datom_cred_renew_secs
}


#' Call the Credential Function
#'
#' With no arguments. An error it raises becomes `datom_credentials_failed`,
#' with the original attached as its parent; datom adds none of the
#' function's output to its own text (R2.5). The result is checked by
#' [.datom_check_cred_result()]. Both classes are also
#' `datom_credentials_error`, the class every handler passes on unchanged.
#'
#' @param fn The credential function.
#' @return The checked keys.
#' @keywords internal
.datom_cred_call <- function(fn) {
  result <- tryCatch(fn(), error = function(e) e)
  if (inherits(result, "error")) {
    cli::cli_abort(
      c(
        "The credential function failed.",
        "i" = "If you use single sign-on, log in again (for example \\
               {.code aws sso login}) and re-run the command; a re-run \\
               finishes whatever this one left unfinished."
      ),
      class = c("datom_credentials_failed", "datom_credentials_error"),
      parent = result
    )
  }
  .datom_check_cred_result(result)
}


#' Check What the Credential Function Returned
#'
#' R2.4: a named list with `access_key` and `secret_key` (single non-empty
#' strings), and optionally `session_token` (a single non-empty string) and
#' `expiration` (a `POSIXct`, or an ISO-8601 string with a time zone; absent or
#' `NULL` for keys that do not expire). A bare number is refused: it is
#' ambiguous, and paws would read it as milliseconds. Keys that have already
#' expired are refused. A refusal names the field and the problem, never a
#' value.
#'
#' @param x The function's result.
#' @return A list of `access_key`, `secret_key`, `session_token` and
#'   `expiration` (`POSIXct` or `NULL`).
#' @keywords internal
.datom_check_cred_result <- function(x) {
  refuse <- function(problem) {
    cli::cli_abort(
      c(
        "The credential function given to the store returned unusable credentials.",
        "x" = problem,
        "i" = "It must return a list with {.field access_key} and \\
               {.field secret_key}, and optionally {.field session_token} \\
               and {.field expiration}."
      ),
      class = c("datom_credentials_invalid", "datom_credentials_error"),
      call = NULL
    )
  }
  if (!is.list(x) || is.null(names(x)) || any(!nzchar(names(x)))) {
    refuse("It did not return a named list.")
  }
  single_string <- function(v) {
    is.character(v) && length(v) == 1L && !is.na(v) && nzchar(v)
  }
  for (field in c("access_key", "secret_key")) {
    if (is.null(x[[field]])) refuse(paste0("{.field ", field, "} is missing."))
    if (!single_string(x[[field]])) {
      refuse(paste0("{.field ", field, "} is not a single non-empty string."))
    }
  }
  # `[[` rather than `$` for every field: `$` matches a partial name on a
  # list, so a field named `session_token_v2` would be taken as the token.
  if (!is.null(x[["session_token"]]) && !single_string(x[["session_token"]])) {
    refuse("{.field session_token} is not a single non-empty string.")
  }
  expiration <- .datom_cred_expiration(x[["expiration"]], refuse)
  if (!is.null(expiration) && expiration <= Sys.time()) {
    refuse("{.field expiration} is in the past: the credentials have already expired.")
  }
  list(
    access_key = x[["access_key"]],
    secret_key = x[["secret_key"]],
    session_token = x[["session_token"]],
    expiration = expiration
  )
}


# `expiration` as POSIXct, or NULL when absent; refuses an unusable one.
.datom_cred_expiration <- function(value, refuse) {
  if (is.null(value)) return(NULL)
  if (inherits(value, "POSIXt")) {
    if (length(value) != 1L || is.na(value)) {
      refuse("{.field expiration} is not a single date-time.")
    }
    return(as.POSIXct(value))
  }
  if (is.numeric(value)) {
    refuse("{.field expiration} is a bare number; give a date-time or an \\
            ISO-8601 string with a time zone.")
  }
  if (!is.character(value) || length(value) != 1L || is.na(value)) {
    refuse("{.field expiration} is not a date-time or an ISO-8601 string.")
  }
  pattern <- paste0(
    "^([0-9]{4}-[0-9]{2}-[0-9]{2})[T ]([0-9]{2}:[0-9]{2}(:[0-9]{2}([.][0-9]+)?)?)",
    "(Z|[+-][0-9]{2}:?[0-9]{2})?$"
  )
  parts <- regmatches(value, regexec(pattern, value))[[1L]]
  if (length(parts) == 0L) {
    refuse("{.field expiration} could not be read as an ISO-8601 date-time.")
  }
  zone <- parts[[6L]]
  if (!nzchar(zone)) {
    refuse("{.field expiration} has no time zone; add {.val Z} or an offset \\
            such as {.val +00:00}.")
  }
  clock <- parts[[3L]]
  if (!nzchar(parts[[4L]])) clock <- paste0(clock, ":00")
  offset <- if (identical(zone, "Z")) "+0000" else sub(":", "", zone, fixed = TRUE)
  parsed <- as.POSIXct(
    paste0(parts[[2L]], "T", clock, offset),
    format = "%Y-%m-%dT%H:%M:%OS%z", tz = "UTC"
  )
  if (is.na(parsed)) {
    refuse("{.field expiration} could not be read as an ISO-8601 date-time.")
  }
  parsed
}


#' The S3 Client for One Storage Request
#'
#' Every request to S3 storage gets its client here, and nowhere else: no code
#' outside this function, the connection constructors and [.datom_conn_for()]
#' reads a connection's stored client.
#'
#' A connection with no credential id was built from keys: its client is
#' returned (the tests' fake clients take this path too). A function-built
#' connection holds no client: the keys come from [.datom_cred_keys()],
#' renewed when due, and a client is built from them for this request, at the
#' connection's own region and endpoint, through [.datom_s3_client()], the one
#' place a paws client is built. No expiry is given to paws, so datom alone
#' decides when to renew.
#'
#' Callers get the client **before** their `tryCatch()`, so a credential
#' failure reaches the caller as itself rather than reworded as a failed upload
#' or download.
#'
#' @param conn A `datom_conn` (or the scoped connection [.datom_conn_for()]
#'   returns).
#' @return A client, or `NULL` when a keys-form connection has none.
#' @keywords internal
.datom_s3_get_client <- function(conn) {
  if (is.null(conn$cred_id)) return(conn$client)
  keys <- .datom_cred_keys(conn$cred_id, conn$credentials)
  .datom_s3_client(
    keys$access_key, keys$secret_key,
    region = conn$region %||% "us-east-1",
    endpoint = conn$endpoint,
    session_token = keys$session_token
  )
}


#' Pass a Credential Failure On, Unchanged
#'
#' A credential failure is labelled where datom calls the store's function
#' ([.datom_cred_call()]), the one place the cause is known, and nothing
#' downstream may relabel it, turn it into a warning, or swallow it (R2.7).
#' Every `tryCatch()` around code that can reach the function calls this as
#' the **first line of its `error =` handler**:
#'
#' ```r
#' tryCatch(
#'   .datom_storage_read_json(conn, key),
#'   error = function(e) {
#'     .datom_pass_credentials(e)
#'     # ...the handling of any other error...
#'   }
#' )
#' ```
#'
#' It works because the `tryCatch()` has finished by the time its handler
#' runs, so the error raised again goes past it. **`error =` must stay the
#' last handler listed**: R nests the handlers of one `tryCatch()`, the last
#' listed outermost, so a handler listed after `error =` would catch what this
#' raises. And it must not be written as a separate
#' `datom_credentials_error =` handler beside `error =`, which `error =` then
#' catches and rewords. A test reads datom's code and fails on any handler or
#' `purrr` loop that breaks this rule (`test-credential-handlers.R`).
#'
#' Looks at `e` itself only, not its causes: a failure some other handler has
#' already reworded is that handler's bug, which the test catches.
#'
#' @param e The condition the handler caught.
#' @param on_pass Optional function with no arguments, run just before a
#'   credential failure is raised again (for a command that reports what it
#'   finished first, as `datom_sync()` does).
#' @return Invisibly `NULL` when `e` is not a credential failure; otherwise
#'   does not return.
#' @keywords internal
.datom_pass_credentials <- function(e, on_pass = NULL) {
  if (!inherits(e, "datom_credentials_error")) return(invisible(NULL))
  if (is.function(on_pass)) on_pass()
  stop(e)
}
