# Guard probes for the s3-credential-function spec, task 9 (the sweep). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 9's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/task9_guard_probes.R
# Copied from task8_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/heal.R", "R/query.R", "tests/testthat/test-credential-sweep.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task9-probe-pristine")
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
  hl <- "R/heal.R"
  qy <- "R/query.R"
  sw <- "tests/testthat/test-credential-sweep.R"
  own <- "^credential-sweep$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(qy,
      "    error = function(e) {\n      .datom_pass_credentials(e)\n      cli::cli_abort(",
      "    error = function(e) {\n      # probe control: a comment changes nothing\n      .datom_pass_credentials(e)\n      cli::cli_abort(")),
    # One handler's pass-on line removed: the stored-manifest check, which
    # every write reaches.
    pass_line_stored_manifest = list(filter = own, edit = function() sub1(hl,
      "  present <- tryCatch(.datom_storage_exists(conn, key), error = function(e) {\n    .datom_pass_credentials(e)\n",
      "  present <- tryCatch(.datom_storage_exists(conn, key), error = function(e) {\n")),
    # One in a read: datom_history()'s.
    pass_line_history = list(filter = own, edit = function() sub1(qy,
      "    error = function(e) {\n      .datom_pass_credentials(e)\n      cli::cli_abort(",
      "    error = function(e) {\n      cli::cli_abort(")),
    # The list check: one command dropped from the sweep.
    list_drops_one = list(filter = own, edit = function() sub1(sw,
      "  datom_history = function(fx) function() datom_history(fx$conn, \"dm\"),\n",
      ""))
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
