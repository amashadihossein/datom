# Compares .datom_switch_files_at_risk() (from repo-switch.R in the folder given) with
# fast_files_at_risk() (fast.R, the same code as fast-files-at-risk.R) on 300 random cases.
#   Rscript check-same-answers.R <folder holding repo-switch.R and fast.R>
suppressMessages(library(git2r))
src <- commandArgs(TRUE)[1]
lines <- readLines(file.path(src, "repo-switch.R"))
for (fn in c(".datom_switch_files_at_risk", ".datom_tree_blobs")) {
  s <- grep(paste0("^\\", fn, " <- function"), lines); e <- s - 1 + which(lines[s:length(lines)] == "}")[1]
  eval(parse(text = lines[s:e]), globalenv())
}
source(file.path(src, "fast.R"))
set.seed(7)
w <- function(d, p, txt = "x") { dir.create(dirname(file.path(d, p)), recursive = TRUE, showWarnings = FALSE); writeLines(txt, file.path(d, p)) }
pool <- c("a", "b", "a/x", "a/y", "b/z", "input_files", "input_files/m.csv", "input_files/n/o.csv",
          "out", "out/f.txt", "c/d/e", "c/d", "c/k.txt", "lib/p/q.R", "lib")
mismatch <- 0; cases <- 0
for (trial in 1:300) {
  d <- tempfile("cmp-"); dir.create(d); r <- init(d); config(r, user.name = "p", user.email = "p@e")
  writeLines(c("input_files/", "lib/", "*.csv"), file.path(d, ".gitignore"))
  ok_paths <- function(ps) { ps <- unique(ps); ps[!vapply(ps, function(p) any(startsWith(setdiff(ps, p), paste0(p, "/"))), NA)] }
  base <- ok_paths(sample(pool, 4)); for (p in base) w(d, p, "base")
  add(r, ".gitignore"); for (p in base) tryCatch(add(r, p, force = TRUE), error = function(e) NULL)
  commit(r, "base"); main <- names(branches(r, flags = "local"))[1]
  branch_create(last_commit(r), "other"); checkout(r, "other")
  for (p in base) unlink(file.path(d, p)); rm_ok <- tryCatch({ git2r::rm_file(r, base) ; TRUE }, error = function(e) FALSE)
  other <- ok_paths(sample(pool, 4)); for (p in other) { unlink(file.path(d, p), recursive = TRUE); w(d, p, "other") }
  for (p in other) tryCatch(add(r, p, force = TRUE), error = function(e) NULL)
  tryCatch(commit(r, "other"), error = function(e) NULL)
  checkout(r, main, force = TRUE)
  # Local, uncommitted state: some edits, some new untracked or ignored files.
  for (p in sample(pool, 3)) {
    full <- file.path(d, p)
    if (dir.exists(full)) next
    if (any(file.exists(file.path(d, .parents(p)))) && any(!dir.exists(file.path(d, .parents(p))) & file.exists(file.path(d, .parents(p))))) next
    w(d, p, paste("local", trial))
  }
  target <- branch_target(branches(r, flags = "local")[["other"]])
  a <- tryCatch(.datom_switch_files_at_risk(r, target), error = function(e) paste("ERR", conditionMessage(e)))
  b <- tryCatch(fast_files_at_risk(r, target), error = function(e) paste("ERR", conditionMessage(e)))
  cases <- cases + 1; nonempty <- c(get0("nonempty", ifnotfound = integer()), length(a))
  if (!identical(unname(a), unname(b))) { mismatch <- mismatch + 1; if (mismatch <= 3) { cat("MISMATCH trial", trial, "\n current:", a, "\n fast:   ", b, "\n") } }
}
cat("cases:", cases, " mismatches:", mismatch, "\n")
cat("results with files at risk:", sum(nonempty > 0), "of", length(nonempty), "; max files:", max(nonempty), "\n")
