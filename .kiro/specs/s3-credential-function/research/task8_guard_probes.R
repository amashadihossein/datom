# Guard probes for the s3-credential-function spec, task 8 (a credential
# failure reaches the caller as itself). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 8's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/task8_guard_probes.R
# Copied from task6_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/heal.R", "R/projects.R", "R/sync.R", "R/credentials.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task8-probe-pristine")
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
  pj <- "R/projects.R"
  sy <- "R/sync.R"
  cr <- "R/credentials.R"
  own <- "^credential-handlers$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(pj,
      "  rows <- lapply(names, function(nm) {",
      "  # probe control: a comment changes nothing\n  rows <- lapply(names, function(nm) {")),
    # One pass-on line removed: the stored-manifest check.
    pass_line_stored_manifest = list(filter = own, edit = function() sub1(hl,
      "  present <- tryCatch(.datom_storage_exists(conn, key), error = function(e) {\n    .datom_pass_credentials(e)\n",
      "  present <- tryCatch(.datom_storage_exists(conn, key), error = function(e) {\n")),
    # The publish loop's pass-on line removed.
    pass_line_publish = list(filter = own, edit = function() sub1(hl,
      "      error = function(e) {\n        .datom_pass_credentials(e)\n        list(error = e)",
      "      error = function(e) {\n        list(error = e)")),
    # One lapply() turned back into purrr::map().
    lapply_projects = list(filter = own, edit = function() sub1(pj,
      "  rows <- lapply(names, function(nm) {",
      "  rows <- purrr::map(names, function(nm) {")),
    # The sync's report-then-pass removed.
    pass_line_sync = list(filter = own, edit = function() sub1(sy,
      "      .datom_pass_credentials(\n        e, on_pass = function() .datom_inform_sync_credentials(manifest, todo_idx, i)\n      )\n",
      "")),
    # The helper's raise turned into a no-op.
    helper_raises = list(filter = own, edit = function() sub1(cr,
      "  if (is.function(on_pass)) on_pass()\n  stop(e)\n",
      "  if (is.function(on_pass)) on_pass()\n  invisible(NULL)\n"))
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
