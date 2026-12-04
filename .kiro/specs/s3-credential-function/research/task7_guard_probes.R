# Guard probes for the s3-credential-function spec, task 7 (the credential
# function). Each probe applies one deliberate edit to R/, runs the named test
# files in a fresh R process, records what reddened, and restores the files
# from a backup taken once. Run from the repo root on the tree of task 7's
# commit; each edit must match exactly once and the harness refuses one that
# does not.
#   Rscript .kiro/specs/s3-credential-function/research/task7_guard_probes.R
# Copied from task6_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/credentials.R", "R/store.R", "R/utils-s3.R", "R/conn.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task7-probe-pristine")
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
  st <- "R/store.R"
  us <- "R/utils-s3.R"
  cn <- "R/conn.R"
  own <- "^credentials$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(cr,
      "  held <- get0(id, envir = .datom_cred_registry, inherits = FALSE)",
      "  # probe control: a comment changes nothing\n  held <- get0(id, envir = .datom_cred_registry, inherits = FALSE)")),
    # Each check in .datom_check_cred_result().
    check_named_list = list(filter = own, edit = function() sub1(cr,
      "  if (!is.list(x) || is.null(names(x)) || any(!nzchar(names(x)))) {",
      "  if (FALSE) {")),
    check_key_present = list(filter = own, edit = function() sub1(cr,
      "    if (is.null(x[[field]])) refuse(paste0(\"{.field \", field, \"} is missing.\"))\n",
      "")),
    check_key_string = list(filter = own, edit = function() sub1(cr,
      "    if (!single_string(x[[field]])) {",
      "    if (FALSE) {")),
    check_session_token = list(filter = own, edit = function() sub1(cr,
      "  if (!is.null(x$session_token) && !single_string(x$session_token)) {",
      "  if (FALSE) {")),
    check_bare_number = list(filter = own, edit = function() sub1(cr,
      "  if (is.numeric(value)) {\n    refuse(",
      "  if (FALSE) {\n    refuse(")),
    check_time_zone = list(filter = own, edit = function() sub1(cr,
      "  if (!nzchar(zone)) {",
      "  if (FALSE) {")),
    check_unreadable = list(filter = own, edit = function() sub1(cr,
      "  if (is.na(parsed)) {",
      "  if (FALSE) {")),
    check_expired = list(filter = own, edit = function() sub1(cr,
      "  if (!is.null(expiration) && expiration <= Sys.time()) {",
      "  if (FALSE) {")),
    # The renewal margin: renew only once the keys have run out.
    renewal_margin = list(filter = own, edit = function() sub1(cr,
      ".datom_cred_renew_secs <- 15 * 60",
      ".datom_cred_renew_secs <- 0")),
    # The either/or rule, each half.
    rule_both = list(filter = own, edit = function() sub1(st,
      "  if (!is.null(credentials) && keys_given) {",
      "  if (FALSE) {")),
    rule_neither = list(filter = own, edit = function() sub1(st,
      "  if (is.null(credentials) && !keys_given) {",
      "  if (FALSE) {")),
    # The id lookup: a new id for every request, so held keys are never found.
    id_lookup = list(filter = own, edit = function() sub1(cr,
      "  keys <- .datom_cred_keys(conn$cred_id, conn$credentials)",
      "  keys <- .datom_cred_keys(.datom_cred_new_id(), conn$credentials)")),
    # The rebuild from ref.json keeps the store's id.
    rebuild_keeps_id = list(filter = own, edit = function() sub1(cn,
      "    rebuilt$cred_id <- store_data$cred_id\n",
      "")),
    # An expiry given to paws: paws then treats the keys as its own to refresh.
    expiry_to_paws = list(filter = own, edit = function() sub1(us,
      "  if (!is.null(session_token)) {\n    creds$session_token <- session_token\n  }",
      "  if (!is.null(session_token)) {\n    creds$session_token <- session_token\n  }\n  creds$expiration <- 1")),
    # The client fetched once before each loop instead of inside it.
    loop_list_objects = list(filter = own, edit = function() {
      txt <- paste(readLines(file.path(root, us), warn = FALSE), collapse = "\n")
      i <- regexpr(".datom_s3_list_objects <- function", txt, fixed = TRUE)
      head <- substr(txt, 1, i - 1); tail <- substr(txt, i, nchar(txt))
      tail <- sub("    resp <- do.call(.datom_s3_get_client(conn)$list_objects_v2, args)",
                  "    resp <- do.call(client$list_objects_v2, args)", tail, fixed = TRUE)
      tail <- sub("  all_keys <- character()", "  client <- .datom_s3_get_client(conn)\n  all_keys <- character()", tail, fixed = TRUE)
      writeLines(paste0(head, tail), file.path(root, us))
    }),
    loop_delete_batches = list(filter = own, edit = function() {
      sub1(us, "    .datom_s3_get_client(conn)$delete_objects(", "    del_client$delete_objects(")
      sub1(us, "  batches <- split(all_keys, ceiling(seq_along(all_keys) / 1000))",
           "  batches <- split(all_keys, ceiling(seq_along(all_keys) / 1000))\n  del_client <- .datom_s3_get_client(conn)")
    })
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
