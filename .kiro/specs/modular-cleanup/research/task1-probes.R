# Task 1 probes: each deliberate break must turn its check red, and each
# control must stay green (design section 1, P1-P5 and M1-M5).
#
# Run from the datom folder:
#   Rscript .kiro/specs/modular-cleanup/research/task1-probes.R
# Every probe works on a fresh scratch copy of the folder under tempdir(); the
# real files are never edited. Each edit is a fixed-string substitution that
# must match exactly once, or the probe refuses to run.

main <- function() {
  repo <- normalizePath(".")
  results <- list()
  add <- function(id, what, expect_fail, failed, detail) {
    ok <- isTRUE(identical(expect_fail, failed))
    results[[length(results) + 1]] <<- data.frame(
      id = id, what = what, expected = if (expect_fail) "red" else "green",
      got = if (is.na(failed)) "did not run" else if (failed) "red" else "green", ok = ok,
      detail = detail
    )
  }

  # --- The layering test -----------------------------------------------------
  layering <- list(
    list("control", "no edit", FALSE, list()),
    list("P1", "a foundation function calls a sync function", TRUE, list(list(
      "R/utils-validate.R", ".datom_validate_name <- function(name) {",
      # Not `if (FALSE)`: codetools skips a branch that can never run.
      ".datom_validate_name <- function(name) {\n  if (identical(name, \"probe\")) .datom_read_manifest()"))),
    list("P2", "an allowed call that does not exist", TRUE, list(list(
      "tests/testthat/layering/allowed-calls.txt", "# that is no longer a wrong-way call. Lines are only ever deleted.",
      "# that is no longer a wrong-way call. Lines are only ever deleted.\nmade_up -> also_made_up"))),
    list("P3", "a file missing from the block list", TRUE, list(list(
      "tests/testthat/layering/blocks.txt", "\nhashable.R\n", "\n"))),
    list("P4", "the block list names a file with no function", TRUE, list(list(
      "tests/testthat/layering/blocks.txt", "\nexample-data.R\n", "\nexample-data.R\ngone.R\n"))),
    list("P5", "one function without a source reference", TRUE, list(list(
      "R/credentials.R", ".datom_cred_renew_secs <- 15 * 60",
      ".datom_cred_renew_secs <- 15 * 60\n.datom_probe_no_src <- eval(parse(text = \"function() 1\", keep.source = FALSE))")))
  )
  for (p in layering) {
    dir <- scratch_copy(repo)
    apply_edits(dir, p[[4]])
    r <- run_layering(dir)
    add(p[[1]], p[[2]], p[[3]], r$failed, r$detail)
    unlink(dir, recursive = TRUE)
  }

  # --- The move check --------------------------------------------------------
  ahead <- extract_def(file.path(repo, "R/repo.R"), ".datom_git_ahead")
  header <- "# --- Shared manifest access ----------------------------------------------------"
  movecheck <- list(
    list("control", "no edit", FALSE, list()),
    list("control", "a pure move: .datom_git_ahead from repo.R to utils-git.R", FALSE, list(
      list("R/repo.R", ahead, ""),
      list("R/utils-git.R", NULL, paste0("\n", ahead, "\n")))),
    list("control", "a section header moved, unchanged, to another file", FALSE, list(
      list("R/sync.R", paste0(header, "\n"), ""),
      list("R/manifest-rebuild.R", NULL, paste0("\n", header, "\n")))),
    list("M1", "a comment inside a function body edited", TRUE, list(list(
      "R/utils-validate.R", "  # Backend-neutral: an `s3://` scheme",
      "  # Backend neutral: an `s3://` scheme"))),
    list("M2", "one roxygen line edited", TRUE, list(list(
      "R/lineage.R", "#' Union and Deduplicate source_lineage Lists",
      "#' Union and De-duplicate source_lineage Lists"))),
    list("M3", "a function copied into a second file, not moved", TRUE, list(
      list("R/utils-git.R", NULL, paste0("\n", ahead, "\n")))),
    list("M4a", "a section header edited", TRUE, list(list(
      "R/sync.R", header, sub("access", "accesses", header)))),
    list("M4b", "one of two identical section headers deleted", TRUE, list(list(
      "R/store.R",
      "# --- datom_store_s3: S3 component constructor ---------------------------------\n\n# --- GitHub repo creation",
      "# --- GitHub repo creation"))),
    list("M5", "a constant's value changed", TRUE, list(list(
      "R/credentials.R", ".datom_cred_renew_secs <- 15 * 60", ".datom_cred_renew_secs <- 16 * 60")))
  )
  for (p in movecheck) {
    dir <- scratch_copy(repo)
    rds <- file.path(tempdir(), "mc-probe.rds")
    run_move_check(dir, "record", rds)
    apply_edits(dir, p[[4]])
    r <- run_move_check(dir, "compare", rds)
    add(p[[1]], p[[2]], p[[3]], r$failed, r$detail)
    unlink(dir, recursive = TRUE)
  }

  out <- do.call(rbind, results)
  print(out[, c("id", "what", "expected", "got", "ok")], right = FALSE, row.names = FALSE)
  cat("\nDetails:\n")
  cat(sprintf("  %s (%s): %s", out$id, out$what, out$detail), sep = "\n")
  cat(sprintf("\nTASK1 PROBES: %s (%d of %d as expected)\n",
              if (all(out$ok)) "ALL PASS" else "FAIL", sum(out$ok), nrow(out)))
}

