# Guard probes for the s3-credential-function spec, task 5 (writes raise the
# floor in their own commit; a leftover floor edit is put back at every pull).
# Each probe applies one deliberate edit to R/, runs the named test files in a
# fresh R process, records what reddened, and restores the files from a backup
# taken once. Run from the repo root on the tree of task 5's commit; each edit
# must match exactly once and the harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task5_guard_probes.R
# Copied from task4_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/forward-compat.R", "R/read_write.R", "R/set.R", "R/utils-git.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task5-probe-pristine")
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
  fc <- "R/forward-compat.R"
  rw <- "R/read_write.R"
  st <- "R/set.R"
  ug <- "R/utils-git.R"
  own <- "^(writer-floor|utils-git)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(fc,
      "  rel <- \".datom/project.yaml\"\n  yaml_path <- fs::path(conn$path, rel)",
      "  # probe control: a comment changes nothing\n  rel <- \".datom/project.yaml\"\n  yaml_path <- fs::path(conn$path, rel)")),
    # The call in each write command.
    call_datom_write = list(filter = own, edit = function() sub1(rw,
      "  floor_file <- .datom_write_floor_local(conn)",
      "  floor_file <- character()")),
    call_datom_write_set = list(filter = own, edit = function() sub1(st,
      "  floor_file <- .datom_write_floor_local(conn)",
      "  floor_file <- character()")),
    # The reset's call in the pull: gone.
    reset_call = list(filter = own, edit = function() sub1(ug,
      "  .datom_reset_floor_leftover(path)\n",
      "")),
    # The reset's place after the merge check: moved before it.
    reset_after_merge_check = list(filter = own, edit = function() {
      sub1(ug, "  .datom_reset_floor_leftover(path)\n", "")
      sub1(ug,
        "  .datom_check_merge(path, finish_merge = finish_merge)\n\n  # A floor edit",
        "  .datom_reset_floor_leftover(path)\n  .datom_check_merge(path, finish_merge = finish_merge)\n\n  # A floor edit")
    }),
    # The reset's "only the raise differs" condition: any difference is reset.
    only_the_raise = list(filter = own, edit = function() sub1(fc,
      "  if (!identical(.datom_floor_raised(head_cfg), work_cfg)) return(invisible(FALSE))\n",
      "")),
    # Its tolerance of a file that does not parse.
    tolerates_unparsable = list(filter = own, edit = function() sub1(fc,
      "  parse <- function(text) tryCatch(yaml::yaml.load(text), error = function(e) NULL)",
      "  parse <- function(text) yaml::yaml.load(text)")),
    # Staged and working copies that differ: reset anyway.
    staged_differs = list(filter = own, edit = function() sub1(fc,
      "  if (in_both) return(invisible(FALSE))\n",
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
