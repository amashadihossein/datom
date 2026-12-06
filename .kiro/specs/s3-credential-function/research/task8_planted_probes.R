# Guard probes for the s3-credential-function spec, task 8 (a credential
# failure reaches the caller as itself). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 8's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/task8_planted_probes.R
# Copied from task8_guard_probes.R. Each probe plants one function wrapping a
# request in one catching form (the control wraps it in none), after task 8's
# checkpoint review made the code-reading test fail-closed.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/credentials.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task8b-probe-pristine")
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
  cr <- "R/credentials.R"
  own <- "^credential-handlers$"
  anchor <- "  if (is.function(on_pass)) on_pass()\n  stop(e)\n}"
  plant <- function(code) function() sub1(cr, anchor, paste0(anchor, "\n\n", code))
  probes <- list(
    control = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) .datom_s3_get_client(conn)")),
    purrr_map_if = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) purrr::map_if(1, TRUE, function(i) .datom_s3_get_client(conn))")),
    purrr_pwalk = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) purrr::pwalk(list(1), function(i) .datom_s3_get_client(conn))")),
    purrr_safely = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) purrr::safely(function() .datom_s3_get_client(conn))()")),
    purrr_possibly = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) purrr::possibly(function() .datom_s3_get_client(conn), NULL)()")),
    purrr_quietly = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) purrr::quietly(function() .datom_s3_get_client(conn))()")),
    trycatch_rlang_error = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) tryCatch(.datom_s3_get_client(conn), rlang_error = function(e) NULL)")),
    trycatch_cred_class = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) tryCatch(.datom_s3_get_client(conn), datom_credentials_error = function(e) NULL)")),
    calling_handlers_error = list(filter = own, edit = plant('.datom_probe_planted <- function(conn) withCallingHandlers(.datom_s3_get_client(conn), error = function(e) stop("other"))')),
    calling_handlers_condition = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) withCallingHandlers(.datom_s3_get_client(conn), condition = function(e) NULL)")),
    rlang_try_fetch = list(filter = own, edit = plant(".datom_probe_planted <- function(conn) rlang::try_fetch(.datom_s3_get_client(conn), error = function(e) NULL)"))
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