scratch_copy <- function(repo) {
  dir <- tempfile("datom-probe-")
  dir.create(dir)
  status <- system2("rsync", c("-a", "--exclude", ".git", "--exclude", "docs",
                               paste0(repo, "/"), paste0(dir, "/")))
  if (status != 0) stop("rsync failed")
  dir
}

# Each edit: list(file, old, new). old = NULL appends new to the end.
apply_edits <- function(dir, edits) {
  lapply(edits, function(e) {
    path <- file.path(dir, e[[1]])
    text <- paste(readLines(path, warn = FALSE), collapse = "\n")
    if (is.null(e[[2]])) {
      text <- paste0(text, "\n", e[[3]])
    } else {
      n <- lengths(regmatches(text, gregexpr(e[[2]], text, fixed = TRUE)))
      if (n != 1) stop("probe edit matches ", n, " times, not once, in ", e[[1]], ": ", substr(e[[2]], 1, 60))
      text <- sub(e[[2]], e[[3]], text, fixed = TRUE)
    }
    writeLines(text, path)
  })
  invisible(NULL)
}

extract_def <- function(path, name) {
  lines <- readLines(path, warn = FALSE)
  exprs <- parse(path, keep.source = TRUE)
  i <- which(vapply(exprs, function(x) {
    is.call(x) && identical(x[[1]], as.name("<-")) && identical(x[[2]], as.name(name))
  }, logical(1)))
  r <- attr(exprs, "srcref")[[i]]
  start <- r[1]
  while (start > 1 && grepl("^\\s*#", lines[start - 1])) start <- start - 1
  paste(lines[start:r[3]], collapse = "\n")
}

rscript <- function() file.path(R.home("bin"), "Rscript")

# Run only the layering test file in the scratch copy, in a child R process.
run_layering <- function(dir) {
  # NOT_CRAN as devtools::test() sets it; without it skip_on_cran() skips and
  # every probe would look green.
  code <- sprintf(paste(
    "Sys.setenv(NOT_CRAN = 'true')",
    "suppressMessages(pkgload::load_all(%s, quiet = TRUE))",
    "res <- testthat::test_file(file.path(%s, 'tests/testthat/test-layering.R'),",
    "  reporter = 'silent', package = 'datom', load_package = 'none')",
    "r <- as.data.frame(res)",
    "msgs <- unlist(lapply(res, function(t) vapply(t$results, function(e)",
    "  if (inherits(e, c('expectation_failure', 'expectation_error'))) conditionMessage(e) else NA_character_, '')))",
    "cat('LAYERING_MESSAGE', gsub('\\n', ' ', na.omit(msgs)), '\\n')",
    "cat('LAYERING_RESULT', sum(r$failed) + sum(r$error), sum(r$skipped), '\\n')",
    sep = "\n"), deparse(dir), deparse(dir))
  script <- tempfile(fileext = ".R")
  writeLines(code, script)
  out <- suppressWarnings(system2(rscript(), script, stdout = TRUE, stderr = TRUE))
  line <- grep("^LAYERING_RESULT", out, value = TRUE)
  if (!length(line)) return(list(failed = NA, detail = paste("DID NOT RUN:", tail(out, 3), collapse = " ")))
  n <- as.integer(strsplit(line, " ")[[1]][2:3])
  # A skipped check proves nothing either way.
  if (n[2] > 0) return(list(failed = NA, detail = sprintf("SKIPPED: %d failed, %d skipped", n[1], n[2])))
  msg <- sub("^LAYERING_MESSAGE ?", "", grep("^LAYERING_MESSAGE", out, value = TRUE))
  shown <- regmatches(msg, regexpr("(wrong-way call|allowed-calls|\\S+ holds|\\S+ is in blocks|no source file)[^\"]*", msg))
  list(failed = n[1] > 0, detail = paste(c(sprintf("%d failed", n[1]), substr(shown, 1, 140)), collapse = " | "))
}

run_move_check <- function(dir, mode, rds) {
  # The move check reads R/ from the folder it runs in.
  old <- setwd(dir)
  on.exit(setwd(old))
  out <- suppressWarnings(system2(rscript(), c("dev/move-check.R", mode, rds),
                                  stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if (mode == "record") {
    if (!is.null(status)) stop("record failed: ", paste(out, collapse = "\n"))
    return(invisible(NULL))
  }
  summary <- grep("^move check:", out, value = TRUE)
  if (!length(summary)) return(list(failed = NA, detail = paste("DID NOT RUN:", tail(out, 3), collapse = " ")))
  problems <- grep("^PROBLEM|^moved", out, value = TRUE)
  list(failed = !is.null(status) && status != 0,
       detail = paste(c(summary, head(problems, 3)), collapse = " | "))
}

main()
