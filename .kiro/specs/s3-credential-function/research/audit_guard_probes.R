# Guard probes for the s3-credential-function spec, task 8 (a credential
# failure reaches the caller as itself). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 8's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/audit_guard_probes.R
# Copied from task8_guard_probes.R, for the fixes from the review of the whole
# branch after task 8 (the purity audit), points 2-6.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/ref.R", "R/store.R", "R/utils-git.R", "R/conn.R", "R/utils-path.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task8c-probe-pristine")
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
  st <- "R/store.R"
  ug <- "R/utils-git.R"
  cn <- "R/conn.R"
  pa <- "R/utils-path.R"
  own <- "^(credentials|location-agrees|writer-floor)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(rf,
      "  previous <- ref$previous\n",
      "  # probe control: a comment changes nothing\n  previous <- ref$previous\n")),
    # 2. The write-time read warns again.
    write_read_warns = list(filter = own, edit = function() sub1(rf,
      "    .datom_resolve_ref(.datom_conn_for(conn, \"gov\"), conn$project_name,\n                       warn_migrated = FALSE),",
      "    .datom_resolve_ref(.datom_conn_for(conn, \"gov\"), conn$project_name),")),
    # 3. A required argument accepted.
    required_arg = list(filter = own, edit = function() sub1(st,
      "(!is.function(credentials) || length(required) > 0L)",
      "!is.function(credentials)")),
    # 4. The placeholder back to one that does not parse.
    placeholder = list(filter = own, edit = function() sub1(pa,
      "    \"credentials = my_credentials\"",
      "    \"credentials = <your function>\"")),
    # 5. The floor reset back above the remote check.
    reset_before_remote = list(filter = own, edit = function() {
      sub1(ug, "  # the fetch.\n  .datom_reset_floor_leftover(path)\n", "  # the fetch.\n")
      sub1(ug, "  remotes <- git2r::remotes(repo)\n  if (length(remotes) == 0L) {\n    cli::cli_abort(c(\n      \"No remote configured.\",",
           "  .datom_reset_floor_leftover(path)\n  remotes <- git2r::remotes(repo)\n  if (length(remotes) == 0L) {\n    cli::cli_abort(c(\n      \"No remote configured.\",")
    }),
    # 6. One line for both components again.
    print_which = list(filter = own, edit = function() sub1(cn,
      "    cli::cli_li(\"Credentials ({paste(parts, collapse = ' and ')}): from a function\")",
      "    cli::cli_li(\"Credentials: from a function\")"))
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
