# Which branch names libgit2 accepts, through the two git2r calls that take one:
# init(branch =) and branch_create(). Compared with `git check-ref-format --branch`.
# Design of publish-branch-and-notes, 2026-12-17 (init checks the name before creating anything).
#
# Run: Rscript .kiro/specs/publish-branch-and-notes/research/probe-branch-names.R

suppressMessages(library(git2r))
names_to_try <- c("main", "master", "feature/x", "release-1.0", "bad..name", "-dash", "a b",
                  "x.lock", "@", "end/", "end.", "a//b", ".hidden", "a@{b", "tab\tname",
                  "col:on", "q?", "star*", "br[ack", "back\\slash", "tilde~", "caret^", "",
                  "HEAD", "\u00e9t\u00e9")
tmp <- tempfile("probe-names-"); dir.create(tmp)
base <- file.path(tmp, "base"); dir.create(base)
r <- init(base, branch = "main")
config(r, user.name = "p", user.email = "p@x")
writeLines("a", file.path(base, "a")); add(r, "a"); invisible(commit(r, "c1"))
git_ok <- nzchar(Sys.which("git"))
ok <- function(expr) tryCatch({ force(expr); "accept" }, error = function(e) "REFUSE")
cat(sprintf("%-14s %-12s %-14s %s\n", "name", "init()", "branch_create", "git check-ref-format"))
for (i in seq_along(names_to_try)) {
  nm <- names_to_try[i]
  p <- file.path(tmp, paste0("r", i)); dir.create(p)
  a <- ok(init(p, branch = nm))
  b <- ok(branch_create(last_commit(r), nm))
  g <- if (git_ok) {
    rc <- suppressWarnings(system2("git", c("check-ref-format", "--branch", shQuote(nm)),
                                   stdout = FALSE, stderr = FALSE))
    if (identical(rc, 0L)) "accept" else "REFUSE"
  } else "n/a"
  cat(sprintf("%-14s %-12s %-14s %s\n", encodeString(nm, quote = '"'), a, b, g))
}
unlink(tmp, recursive = TRUE)
