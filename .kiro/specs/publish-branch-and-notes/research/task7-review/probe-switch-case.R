# .datom_switch_files_at_risk() before (54cdce2) and after (3481304) on case-only clashes.
#   git show 54cdce2:R/repo-switch.R > old.R; git show 3481304:R/repo-switch.R > new.R
#   Rscript probe-switch-case.R old.R new.R
suppressMessages(library(git2r))
args <- commandArgs(TRUE)
grab <- function(file, fns) { env <- new.env(); lines <- readLines(file)
  for (fn in fns) { s <- grep(paste0("^\\", fn, " <- function"), lines)
    if (!length(s)) next
    e <- s - 1 + which(lines[s:length(lines)] == "}")[1]; eval(parse(text = lines[s:e]), env) }
  env }
fns <- c(".datom_switch_files_at_risk", ".datom_tree_blobs", ".datom_path_parents")
old <- grab(args[1], fns); new <- grab(args[2], fns)
wr <- function(d, p, txt) { dir.create(dirname(file.path(d, p)), recursive = TRUE, showWarnings = FALSE); writeLines(txt, file.path(d, p)) }
mk <- function(base, other, local) {
  d <- tempfile("c-"); dir.create(d); r <- init(d); config(r, user.name = "p", user.email = "p@e")
  writeLines(c("input_files/", "lib/", "*.csv"), file.path(d, ".gitignore")); for (p in base) wr(d, p, "base")
  add(r, ".gitignore"); for (p in base) add(r, p, force = TRUE); commit(r, "base")
  main <- names(branches(r, flags = "local"))[1]; branch_create(last_commit(r), "other"); checkout(r, "other")
  rm_file(r, base); for (p in other) { wr(d, p, "other"); add(r, p, force = TRUE) }
  commit(r, "other"); checkout(r, main, force = TRUE); for (p in local) wr(d, p, "local")
  list(r = r, t = branch_target(branches(r, flags = "local")[["other"]]))
}
cases <- list(
  file          = list(base = "a.txt", other = "input_files/mine.csv", local = "input_files/Mine.csv"),
  folder        = list(base = "a.txt", other = "input_files/x/y.csv",  local = "Input_Files/X"),
  parent        = list(base = "a.txt", other = "notes",                 local = "Notes/n.txt"),
  other_name    = list(base = "a.txt", other = "input_files/mine.csv", local = "input_files/other.csv"),
  untouched     = list(base = "a.txt", other = "b.txt",                 local = "LIB/p/q.R"),
  tracked_exact = list(base = c("a.txt", "D.txt"), other = "d.txt",     local = character()))
for (n in names(cases)) { k <- cases[[n]]; s <- mk(k$base, k$other, k$local)
  if (n == "tracked_exact") writeLines("edited", file.path(workdir(s$r), "D.txt"))
  f <- function(env) paste(env$.datom_switch_files_at_risk(s$r, s$t), collapse = ",")
  cat(sprintf("%-14s before: %-8s after: %s\n", n, f(old), f(new))) }
