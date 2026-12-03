# Guard probes for the s3-credential-function spec, task 6 (one way to get an
# S3 client). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 6's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/task6_guard_probes.R
# Copied from task5_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/utils-s3.R", "R/ref.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task6-probe-pristine")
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
  us <- "R/utils-s3.R"
  rf <- "R/ref.R"
  own <- "^credentials$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(us,
      "  client <- .datom_s3_get_client(conn)\n  resp <- tryCatch(\n    client$get_object(\n      Bucket = conn$root,",
      "  # probe control: a comment changes nothing\n  client <- .datom_s3_get_client(conn)\n  resp <- tryCatch(\n    client$get_object(\n      Bucket = conn$root,")),
    # One direct read put back, in the existence check.
    direct_read = list(filter = own, edit = function() sub1(us,
      "      client$head_object(\n        Bucket = conn$root,\n        Key = full_key\n      )\n      TRUE",
      "      conn$client$head_object(\n        Bucket = conn$root,\n        Key = full_key\n      )\n      TRUE")),
    # The order in one wrapper: the client fetched inside the handler.
    order_read_json = list(filter = own, edit = function() sub1(us,
      "  client <- .datom_s3_get_client(conn)\n  resp <- tryCatch(\n    client$get_object(\n      Bucket = conn$root,",
      "  resp <- tryCatch(\n    .datom_s3_get_client(conn)$get_object(\n      Bucket = conn$root,")),
    # The order in the reachability check.
    order_reachable = list(filter = own, edit = function() sub1(rf,
      "    client <- .datom_s3_get_client(conn)\n    if (is.null(client) || !is.function(client$head_bucket)) {\n      return(invisible(TRUE))\n    }\n    tryCatch({\n      client$head_bucket(Bucket = conn$root)",
      "    tryCatch({\n      client <- .datom_s3_get_client(conn)\n      if (is.null(client) || !is.function(client$head_bucket)) {\n        return(invisible(TRUE))\n      }\n      client$head_bucket(Bucket = conn$root)"))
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
