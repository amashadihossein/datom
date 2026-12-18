# Probe for the second design review (393b524, design 6.3): a file at a path where the other
# branch has a folder, or the reverse. Run: Rscript probe-files-at-risk.R  (git2r; no git CLI)
# First run on R 4.3.3, git2r 0.33.0, libgit2 1.7.2.

suppressMessages(library(git2r))
cat("git2r", as.character(packageVersion("git2r")), "| libgit2",
    paste(unlist(libgit2_version()), collapse = "."), "\n\n")
tmp <- tempfile("risk-"); dir.create(tmp)

mk <- function(name, gitignore) {
  p <- file.path(tmp, name); dir.create(p); r <- init(p, branch = "main")
  config(r, user.name = "p", user.email = "p@example.com")
  writeLines(gitignore, file.path(p, ".gitignore")); add(r, ".gitignore"); invisible(commit(r, "c1"))
  list(p = p, r = r)
}
try_co <- function(r, b) tryCatch({ checkout(r, b); "switched, no error" },
  error = function(e) paste("refused:", gsub("\n", " ", conditionMessage(e))))
target_paths <- function(r, b) {
  t <- tree(lookup(r, branch_target(branches(r, flags = "local")[[b]])))
  lt <- ls_tree(t, recursive = TRUE)
  file.path(sub("/$", "", lt$path), lt$name) |> sub(pattern = "^/", replacement = "")
}
# The design's rule (6.3): expand reported folders to files, then "target tree has that path".
design_rule <- function(r, p, b) {
  st <- status(r, ignored = TRUE)
  rep <- c(unlist(st$ignored), unlist(st$untracked))
  files <- unlist(lapply(rep, function(x) {
    full <- file.path(p, x)
    if (dir.exists(full)) sub(paste0("^", p, "/"), "", list.files(full, recursive = TRUE, full.names = TRUE)) else x
  }))
  files[files %in% target_paths(r, b)]
}
# Prefix in both directions: the target has the path, a parent of it, or something under it.
prefix_rule <- function(r, p, b) {
  st <- status(r, ignored = TRUE)
  rep <- sub("/$", "", c(unlist(st$ignored), unlist(st$untracked)))
  files <- unlist(lapply(rep, function(x) {
    full <- file.path(p, x)
    if (dir.exists(full)) sub(paste0("^", p, "/"), "", list.files(full, recursive = TRUE, full.names = TRUE)) else x
  }))
  tp <- target_paths(r, b)
  hit <- function(f) any(tp == f | startsWith(f, paste0(tp, "/")) | startsWith(tp, paste0(f, "/")))
  files[vapply(files, hit, logical(1))]
}

# Y. Ignored FOLDER input_files/ holding the user's file; the other branch tracks a FILE
#    named input_files.
y <- mk("y", "input_files/")
branch_create(last_commit(y$r), "feature"); checkout(y$r, "feature")
writeLines("branch file", file.path(y$p, "input_files")); add(y$r, "input_files")
invisible(commit(y$r, "a file named input_files on feature")); checkout(y$r, "main")
dir.create(file.path(y$p, "input_files"))
writeLines("USER DATA", file.path(y$p, "input_files", "mine.csv"))
cat("Y. design rule finds at risk:", paste(design_rule(y$r, y$p, "feature"), collapse = ", "), "(none)\n")
cat("   prefix rule finds at risk:", paste(prefix_rule(y$r, y$p, "feature"), collapse = ", "), "\n")
cat("   checkout(repo, 'feature'):", try_co(y$r, "feature"), "\n")
cat("   input_files/mine.csv still there:", file.exists(file.path(y$p, "input_files", "mine.csv")), "\n\n")

# X. Ignored FILE 'out'; the other branch tracks out/file.txt (a folder at that path).
x <- mk("x", "out")
branch_create(last_commit(x$r), "feature"); checkout(x$r, "feature")
dir.create(file.path(x$p, "out")); writeLines("branch", file.path(x$p, "out", "file.txt"))
add(x$r, "out/file.txt", force = TRUE); invisible(commit(x$r, "folder on feature")); checkout(x$r, "main")
writeLines("USER DATA", file.path(x$p, "out"))
cat("X. design rule finds at risk:", paste(design_rule(x$r, x$p, "feature"), collapse = ", "), "(none)\n")
cat("   prefix rule finds at risk:", paste(prefix_rule(x$r, x$p, "feature"), collapse = ", "), "\n")
cat("   checkout(repo, 'feature'):", try_co(x$r, "feature"), "\n")
cat("   'out' still the user's file:", !dir.exists(file.path(x$p, "out")) && identical(readLines(file.path(x$p, "out")), "USER DATA"), "\n")

unlink(tmp, recursive = TRUE)
