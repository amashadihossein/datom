# A credential failure reaches the caller as itself (R2.7, R5.7; design section 5).
#
# The code-reading test: reads datom's own functions in the loaded namespace,
# marks every function that can reach .datom_cred_call() (the one place datom
# calls a store's credential function), and fails on, around code that can
# reach it:
#   * any purrr:: call, except the verbs checked to pass an error through
#     unchanged; the rest (map() and its kin, safely(), possibly(), ...)
#     re-raise or capture it, so the caller would see a purrr error with the
#     credential failure only as its cause, or nothing;
#   * a handler of tryCatch(), withCallingHandlers() or rlang::try_fetch() for
#     any class a credential failure carries (error, condition, rlang_error,
#     datom_credentials_error, ...) that does not start with
#     .datom_pass_credentials(e); and a tryCatch() whose `error =` handler is
#     not the last listed;
#   * a try(), which swallows every error.
# Fail-closed: a new catching form inside purrr is caught without editing the
# list, and the classes come from a real credential failure.
# It over-reports rather than under-reports: a call that reaches the function
# only on some branch counts. A false alarm is fixed by the harmless safe form.
# Blind spot: a function passed in as an argument; the sweep (task 9) covers
# those paths.
ch_ns_functions <- function() {
  ns <- asNamespace("datom")
  names_all <- ls(ns, all.names = TRUE)
  fns <- Filter(function(n) is.function(get(n, envir = ns)), names_all)
  list(ns = ns, fns = fns)
}
# Every function in the namespace that can reach .datom_cred_call().
ch_reaching <- function(env = ch_ns_functions()) {
  ns <- env$ns
  fns <- env$fns
  calls_of <- function(f) {
    g <- tryCatch(codetools::findGlobals(f, merge = TRUE), error = function(e) character())
    intersect(g, fns)
  }
  graph <- lapply(stats::setNames(fns, fns), function(n) calls_of(get(n, envir = ns)))
  reaches <- stats::setNames(fns == ".datom_cred_call", fns)
  repeat {
    before <- sum(reaches)
    reaches <- vapply(fns, function(n) reaches[[n]] || any(reaches[graph[[n]]]), logical(1))
    if (sum(reaches) == before) break
  }
  reaches
}
# The purrr verbs checked to pass an error from the function they call through
# unchanged (purrr 1.2.1, 2026-12-03). Every other purrr:: call around code
# that can reach the credential function is flagged. Add a verb here only
# after checking it.
ch_purrr_pass_through <- c("reduce", "accumulate", "detect", "some")
# Every class a credential failure carries, taken from a real one, so a
# handler for any of them is held to the rule.
ch_cred_classes <- function() {
  e <- tryCatch(.datom_cred_call(function() stop("x")), error = function(e) e)
  class(e)
}
ch_catchers <- c("tryCatch", "withCallingHandlers", "try_fetch")
# Whether an expression can reach a marked function: the names it mentions.
ch_expr_reaches <- function(expr, reaches) {
  nms <- intersect(all.names(expr), names(reaches))
  any(reaches[nms])
}
# Whether a handler starts with the pass-on line.
ch_handler_passes <- function(handler) {
  if (!is.call(handler) || !identical(handler[[1L]], as.name("function"))) return(FALSE)
  if (!length(handler[[2L]])) return(FALSE)
  arg <- names(handler[[2L]])[[1L]]
  body <- handler[[3L]]
  first <- if (is.call(body) && identical(body[[1L]], as.name("{"))) {
    if (length(body) < 2L) return(FALSE)
    body[[2L]]
  } else {
    body
  }
  is.call(first) && identical(first[[1L]], as.name(".datom_pass_credentials")) &&
    length(first) >= 2L && identical(first[[2L]], as.name(arg))
}
# Every unsafe loop, handler and try() in datom, one row each.
ch_offenders <- function() {
  env <- ch_ns_functions()
  reaches <- ch_reaching(env)
  cred_classes <- ch_cred_classes()
  rows <- list()
  add <- function(owner, kind, detail) {
    rows[[length(rows) + 1L]] <<- data.frame(
      function_name = owner, kind = kind, detail = detail, stringsAsFactors = FALSE
    )
  }
  walk_ast <- function(e, owner) {
    if (!is.call(e)) return(invisible(NULL))
    head <- e[[1L]]
    args <- as.list(e)[-1L]
    if (is.call(head) && identical(head[[1L]], as.name("::")) &&
        identical(as.character(head[[2L]]), "purrr") &&
        !as.character(head[[3L]]) %in% ch_purrr_pass_through) {
      if (ch_expr_reaches(e, reaches)) add(owner, "purrr call", as.character(head[[3L]]))
    }
    head_name <- if (is.name(head)) as.character(head) else if (is.call(head) &&
      identical(head[[1L]], as.name("::"))) as.character(head[[3L]]) else ""
    if (head_name %in% ch_catchers) {
      nms <- names(args) %||% rep("", length(args))
      handler_at <- which(nms %in% cred_classes)
      body_at <- which(!nzchar(nms) | nms == "expr")
      guarded <- if (length(body_at)) args[[body_at[[1L]]]] else NULL
      if (length(handler_at) && !is.null(guarded) && ch_expr_reaches(guarded, reaches)) {
        for (h in handler_at) {
          if (!ch_handler_passes(args[[h]])) {
            add(owner, head_name, paste0(nms[[h]], " = handler does not pass it on"))
          }
        }
        handler_names <- nms[nzchar(nms) & !nms %in% c("expr", "finally")]
        if (identical(head_name, "tryCatch") && "error" %in% handler_names &&
            !identical(utils::tail(handler_names, 1L), "error")) {
          add(owner, "tryCatch", "error = is not the last handler")
        }
      }
    }
    if (identical(head_name, "try") && length(args) &&
        ch_expr_reaches(args[[1L]], reaches)) {
      add(owner, "try", "swallows every error")
    }
    parts <- as.list(e)
    for (i in seq_along(parts)) {
      # An empty argument, as in x[, 1], is the missing symbol: skip it.
      if (identical(parts[[i]], quote(expr = ))) next
      if (is.call(parts[[i]])) walk_ast(parts[[i]], owner)
    }
    invisible(NULL)
  }
  for (n in env$fns) walk_ast(body(get(n, envir = env$ns)), n)
  if (!length(rows)) {
    return(data.frame(function_name = character(), kind = character(), detail = character()))
  }
  out <- unique(do.call(rbind, rows))
  out[order(out$function_name, out$kind), , drop = FALSE]
}
test_that("no loop or handler can relabel, warn about or swallow a credential failure (R5.7, s3cf AC14)", {
  skip_on_cran()
  # covr rewrites every function to count the lines that run, so under coverage
  # a handler's first statement is covr's counter, not the pass-on line.
  skip_on_covr()
  skip_if_not_installed("codetools")
  offenders <- ch_offenders()
  expect_identical(
    paste(offenders$function_name, offenders$kind, offenders$detail, sep = ": "),
    character()
  )
})
test_that("the code-reading test marks the paths that reach the credential function", {
  skip_on_cran()
  skip_if_not_installed("codetools")
  reaches <- ch_reaching()
  expect_true(all(reaches[c(".datom_cred_call", ".datom_cred_keys", ".datom_s3_get_client",
                             ".datom_s3_read_json", ".datom_storage_read_json",
                             "datom_store_s3", "datom_read", "datom_write")]))
  expect_false(reaches[[".datom_location_same"]])
})
test_that("the code-reading test's handler rule accepts only the pass-on line first", {
  expect_true(ch_handler_passes(quote(function(e) {
    .datom_pass_credentials(e)
    NULL
  })))
  expect_true(ch_handler_passes(quote(function(err) .datom_pass_credentials(err))))
  expect_true(ch_handler_passes(quote(function(e) {
    .datom_pass_credentials(e, on_pass = report)
    NULL
  })))
  expect_false(ch_handler_passes(quote(function(e) .datom_pass_credentials(x))))
  expect_false(ch_handler_passes(quote(function(e) NULL)))
  expect_false(ch_handler_passes(quote(function(e) {
    msg <- conditionMessage(e)
    .datom_pass_credentials(e)
  })))
  expect_false(ch_handler_passes(quote(identity)))
})
# --- what a command does on a credential failure --------------------------------
# A credential failure as the real labeller builds it.
ch_cred_failure <- function() {
  tryCatch(.datom_cred_call(function() stop("session expired")), error = function(e) e)
}
test_that("the pass-on helper raises a credential failure again, unchanged, and ignores others", {
  e <- ch_cred_failure()
  expect_s3_class(e, "datom_credentials_failed")
  got <- tryCatch(.datom_pass_credentials(e), error = function(x) x)
  expect_identical(got, e)
  expect_null(.datom_pass_credentials(simpleError("other")))
  ran <- FALSE
  try(.datom_pass_credentials(e, on_pass = function() ran <<- TRUE), silent = TRUE)
  expect_true(ran)
  ran <- FALSE
  .datom_pass_credentials(simpleError("other"), on_pass = function() ran <<- TRUE)
  expect_false(ran)
})
test_that("a publish stops at the first artifact on a credential failure", {
  e <- ch_cred_failure()
  calls <- 0L
  local_mocked_bindings(
    .datom_git_ahead = function(...) 0L,
    .datom_publish_documents = function(conn, nm, commit_sha) {
      calls <<- calls + 1L
      stop(e)
    }
  )
  conn <- mock_datom_conn(list())
  expect_error(.datom_publish_artifacts(conn, c("a", "b", "c")),
               class = "datom_credentials_failed", inherit = FALSE)
  expect_identical(calls, 1L)
  expect_error(.datom_publish_artifacts(conn, c("a", "b"), on_failure = "return"),
               class = "datom_credentials_failed", inherit = FALSE)
})
test_that("datom_sync() says what it synced and what it did not attempt, then passes the failure on", {
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  fs::dir_create(input)
  for (nm in c("t1", "t2", "t3")) {
    utils::write.csv(data.frame(id = 1:3), file.path(input, paste0(nm, ".csv")),
                     row.names = FALSE)
  }
  e <- ch_cred_failure()
  real_write <- get("datom_write", envir = asNamespace("datom"))
  local_mocked_bindings(
    datom_write = function(conn, data = NULL, name = NULL, ...) {
      if (identical(name, "t2")) stop(e)
      real_write(conn, data = data, name = name, ...)
    }
  )
  scan <- suppressMessages(datom_sync_manifest(fx$conn))
  expect_identical(scan$name, c("t1", "t2", "t3"))
  notes <- character()
  err <- expect_error(
    withCallingHandlers(
      datom_sync(fx$conn, scan),
      message = function(m) {
        if (inherits(m, "datom_sync_credentials_stopped")) {
          notes <<- c(notes, gsub("\\s+", " ", cli::ansi_strip(conditionMessage(m))))
        }
        invokeRestart("muffleMessage")
      }
    ),
    class = "datom_credentials_failed", inherit = FALSE
  )
  expect_identical(err, e)
  expect_length(notes, 1L)
  expect_match(notes, "Stopped the sync at \"t2\": the credential function failed.", fixed = TRUE)
  expect_match(notes, "Synced: \"t1\".", fixed = TRUE)
  expect_match(notes, "Not attempted: \"t3\".", fixed = TRUE)
})
