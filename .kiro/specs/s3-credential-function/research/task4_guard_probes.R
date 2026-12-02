# Guard probes for the s3-credential-function spec, task 4 (the writer floor:
# a fixed 0.3.0, written at init and by the repoint, checked by every
# datom_repo_* command that commits or pushes). Each probe applies one
# deliberate edit to R/, runs the named test files in a fresh R process,
# records what reddened, and restores the files from a backup taken once. Run
# from the repo root on the tree of task 4's commit; each edit must match
# exactly once and the harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task4_guard_probes.R
# Copied from task3_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/repo.R", "R/conn.R", "R/forward-compat.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task4-probe-pristine")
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
  rp <- "R/repo.R"
  cn <- "R/conn.R"
  fc <- "R/forward-compat.R"
  own <- "^(writer-floor|conn)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(fc,
      "  if (isTRUE(pull)) .datom_git_pull(conn$path, pat = conn$github_pat)",
      "  # probe control: a comment changes nothing\n  if (isTRUE(pull)) .datom_git_pull(conn$path, pat = conn$github_pat)")),
    # The four gate calls, one at a time.
    gate_set_data_store = list(filter = own, edit = function() sub1(rp,
      "file read is the pulled one.\n  .datom_writer_floor_gate(conn)",
      "file read is the pulled one.")),
    gate_attach_governance = list(filter = own, edit = function() sub1(rp,
      "writes no data (decision 19).\n  .datom_writer_floor_gate(conn)",
      "writes no data (decision 19).")),
    gate_commit = list(filter = own, edit = function() sub1(rp,
      "  .datom_writer_floor_gate(conn, pull = isTRUE(push))",
      "")),
    gate_push = list(filter = own, edit = function() sub1(rp,
      "cannot raise the floor (decision 19).\n  .datom_writer_floor_gate(conn)",
      "cannot raise the floor (decision 19).")),
    # The gate's pull: gone, so a teammate's floor no longer binds.
    gate_pull = list(filter = own, edit = function() sub1(fc,
      "  if (isTRUE(pull)) .datom_git_pull(conn$path, pat = conn$github_pat)\n",
      "")),
    # datom_repo_commit(push = FALSE) pulls after all.
    commit_no_push_pulls = list(filter = own, edit = function() sub1(rp,
      ".datom_writer_floor_gate(conn, pull = isTRUE(push))",
      ".datom_writer_floor_gate(conn, pull = TRUE)")),
    # The never-lower rule: any parsed floor is replaced.
    never_lower = list(filter = own, edit = function() sub1(fc,
      "parsed < as.package_version(.datom_min_writer_version)",
      "TRUE")),
    # The repoint's raise: gone.
    repoint_raises = list(filter = own, edit = function() sub1(rp,
      "  cfg <- .datom_floor_raised(cfg)\n",
      "")),
    # Init's write: gone.
    init_writes = list(filter = own, edit = function() sub1(cn,
      "    min_writer_version = .datom_min_writer_version,\n",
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
