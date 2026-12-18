# git2r::is_empty() against the name in a bare repo's HEAD, and whether checkout() of a
# remote-only branch sets its upstream (design of publish-branch-and-notes, 2026-12-17).
# Run: Rscript .kiro/specs/publish-branch-and-notes/research/probe-empty.R

suppressMessages(library(git2r))
tmp <- tempfile("probe-empty-"); dir.create(tmp)
mk <- function(nm, branch) { p <- file.path(tmp, nm); dir.create(p); init(p, bare = TRUE, branch = branch); p }
cat("git config init.defaultBranch:", tryCatch(system2("git", c("config", "--global", "init.defaultBranch"), stdout = TRUE), warning = function(w) "(unset)"), "\n")
for (b in c("master", "main", "trunk")) {
  p <- mk(paste0("bare-", b), b)
  cat(sprintf("bare init(branch = %-6s) HEAD=%-24s is_empty=%s\n", b, readLines(file.path(p, "HEAD")), is_empty(repository(p))))
}
p <- mk("bare-default", NULL)
cat(sprintf("bare init(no branch)     HEAD=%-24s is_empty=%s\n", readLines(file.path(p, "HEAD")), is_empty(repository(p))))
# Does any ref exist? (the property datom actually needs)
for (nm in list.files(tmp)) {
  r <- repository(file.path(tmp, nm))
  cat(sprintf("%-14s references: %d  commits: %d\n", nm, length(references(r)), length(tryCatch(commits(r), error = function(e) list()))))
}
# 7 again: does checkout() of a remote-only branch set the upstream?
remote <- mk("remote.git", "main")
src <- file.path(tmp, "src"); dir.create(src); s <- init(src, branch = "main")
config(s, user.name = "p", user.email = "p@x")
writeLines("a", file.path(src, "a")); add(s, "a"); invisible(commit(s, "c1"))
branch_create(last_commit(s), "feature")
remote_add(s, "origin", remote); push(s, "origin", "refs/heads/main"); push(s, "origin", "refs/heads/feature")
cl <- clone(remote, file.path(tmp, "cl"), progress = FALSE)
checkout(cl, "feature")
up <- branch_get_upstream(repository_head(cl))
cat("7. after checkout(clone, 'feature'): on", repository_head(cl)$name, "| upstream:", if (is.null(up)) "NONE" else up$name, "\n")
unlink(tmp, recursive = TRUE)
