# Guard probes for the s3-credential-function spec, task 1, the four guards outside R/utils-s3.R and R/conn.R (the endpoint on the
# store; an explicit address for every client). Each probe applies one
# deliberate edit to R/, runs the named test files in a fresh R process,
# records what reddened, and restores the files from a backup taken once.
# Run from the repo root on the tree of task 1's commit; each edit must match
# exactly once and the harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task1_extra_probes.R
# Copied from .kiro/specs/interrupted-commands/research/task3_guard_probes.R;
# only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/store.R", "R/ref.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task1x-probe-pristine")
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
  rf <- "R/ref.R"
  probes <- list(
    control = list(filter = "^store$", edit = function() sub1(st,
      "  # --- Where requests go ------------------------------------------------------",
      "  # probe control: a comment changes nothing\n  # --- Where requests go ------------------------------------------------------")),
    # datom_store_s3()'s address checks: never called.
    store_address_check = list(filter = "^store$", edit = function() sub1(st,
      "  .datom_s3_check_address(region, endpoint)\n",
      "")),
    # The endpoint URL check: any string accepted.
    endpoint_url_check = list(filter = "^store$", edit = function() sub1(st,
      "        !grepl(\"^https?://[^/]\", endpoint)) {",
      "        FALSE) {")),
    # The bucket check at the store's address: built with no endpoint.
    bucket_check_endpoint = list(filter = "^store$", edit = function() sub1(st,
      "      region = region, endpoint = endpoint, session_token = session_token",
      "      region = region, endpoint = NULL, session_token = session_token")),
    # The governance lookup's own endpoint: not read.
    gov_resolve_endpoint = list(filter = "^conn$", edit = function() sub1(rf,
      "  endpoint    <- if (gov_backend == \"s3\") store$governance$endpoint else NULL",
      "  endpoint    <- NULL"))
  )
  results <- character()
  for (nm in names(probes)) {
    restore()
    probes[[nm]]$edit()
    res <- run_tests(probes[[nm]]$filter)
    results[[nm]] <- res
    cat(sprintf("%-20s %s\n", nm, res))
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
