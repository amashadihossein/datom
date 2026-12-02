# Guard probes for the s3-credential-function spec, task 3 (writes need
# governance and the data repo to agree; connecting warns; readers are told).
# Each probe applies one deliberate edit to R/, runs the named test files in a
# fresh R process, records what reddened, and restores the files from a backup
# taken once. Run from the repo root on the tree of task 3's commit; each edit
# must match exactly once and the harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task3_guard_probes.R
# Copied from task2_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/ref.R", "R/conn.R", "R/forward-compat.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task3-probe-pristine")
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
  rf <- "R/ref.R"
  fc <- "R/forward-compat.R"
  own <- "^(location-agrees|conn|ref)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(rf,
      "  conn_location <- .datom_conn_location(conn)",
      "  # probe control: a comment changes nothing\n  conn_location <- .datom_conn_location(conn)")),
    # The call in the entry check: gone.
    entry_check_call = list(filter = own, edit = function() sub1(fc,
      "  if (!is.null(conn$gov_root)) .datom_check_location_agrees(conn)\n",
      "")),
    # The comparison with the connection: dropped.
    compare_conn = list(filter = own, edit = function() sub1(rf,
      "  diffs <- .datom_location_diff(ref_location, conn_location,\n                                c(\"ref.json\", \"connection\"))",
      "  diffs <- character()")),
    # The comparison with project.yaml: dropped.
    compare_yaml = list(filter = own, edit = function() sub1(rf,
      "  if (!is.null(recorded)) {\n    diffs <- c(diffs,",
      "  if (FALSE) {\n    diffs <- c(diffs,")),
    # The stop when ref.json cannot be read: carry on with no check.
    unreadable_stops = list(filter = own, edit = function() sub1(rf,
      "    .datom_resolve_ref(.datom_conn_for(conn, \"gov\"), conn$project_name),\n    error = function(e) {\n      cli::cli_abort(",
      "    .datom_resolve_ref(.datom_conn_for(conn, \"gov\"), conn$project_name),\n    error = function(e) {\n      return(invisible(TRUE)); cli::cli_abort(")),
    # The warning at connect in place of the stop: back to a stop.
    warn_not_stop = list(filter = own, edit = function() sub1(rf,
      "  cli::cli_warn(\n    c(\n      \"ref.json and project.yaml name different data locations, even after git pull.\",",
      "  cli::cli_abort(\n    c(\n      \"ref.json and project.yaml name different data locations, even after git pull.\",")),
    # The reader message's rule: standard AWS too.
    message_standard_aws = list(filter = own, edit = function() sub1(rf,
      "  if (standard_aws) return(invisible(NULL))",
      "")),
    # The reader message's rule: the caller's own store too.
    message_own_store = list(filter = own, edit = function() sub1(rf,
      "  if (!is_datom_store_s3_creds(store_data) &&\n      .datom_location_same(ref_location, .datom_location_record(store_data))) {\n    return(invisible(NULL))\n  }\n  root <- ref_location$root",
      "  root <- ref_location$root")),
    # The reader's migrated warning naming every field: the bucket only, as before.
    reader_warning_fields = list(filter = own, edit = function() sub1(rf,
      "    diff <- .datom_location_diff(ref_location, .datom_location_record(store$data),\n                                 c(\"ref.json\", \"your store\"))",
      "    diff <- paste0(\"ref.json points to \", ref_location$root)"))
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
