# Times both versions on a clone with many tracked files and a large ignored folder.
#   Rscript check-speed.R <folder holding repo-switch.R and fast.R>
suppressMessages(library(git2r))
src <- commandArgs(TRUE)[1]; source(file.path(src, "fast.R"))
lines <- readLines(file.path(src, "repo-switch.R"))
for (fn in c(".datom_switch_files_at_risk", ".datom_tree_blobs")) {
  s <- grep(paste0("^\\", fn, " <- function"), lines); e <- s - 1 + which(lines[s:length(lines)] == "}")[1]
  eval(parse(text = lines[s:e]), globalenv())
}
run <- function(n_tracked, n_ignored) {
  d <- tempfile("perf-"); dir.create(d); r <- init(d); config(r, user.name = "p", user.email = "p@e")
  writeLines(c("lib/", "*.csv"), file.path(d, ".gitignore"))
  dir.create(file.path(d, "meta"))
  for (i in seq_len(n_tracked)) writeLines(as.character(i), file.path(d, "meta", sprintf("t%04d.json", i)))
  add(r, c(".gitignore", "meta")); commit(r, "c1")
  main <- names(branches(r, flags = "local"))[1]
  branch_create(last_commit(r), "other"); checkout(r, "other")
  writeLines("changed", file.path(d, "meta", "t0001.json")); add(r, "meta/t0001.json"); commit(r, "c2")
  checkout(r, main)
  # A large ignored folder, like renv/library: n_ignored files in nested folders.
  for (p in seq_len(ceiling(n_ignored / 50))) {
    pd <- file.path(d, "lib", sprintf("pkg%04d", p), "R"); dir.create(pd, recursive = TRUE)
    for (k in 1:50) writeLines("x", file.path(pd, sprintf("f%02d.R", k)))
  }
  target <- branch_target(branches(r, flags = "local")[["other"]])
  t <- system.time(res <- .datom_switch_files_at_risk(r, target))[["elapsed"]]; t2 <- system.time(res2 <- fast_files_at_risk(r, target))[["elapsed"]]; cat(sprintf("fast: %5.1f s, same: %s\n", t2, identical(res, res2)))
  cat(sprintf("tracked %5d | ignored files %6d | %6.1f s | at risk: %d\n", n_tracked, n_ignored, t, length(res)))
}
run(3000, 60000)
