# Task 4: run the move commits of design section 5, each by its seven steps,
# stopping at the first problem with the tree left as it is.
#   Rscript .kiro/specs/modular-cleanup/research/run-moves.R 1 2 3 ...
# Run from the datom folder on a clean tree. Each move:
#   1. records the package (dev/move-check.R record)
#   2. cuts each definition, with the comment lines directly above it, from its
#      file and appends it to the destination (headers named below move too,
#      just above the functions from their file)
#   3. adds a new file to blocks.txt and deletes the allowed lines it clears
#   4. compares (dev/move-check.R compare): must pass and list exactly the
#      planned definitions and headers
#   5. devtools::document(): man/ may change only in the source-file line
#   6. the full suite: the baseline count, 0 failed
#   7. commits with a message recording all of it
# The commit ids are appended to /tmp/modular-move-commits.txt.

baseline <- 7683L

moves <- list(
  list(dest = "utils-validate.R", block = NULL, headers = character(),
       fns = c(".datom_is_text_scalar", ".datom_validate_tag_map", ".datom_drop_empty_tags",
               ".datom_check_repo_address", ".datom_git_address_kind")),
  list(dest = "utils-git.R", block = NULL, headers = character(),
       fns = ".datom_git_ahead"),
  list(dest = "manifest.R", block = "documents",
       headers = "# --- Shared manifest access ----------------------------------------------------",
       fns = c(".datom_read_manifest", ".datom_manifest_skeleton", ".datom_manifest_summary",
               ".datom_manifest_names_at", ".datom_clone_artifact_names",
               ".datom_notify_manifest_upgraded", ".datom_declared_project",
               ".datom_manifest_rows", ".datom_artifacts_of_kind", ".datom_declared_artifact_kind")),
  list(dest = "conn-class.R", block = "documents",
       headers = "# --- datom_conn S3 class ----------------------------------------------------",
       fns = c("new_datom_conn", ".datom_conn_for", ".datom_require_gov", "is_datom_conn",
               "print.datom_conn")),
  list(dest = "heal.R", block = NULL, headers = character(),
       fns = ".datom_push_metadata_s3"),
  list(dest = "write-steps.R", block = "write protocol", headers = character(),
       fns = c(".datom_commit_and_publish", ".datom_store_data_file", ".datom_read_metadata",
               ".datom_write_metadata_local", ".datom_resolve_version",
               ".datom_resolve_document_sha", ".datom_lookup_history_document_sha",
               ".datom_lookup_history_object_sha", ".datom_build_set_metadata",
               ".datom_check_artifact_kind", ".datom_check_project_field",
               ".datom_sync_data_metadata", ".datom_update_manifest_entry",
               ".datom_repair_results", ".datom_report_repair", ".datom_repair_restore_payloads",
               ".datom_restore_set_payload", ".datom_stop_payload_restore_failed",
               ".datom_check_write_entry", ".datom_writer_floor_gate")),
  list(dest = "conn.R", block = NULL, headers = character(),
       fns = c(".datom_render_readme", ".datom_follow_ref_in_clone",
               ".datom_resolve_data_location")),
  list(dest = "store.R", block = NULL, headers = character(),
       fns = ".datom_store_constructor_snippet"),
  list(dest = "pull-push.R", block = "write protocol", headers = character(),
       fns = c(".datom_git_pull", ".datom_stop_pull_blocked", ".datom_reset_floor_leftover",
               ".datom_git_push")),
  list(dest = "read_write.R", block = NULL, headers = character(),
       fns = ".datom_sync_metadata"),
  list(dest = "lineage-commands.R", block = "lineage",
       headers = "# --- Parent constructor ----------------------------------------------------",
       fns = c("datom_parent", ".datom_parents_from_set", "datom_get_parents", "datom_get_lineage")),
  list(dest = "utils-sha.R", block = NULL,
       headers = "# --- S3 namespace safety ----------------------------------------------------",
       fns = c(".datom_parent_record", ".datom_check_namespace_free")),
  # Added after the review of the notes sorting list (owner, option b): init and
  # clone join the other repo commands. Nothing calls them; they call only lower
  # blocks, so no wrong-way call is cleared or added.
  list(dest = "repo.R", block = NULL, headers = character(),
       fns = c("datom_init_repo", ".datom_check_init_folder_free", ".datom_init_connect_cmd",
               "datom_clone", ".datom_render_readme"))
)

expected_cleared <- c(9L, 2L, 20L, 4L, 1L, 4L, 0L, 3L, 10L, 6L, 3L, 7L, 0L)

say <- function(...) cat(..., "\n", sep = "")
fail <- function(...) {
  say("MOVE FAILED: ", ...)
  quit(status = 1)
}
rscript <- file.path(R.home("bin"), "Rscript")
run <- function(args) {
  out <- suppressWarnings(system2(rscript, args, stdout = TRUE, stderr = TRUE))
  list(out = out, ok = is.null(attr(out, "status")) || attr(out, "status") == 0)
}
git <- function(...) suppressWarnings(system2("git", c(...), stdout = TRUE, stderr = TRUE))

