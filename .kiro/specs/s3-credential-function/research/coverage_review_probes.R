# Guard probes asked for by the test coverage review before task 11 (of
# 0851341): seven guards whose tests existed but had not been watched going
# red. Each probe applies one deliberate edit to R/, runs its own test file in
# a fresh R process, records what reddened, and restores the files from a
# backup taken once. Each edit must match exactly once.
#   Rscript .kiro/specs/s3-credential-function/research/coverage_review_probes.R
# Copied from task8_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/store.R", "R/credentials.R", "R/conn.R", "R/read_write.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-coverage-probe-pristine")
  backup <- normalizePath(backup, mustWork = FALSE)
  if (!dir.exists(backup)) {
    for (f in files) parse(file.path(root, f))  # refuse a tree that does not parse
    dir.create(backup, recursive = TRUE)
    for (f in files) file.copy(file.path(root, f), file.path(backup, basename(f)))
  }
  restore <- function() {
    for (f in files) file.copy(file.path(backup, basename(f)), file.path(root, f), overwrite = TRUE)
  }
  restore()  # start from the pristine copy
  sub1 <- function(path, old, new) {
    txt <- paste(readLines(file.path(root, path), warn = FALSE), collapse = "\n")
    n <- lengths(regmatches(txt, gregexpr(old, txt, fixed = TRUE)))
    if (n != 1L) stop("edit for ", path, " matched ", n, " times: ", substr(old, 1, 60))
    writeLines(sub(old, new, txt, fixed = TRUE), file.path(root, path))
  }
  run_tests <- function(filter) {
    code <- sprintf(paste(
      "suppressMessages(devtools::load_all(quiet = TRUE));",
      "r <- as.data.frame(devtools::test(filter = '%s', reporter = 'silent', stop_on_failure = FALSE));",
      "bad <- unique(r$test[r$failed > 0 | r$error]);",
      "cat('RESULT failed=', sum(r$failed), ' error=', sum(r$error), ' nb=', sum(r$nb), ' :: ', paste(bad, collapse = ' | '), '\\n', sep = '')"
    ), filter)
    out <- system2(file.path(R.home("bin"), "Rscript"), c("-e", shQuote(code)),
                   stdout = TRUE, stderr = TRUE)
    line <- grep("^RESULT", out, value = TRUE)
    if (length(line) == 0L) paste("DID NOT RUN:", paste(utils::tail(out, 5), collapse = " / ")) else line
  }
  st <- "R/store.R"
  cr <- "R/credentials.R"
  cn <- "R/conn.R"
  rw <- "R/read_write.R"
  creds <- "^credentials$"
  sweep <- "^credential-sweep$"
  probes <- list(
    control = list(filter = creds, edit = function() sub1(cr,
      "  if (inherits(result, \"error\")) {",
      "  # probe control: a comment changes nothing\n  if (inherits(result, \"error\")) {")),
    # 1. The keys got inside the bucket check's handler, which rewords them.
    keys_inside_handler = list(filter = creds, edit = function() sub1(st,
      "      keys <- .datom_cred_keys(cred_id, credentials)",
      "      keys <- tryCatch(.datom_cred_keys(cred_id, credentials), error = function(e) {\n        cli::cli_abort(\"Failed to verify access to bucket.\", parent = e)\n      })")),
    # 2. The function's raw error let through, unlabelled.
    raw_error = list(filter = creds, edit = function() sub1(cr,
      "  if (inherits(result, \"error\")) {",
      "  if (inherits(result, \"error\")) stop(result)\n  if (FALSE) {")),
    # 3a. The function called at construction with validate = FALSE.
    call_at_construction = list(filter = creds, edit = function() sub1(st,
      "    if (isTRUE(validate)) {\n      keys <- .datom_cred_keys(cred_id, credentials)",
      "    .datom_cred_keys(cred_id, credentials)\n    if (isTRUE(validate)) {\n      keys <- .datom_cred_keys(cred_id, credentials)")),
    # 3b. The function called by datom_store_s3_creds().
    call_in_creds = list(filter = creds, edit = function() sub1(st,
      "      list(cred_id = .datom_cred_new_id(), credentials = credentials),",
      "      list(cred_id = .datom_cred_new_id(), credentials = credentials,\n           held = credentials()),")),
    # 4. The connection carries the held keys.
    keys_on_conn = list(filter = creds, edit = function() sub1(cn,
      "      session_token = data_store$session_token\n    )\n  }\n",
      "      session_token = data_store$session_token\n    )\n  } else if (backend == \"s3\") {\n    list(keys = get0(data_store$cred_id, envir = .datom_cred_registry))\n  }\n")),
    # 5. A write's re-run skips heal's publish.
    rerun_skips_publish = list(filter = sweep, edit = function() sub1(rw,
      "    .datom_heal_publish(conn, artifact = name)\n",
      "")),
    # 6. The connection drops its function.
    conn_drops_function = list(filter = creds, edit = function() sub1(cn,
      "    credentials   = if (backend == \"s3\") data_store$credentials,",
      "    credentials   = NULL,")),
    # 7. The client built at a fixed address, not the connection's.
    client_ignores_conn_address = list(filter = creds, edit = function() sub1(cr,
      "    region = conn$region %||% \"us-east-1\",\n    endpoint = conn$endpoint,",
      "    region = \"us-east-1\",\n    endpoint = NULL,"))
  )
  results <- character()
  for (nm in names(probes)) {
    restore()
    probes[[nm]]$edit()
    res <- run_tests(probes[[nm]]$filter)
    results[[nm]] <- res
    cat(sprintf("%-26s %s\n", nm, res))
  }
  restore()
  same <- all(vapply(files, function(f) {
    identical(readLines(file.path(root, f)), readLines(file.path(backup, basename(f))))
  }, logical(1)))
  cat("tree restored:", same, "\n")
  if (same) unlink(backup, recursive = TRUE)
  invisible(results)
}
main()
