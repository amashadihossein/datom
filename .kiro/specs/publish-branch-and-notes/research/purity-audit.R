# purity-audit.R: which exported commands can reach a storage write, whether each
# runs the publish-branch check first, and which commands reach the check at all.
# A static call graph built from R/ and NAMESPACE: function definitions are parsed,
# never run, so no package or dependency is loaded.
#
#   Rscript purity-audit.R <datom repo root>      (default: the current folder)
#
# "Reaches" means a datom function's name appears in another's body, as a call or
# passed as a value (tryCatch, purrr::map, do.call). It over-approximates: a
# function reached only under a condition still counts. The per-statement view
# shows where in each covered command's body the check and the writes sit.
root <- if (length(commandArgs(TRUE))) commandArgs(TRUE)[1] else "."
defs <- list()
for (f in list.files(file.path(root, "R"), "\\.R$", full.names = TRUE)) {
  for (e in parse(f, keep.source = FALSE)) {
    if (is.call(e) && identical(e[[1]], as.name("<-")) && is.name(e[[2]]) &&
        is.call(e[[3]]) && identical(e[[3]][[1]], as.name("function"))) {
      defs[[as.character(e[[2]])]] <- e[[3]]
    }
  }
}
fns <- names(defs)
E <- lapply(defs, function(d) intersect(unique(all.names(d[[3]], functions = TRUE)), fns))
reach <- function(from) {
  seen <- character(); fr <- from
  while (length(fr)) { nxt <- setdiff(unique(unlist(E[fr])), seen); seen <- c(seen, nxt); fr <- nxt }
  seen
}
ns <- readLines(file.path(root, "NAMESPACE"))
exports <- intersect(sub("^export\\((.*)\\)$", "\\1", grep("^export\\(", ns, value = TRUE)), fns)

writes <- c(".datom_local_upload", ".datom_local_upload_absent", ".datom_local_write_json",
            ".datom_local_delete", ".datom_local_delete_prefix", ".datom_s3_upload",
            ".datom_s3_upload_absent", ".datom_s3_write_json", ".datom_s3_delete_prefix")
check <- ".datom_check_publish_branch"
R <- lapply(setNames(exports, exports), reach)

cat("== 1. Exported commands that can reach a storage write (", length(exports), "exports )\n")
for (e in exports) {
  w <- intersect(R[[e]], writes)
  if (length(w) || e == "datom_storage_copy") {
    cat(sprintf("  %-30s check reachable: %-5s writes via: %s\n", e, check %in% R[[e]],
                if (e == "datom_storage_copy") "put_object / file_copy in its own body" else
                  paste(sub("^\\.datom_", "", w), collapse = " ")))
  }
}

cat("\n== 2. Exported commands that reach the branch check\n")
cat(" ", paste(sort(exports[vapply(exports, function(e) check %in% R[[e]], NA)]), collapse = ", "), "\n")

cat("\n== 3. Exported commands that push to the git remote without the check\n")
cat(" ", paste(sort(exports[vapply(exports, function(e) ".datom_git_push" %in% R[[e]] &&
                                     !(check %in% R[[e]]), NA)]), collapse = ", "), "\n")

cat("\n== 4. Functions that can write storage but that no exported command reaches\n")
writers <- fns[vapply(fns, function(f) any(writes %in% reach(f)), NA)]
cat(" ", paste(setdiff(writers, unique(c(exports, unlist(R)))), collapse = ", "), "\n")

cat("\n== 5. Statement order in each command that reaches the check\n")
cat("   CHECK = reaches the branch check; WRITE = a storage write; GIT = commit, pull or push;\n")
cat("   ret = can return or stop. Untagged statements are not shown.\n")
gitw <- c(".datom_git_push", ".datom_git_commit", ".datom_git_pull")
for (fn in exports[vapply(exports, function(e) check %in% R[[e]], NA)]) {
  b <- defs[[fn]][[3]]
  stmts <- if (is.call(b) && identical(b[[1]], as.name("{"))) as.list(b)[-1] else list(b)
  cat("\n  ", fn, "\n", sep = "")
  for (s in stmts) {
    syms <- intersect(all.names(s, functions = TRUE), fns)
    r <- unique(c(syms, unlist(lapply(syms, reach))))
    tag <- c(if (check %in% r) "CHECK", if (any(writes %in% r)) "WRITE",
             if (any(gitw %in% r)) "GIT", if (any(c("return", "stop") %in% all.names(s))) "ret")
    if (length(tag)) {
      cat(sprintf("    [%-19s] %s\n", paste(tag, collapse = ","),
                  substr(paste(deparse(s, width.cutoff = 100L)[1], collapse = ""), 1, 80)))
    }
  }
}