# Headers in the file are padded to a fixed width; match on their text before the dashes.
find_header <- function(lines, header) {
  stem <- sub(" -+$", "", header)
  which(startsWith(lines, paste0(stem, " -")) | lines == stem)
}

# The line span of a definition and the comment lines directly above it.
def_span <- function(lines, exprs, name) {
  refs <- attr(exprs, "srcref")
  i <- which(vapply(exprs, function(x) {
    is.call(x) && (identical(x[[1]], as.name("<-")) || identical(x[[1]], as.name("="))) &&
      identical(x[[2]], as.name(name))
  }, logical(1)))
  if (length(i) != 1) return(NULL)
  first <- refs[[i]][1]
  last <- refs[[i]][3]
  start <- first
  while (start > 1 && grepl("^\\s*#", lines[start - 1])) start <- start - 1
  c(start, last)
}

do_move <- function(k, m) {
  say("--- move ", k, ": ", length(m$fns), " function(s) to ", m$dest)
  if (length(git("status", "--porcelain", "--untracked-files=no"))) fail("tree not clean")
  rds <- tempfile(fileext = ".rds")
  r <- run(c("dev/move-check.R", "record", rds))
  if (!r$ok) fail("record: ", paste(r$out, collapse = "\n"))

  # Where each function is now.
  files <- list.files("R", "[.]R$", full.names = TRUE)
  where <- character()
  spans <- list()
  for (f in files) {
    lines <- readLines(f, warn = FALSE)
    exprs <- parse(f, keep.source = TRUE)
    for (fn in m$fns) {
      s <- def_span(lines, exprs, fn)
      if (!is.null(s)) {
        if (fn %in% names(where)) fail(fn, " is defined in two files")
        where[[fn]] <- f
        spans[[fn]] <- s
      }
    }
  }
  missing <- setdiff(m$fns, names(where))
  if (length(missing)) fail("not found: ", paste(missing, collapse = ", "))
  dest <- file.path("R", m$dest)
  if (any(where == dest)) fail("already in ", m$dest, ": ", paste(names(where)[where == dest], collapse = ", "))

  # Cut, file by file, in the order the files first appear in the list.
  pieces <- character()
  moved_headers <- character()
  for (f in unique(where[m$fns])) {
    lines <- readLines(f, warn = FALSE)
    fns <- m$fns[where[m$fns] == f]
    fns <- fns[order(vapply(fns, function(fn) spans[[fn]][1], numeric(1)))]
    drop <- unlist(lapply(fns, function(fn) seq(spans[[fn]][1], spans[[fn]][2])))
    head_text <- character()
    for (h in m$headers) {
      at <- find_header(lines, h)
      if (length(at) == 1) {
        head_text <- c(head_text, lines[at], "")
        moved_headers <- c(moved_headers, lines[at])
        drop <- c(drop, at)
      }
    }
    blocks <- vapply(fns, function(fn) paste(lines[spans[[fn]][1]:spans[[fn]][2]], collapse = "\n"), "")
    pieces <- c(pieces, if (length(head_text)) paste(head_text, collapse = "\n"), blocks)
    keep <- lines[-drop]
    # Collapse runs of more than two blank lines that the cut left behind.
    blank <- !nzchar(trimws(keep))
    runlen <- ave(as.integer(blank), cumsum(!blank), FUN = cumsum)
    keep <- keep[!(blank & runlen > 2)]
    writeLines(keep, f)
  }
  if (length(moved_headers) != length(m$headers)) fail("a header to move was not found exactly once")
  body <- paste(pieces, collapse = "\n\n")
  if (file.exists(dest)) {
    old <- readLines(dest, warn = FALSE)
    while (length(old) && !nzchar(trimws(old[length(old)]))) old <- old[-length(old)]
    writeLines(c(old, "", body), dest)
  } else {
    writeLines(body, dest)
  }

  # Step 3: blocks.txt and the allowed list.
  if (!is.null(m$block)) {
    b <- readLines("tests/testthat/layering/blocks.txt")
    at <- which(b == paste0("[", m$block, "]"))
    if (length(at) != 1) fail("block not found: ", m$block)
    end <- at
    while (end < length(b) && nzchar(b[end + 1]) && !startsWith(b[end + 1], "[")) end <- end + 1
    b <- append(b, m$dest, after = end)
    writeLines(b, "tests/testthat/layering/blocks.txt")
  }
  code <- paste(
    "suppressMessages(pkgload::load_all(quiet = TRUE))",
    "source('tests/testthat/helper-layering.R')",
    "b <- layering_read_blocks('tests/testthat/layering/blocks.txt')",
    "w <- layering_wrong_way(layering_graph(), b)",
    "writeLines(w, '/tmp/modular-wrong-now.txt')",
    sep = "\n")
  script <- tempfile(fileext = ".R")
  writeLines(code, script)
  r <- run(script)
  if (!r$ok) fail("layering graph: ", paste(tail(r$out, 5), collapse = "\n"))
  now <- readLines("/tmp/modular-wrong-now.txt")
  allowed_path <- "tests/testthat/layering/allowed-calls.txt"
  al <- readLines(allowed_path)
  entries <- al[nzchar(trimws(al)) & !startsWith(al, "#")]
  added <- setdiff(now, entries)
  if (length(added)) fail("the move adds wrong-way calls: ", paste(added, collapse = "; "))
  cleared <- setdiff(entries, now)
  if (length(cleared) != expected_cleared[k]) {
    fail("cleared ", length(cleared), " allowed lines, expected ", expected_cleared[k])
  }
  writeLines(al[!(al %in% cleared)], allowed_path)
  left <- length(entries) - length(cleared)

  # Step 4: the move check.
  r <- run(c("dev/move-check.R", "compare", rds))
  if (!r$ok) fail("move check:\n", paste(r$out, collapse = "\n"))
  listed <- sub("^moved: (\\S+) .*$", "\\1", grep("^moved: ", r$out, value = TRUE))
  if (!setequal(listed, m$fns)) {
    fail("move check listed ", paste(listed, collapse = ", "), " not the planned functions")
  }
  n_head <- length(grep("^moved loose comment: ", r$out))
  if (n_head != length(m$headers)) fail("move check listed ", n_head, " moved headers, expected ", length(m$headers))
  summary <- grep("^move check:", r$out, value = TRUE)

  # Step 5: documentation.
  r <- run(c("-e", shQuote("suppressMessages(devtools::document(quiet = TRUE))")))
  if (!r$ok) fail("document(): ", paste(tail(r$out, 5), collapse = "\n"))
  if (length(git("diff", "--name-only", "NAMESPACE"))) fail("NAMESPACE changed")
  mandiff <- git("diff", "-U0", "--", "man")
  body_lines <- grep("^[+-]", mandiff, value = TRUE)
  body_lines <- body_lines[!grepl("^(\\+\\+\\+|---) ", body_lines)]
  bad <- body_lines[!grepl("^[+-]% Please edit documentation in ", body_lines)]
  if (length(bad)) fail("man/ changed beyond the source line:\n", paste(head(bad, 5), collapse = "\n"))
  man_pages <- length(git("diff", "--name-only", "--", "man"))

  # Step 6: the full suite.
  code <- paste(
    "r <- as.data.frame(devtools::test(reporter = 'silent', stop_on_failure = FALSE))",
    "cat('SUITE', sum(r$nb), sum(r$failed), sum(r$error), sum(r$skipped), '\\n')", sep = "\n")
  writeLines(code, script)
  r <- run(script)
  line <- grep("^SUITE ", r$out, value = TRUE)
  if (!length(line)) fail("suite did not run: ", paste(tail(r$out, 5), collapse = "\n"))
  n <- as.integer(strsplit(line, " ")[[1]][2:5])
  unlink("tests/testthat/_problems", recursive = TRUE)
  if (n[1] != baseline || n[2] != 0 || n[3] != 0) {
    fail(sprintf("suite: %d expectations (baseline %d), %d failed, %d errors", n[1], baseline, n[2], n[3]))
  }

  # Step 7: commit.
  from <- paste(unique(basename(where[m$fns])), collapse = ", ")
  msg <- c(
    sprintf("Move only: %s to %s", if (length(m$fns) <= 3) paste(m$fns, collapse = ", ") else
      sprintf("%d functions", length(m$fns)), m$dest),
    "",
    sprintf("modular-cleanup task 4, move %d of 13 (design section 5). No line inside a", k),
    "definition changes; each moves with the comments directly above it.",
    "",
    sprintf("From %s:", from),
    paste0("  ", m$fns),
    if (length(m$headers)) c("Section header moved with them, unchanged:", paste0("  ", moved_headers)),
    "",
    paste("Move check:", sub("^move check: ", "", summary)),
    sprintf("Allowed wrong-way calls: %d -> %d (cleared %d).", length(entries), left, length(cleared)),
    if (!is.null(m$block)) sprintf("blocks.txt: %s added to [%s].", m$dest, m$block),
    sprintf("devtools::document(): NAMESPACE unchanged; %d man/ page(s), source-file line only.", man_pages),
    sprintf("Full suite: %d expectations, %d failed, %d skipped.", n[1], n[2], n[4])
  )
  msg_file <- tempfile(fileext = ".txt")
  writeLines(msg, msg_file)
  git("add", "R", "man", "tests/testthat/layering")
  out <- git("commit", "-q", "-F", msg_file)
  sha <- git("rev-parse", "HEAD")
  cat(sprintf("%s move %d %s\n", sha, k, m$dest), file = "/tmp/modular-move-commits.txt", append = TRUE)
  say("committed ", substr(sha, 1, 7), ": ", msg[1], " | allowed ", left, " | suite ", n[1])
}

args <- as.integer(commandArgs(trailingOnly = TRUE))
for (k in args) do_move(k, moves[[k]])
say("ALL MOVES DONE: ", paste(args, collapse = " "))
