# probe-unborn-head.R: a clone whose HEAD names a branch with no commits, while
# other branches have them (what `git checkout --orphan <name>` leaves).
# Run from the datom repo root at 8aa2f08 or later: Rscript probe-unborn-head.R
# Needs git2r and cli; command-line git only for case 2.
suppressMessages(library(git2r))
.datom_check_git2r <- function() invisible(TRUE)
src <- function(file, fn) {
  lines <- readLines(file)
  start <- grep(paste0("^\\", fn, " <- function"), lines)
  end <- start - 1 + which(lines[start:length(lines)] == "}")[1]
  eval(parse(text = lines[start:end]), envir = globalenv())
}
src("R/utils-git.R", ".datom_git_branch")
src("R/utils-git.R", ".datom_git_has_no_refs")

make_repo <- function() {
  dir <- tempfile("unborn-"); dir.create(dir); repo <- init(dir)
  config(repo, user.name = "probe", user.email = "probe@example.com")
  dir.create(file.path(dir, ".datom"))
  writeLines("project_name: p", file.path(dir, ".datom", "project.yaml"))
  add(repo, ".datom/project.yaml"); commit(repo, "c1")
  list(dir = dir, repo = repo, main = names(branches(repo, flags = "local"))[1])
}
report <- function(label, x) {
  cat("\n==", label, "\n")
  cat("project.yaml still in the working tree:", file.exists(file.path(x$dir, ".datom", "project.yaml")), "\n")
  cat("references:", length(references(x$repo)), "| is_detached():", is_detached(x$repo),
      "| repository_head() is NULL:", is.null(repository_head(x$repo)), "\n")
  msg <- tryCatch({.datom_git_branch(x$dir); "no error"}, error = function(e) conditionMessage(e))
  cat(".datom_git_branch():", gsub("\n", " | ", msg), "\n")
  current <- if (is_detached(x$repo)) NULL else repository_head(x$repo)$name
  step7 <- tryCatch(if (!FALSE && current == x$main) "same" else "differs",
                    error = function(e) paste("R error:", conditionMessage(e)))
  cat("design 6.1 step 7 written as `!create && current == branch`:", step7, "\n")
  co <- tryCatch({checkout(x$repo, x$main); "switched"}, error = function(e) conditionMessage(e))
  cat("git2r::checkout(repo, main):", co, "\n")
}

# Case 1: HEAD rewritten to an unborn branch name (no command-line git needed;
# this is how a test can build the state).
x <- make_repo()
writeBin(charToRaw("ref: refs/heads/probe-unborn\n"), file.path(x$dir, ".git", "HEAD"))
report("case 1: HEAD file rewritten to an unborn branch", x)

# Case 2: the real command.
if (nzchar(Sys.which("git"))) {
  x <- make_repo()
  system2("git", c("-C", x$dir, "checkout", "-q", "--orphan", "gh-pages"))
  report("case 2: git checkout --orphan gh-pages", x)
}
