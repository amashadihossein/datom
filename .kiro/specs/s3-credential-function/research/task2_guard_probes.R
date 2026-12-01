# Guard probes for the s3-credential-function spec, task 2 (one shape for a
# location record; ref.json records the endpoint; a connection, a developer's
# included, takes ref.json's whole location). Each probe applies one deliberate
# edit to R/, runs the named test files in a fresh R process, records what
# reddened, and restores the files from a backup taken once. Run from the repo
# root on the tree of task 2's commit; each edit must match exactly once and the
# harness refuses one that does not.
#   Rscript .kiro/specs/s3-credential-function/research/task2_guard_probes.R
# Copied from task1_guard_probes.R; only the file list and the probes differ.
main <- function() {
  root <- normalizePath(".")
  files <- c("R/ref.R", "R/conn.R", "R/repo.R")
  backup <- file.path(tempdir(), "..", "datom-s3cf-task2-probe-pristine")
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
  cn <- "R/conn.R"
  rp <- "R/repo.R"
  own <- "^(conn|ref|repo)$"
  probes <- list(
    control = list(filter = own, edit = function() sub1(rf,
      "  type <- scalar(x$type) %||% \"s3\"",
      "  # probe control: a comment changes nothing\n  type <- scalar(x$type) %||% \"s3\"")),
    # The repoint replaces the location fields as a set: merge instead, as
    # utils::modifyList() did.
    replace_as_set = list(filter = own, edit = function() sub1(rp,
      "  cfg$storage$data <- c(.datom_location_record(new_store), kept)",
      "  cfg$storage$data <- utils::modifyList(old_block, .datom_location_record(new_store))")),
    # A missing prefix and an empty one are equal: keep the empty one.
    missing_equals_empty = list(filter = own, edit = function() sub1(rf,
      "  rec$prefix <- .datom_normalize_prefix(x$prefix)",
      "  rec$prefix <- if (length(x$prefix)) x$prefix else NULL")),
    # The parse's shape: a local location keeps a region.
    parse_shape = list(filter = own, edit = function() sub1(rf,
      "  if (identical(type, \"s3\")) {\n    rec$region",
      "  if (TRUE) {\n    rec$region")),
    # Move detection by every field: by the bucket alone, as before.
    move_detection_all_fields = list(filter = own, edit = function() sub1(rf,
      "  if (is.null(before) || .datom_location_same(ref_location, before)) {",
      "  if (is.null(before) || identical(ref_location$root, before$root)) {")),
    # The pull for a credentials-only store: skipped, as before.
    creds_only_pull = list(filter = own, edit = function() sub1(rf,
      "  if (role == \"developer\" && !is.null(path)) {\n    .datom_follow_ref_in_clone",
      "  if (is_datom_store_s3_creds(store$data)) return(ref_location)\n  if (role == \"developer\" && !is.null(path)) {\n    .datom_follow_ref_in_clone")),
    # Storage before the clone (decision E): the clone first, as before.
    storage_first = list(filter = own, edit = function() sub1(rf,
      ".datom_read_ref_location <- function(store, project_name, gov_local_path) {\n",
      ".datom_read_ref_location <- function(store, project_name, gov_local_path) {\n  if (!is.null(gov_local_path) && fs::file_exists(fs::path(gov_local_path, \"projects\", project_name, \"ref.json\"))) return(.datom_resolve_ref_from_clone(gov_local_path, project_name))\n")),
    # The clone fallback: gone.
    clone_fallback = list(filter = own, edit = function() sub1(rf,
      "  if (clone_has_ref) {",
      "  if (FALSE) {")),
    # The widened rebuild: a keys store keeps its own location, as before.
    widened_rebuild = list(filter = own, edit = function() sub1(cn,
      "  if (!is_datom_store_s3_creds(store_data) &&\n      .datom_location_same(ref_location, .datom_location_record(store_data))) {",
      "  if (!is_datom_store_s3_creds(store_data)) {")),
    # The stop for a store with no S3 credentials: gone.
    needs_s3_store = list(filter = own, edit = function() sub1(cn,
      "  if (identical(.datom_store_backend(store_data), \"local\")) {",
      "  if (FALSE) {")),
    # The address check worded for ref.json, before the rebuild: skipped, so
    # only the rebuild's store-worded check fires.
    ref_address_wording = list(filter = own, edit = function() sub1(cn,
      ".datom_data_component_for <- function(store_data, ref_location) {\n  .datom_check_ref_address(ref_location)\n",
      ".datom_data_component_for <- function(store_data, ref_location) {\n")),
    # The store check only on the fallback (decision D): always.
    store_check_only_fallback = list(filter = own, edit = function() sub1(cn,
      "    # ref.json is the location; the store supplies only credentials.\n",
      "    if (!is_datom_store_s3_creds(store$data)) .datom_check_store_matches_config(store$data, cfg, yaml_path)\n")),
    # The governance part only when attached: the whole store again.
    gov_part_only_attached = list(filter = own, edit = function() sub1(cn,
      "  ref_store$governance <- effective_gov_store\n",
      "")),
    # Init writes the store's record: a block built by hand, as before.
    init_record = list(filter = own, edit = function() sub1(cn,
      "  storage_block$data <- .datom_location_record(store$data)",
      "  storage_block$data <- list(type = data_backend, root = data_root, prefix = data_prefix)"))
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
