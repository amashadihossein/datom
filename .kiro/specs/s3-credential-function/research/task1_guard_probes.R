# Guard probes for the s3-credential-function spec, task 1 (the endpoint on the
# store; an explicit address for every client). Each probe applies one
# deliberate edit to R/, runs the named test files in a fresh R process,
# records what reddened, and restores the files from a backup taken once.
# Run from the repo root on the tree of task 1's commit; each edit must match
# exactly once and the harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task1_guard_probes.R
# Copied from .kiro/specs/interrupted-commands/research/task3_guard_probes.R;
# only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/utils-s3.R", "R/conn.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task1-probe-pristine")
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
  s3 <- "R/utils-s3.R"
  cn <- "R/conn.R"
  own <- "^(utils-s3|store|conn|utils-path)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(s3,
      "  vars <- c(\"AWS_ENDPOINT_URL_S3\", \"AWS_ENDPOINT_URL\")",
      "  # probe control: a comment changes nothing\n  vars <- c(\"AWS_ENDPOINT_URL_S3\", \"AWS_ENDPOINT_URL\")")),
    # The region rule: every region passes.
    region_rule = list(filter = own, edit = function() sub1(s3,
      "  standard <- any(vapply(.datom_s3_standard_regions, grepl, logical(1), x = region))\n  if (!standard) {\n    cli::cli_abort(\n",
      "  standard <- TRUE\n  if (!standard) {\n    cli::cli_abort(\n")),
    # The AWS_ENDPOINT_URL* refusal: never fires.
    env_refusal = list(filter = own, edit = function() sub1(s3,
      "  if (length(set) > 0L) {",
      "  if (FALSE) {")),
    # The explicit address: with no endpoint, paws is given none.
    explicit_address = list(filter = own, edit = function() sub1(s3,
      "    config$endpoint <- .datom_s3_standard_address(region)\n",
      "")),
    # The virtual-host flag for the standard address: dropped.
    virtual_flag = list(filter = own, edit = function() sub1(s3,
      "    config$s3_virtual_address <- TRUE\n",
      "")),
    # The flag only for the standard address: given to an endpoint too.
    flag_only_standard = list(filter = own, edit = function() sub1(s3,
      "    config$endpoint <- endpoint\n  } else {",
      "    config$endpoint <- endpoint\n    config$s3_virtual_address <- TRUE\n  } else {")),
    # The address check at connect for a location from ref.json: skipped. The
    # credentials-only path still checks inside datom_store_s3(), so only the
    # keys-store test should redden.
    ref_address_check = list(filter = own, edit = function() sub1(cn,
      "  .datom_s3_check_address(conn$region, conn$endpoint)\n}",
      "  invisible(NULL)\n}")),
    # The data component's endpoint: not read.
    data_endpoint = list(filter = own, edit = function() sub1(cn,
      "  endpoint <- if (backend == \"s3\") data_store$endpoint else NULL",
      "  endpoint <- NULL")),
    # The governance component's own endpoint: not read.
    gov_endpoint = list(filter = own, edit = function() sub1(cn,
      "      gov_endpoint <- gov_store$endpoint\n",
      "")),
    # The governance view takes the governance endpoint: takes the data one.
    gov_view = list(filter = own, edit = function() sub1(cn,
      "      endpoint     = conn$gov_endpoint",
      "      endpoint     = conn$endpoint"))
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
