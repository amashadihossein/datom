# What git2r's checkout does in the cases datom_repo_switch() relies on (R14.9), and whether
# repointing a bare remote's HEAD makes a fresh clone check out the publish branch (R1.5).
#
# Run: Rscript .kiro/specs/publish-branch-and-notes/research/probe-checkout.R
# Needs git on the PATH only for the worktree case (git2r has no worktree call).

suppressMessages(library(git2r))
cat("git2r", as.character(packageVersion("git2r")), "| libgit2",
    paste(unlist(libgit2_version()), collapse = "."), "\n\n")

tmp <- tempfile("probe-checkout-")
dir.create(tmp)
say <- function(label, value) cat(sprintf("%-58s %s\n", label, value))
try_msg <- function(expr) {
  out <- tryCatch({ force(expr); "ok" }, error = function(e) paste("ERROR:", conditionMessage(e)))
  gsub("\n", " | ", out)
}
head_name <- function(repo) {
  if (is_detached(repo)) return("(detached)")
  repository_head(repo)$name
}
commit_file <- function(repo, file, text, msg) {
  writeLines(text, file.path(workdir(repo), file))
  add(repo, file)
  commit(repo, msg)
}

# --- A repo with two branches that differ in clash.txt -------------------------------------
path <- file.path(tmp, "repo")
dir.create(path)
repo <- init(path, branch = "main")
config(repo, user.name = "probe", user.email = "probe@example.com")
commit_file(repo, "clash.txt", "main version", "c1")
commit_file(repo, "same.txt", "same on both", "c2")
branch_create(last_commit(repo), "feature")
checkout(repo, "feature")
commit_file(repo, "clash.txt", "feature version", "c3")
commit_file(repo, "only-feature.txt", "only on feature", "c4")
checkout(repo, "main")
say("Setup: on", head_name(repo))

# 1. An uncommitted change to a file that differs between the branches.
writeLines("edited on main", file.path(path, "clash.txt"))
say("1. clash: checkout(repo, 'feature')", try_msg(checkout(repo, "feature")))
say("   still on", head_name(repo))
say("   clash.txt now reads", readLines(file.path(path, "clash.txt")))
checkout(repo, path = "clash.txt", force = TRUE)  # restore

# 2. An uncommitted change to a file that is the same on both branches.
writeLines("edited, no clash", file.path(path, "same.txt"))
say("2. no clash: checkout(repo, 'feature')", try_msg(checkout(repo, "feature")))
say("   now on", head_name(repo))
say("   same.txt now reads", readLines(file.path(path, "same.txt")))
checkout(repo, path = "same.txt", force = TRUE)
checkout(repo, "main")

# 3. An untracked file the target branch would create.
writeLines("untracked here", file.path(path, "only-feature.txt"))
say("3. untracked vs target's file: checkout 'feature'", try_msg(checkout(repo, "feature")))
say("   now on", head_name(repo))
say("   only-feature.txt reads", readLines(file.path(path, "only-feature.txt")))
if (head_name(repo) != "main") checkout(repo, "main", force = TRUE)
unlink(file.path(path, "only-feature.txt"))

# 4. From a detached HEAD.
checkout(lookup(repo, sha(last_commit(repo))))
say("4. detached: is_detached()", is_detached(repo))
say("   repository_head() class", class(repository_head(repo))[1])
say("   checkout(repo, 'feature') from detached", try_msg(checkout(repo, "feature")))
say("   now on", head_name(repo))
checkout(repo, "main")

# 5. create = TRUE on a name that exists, and on a new name.
say("5. checkout(repo, 'feature', create = TRUE) (exists)",
    try_msg(checkout(repo, "feature", create = TRUE)))
say("   now on", head_name(repo))
checkout(repo, "main")
say("   checkout(repo, 'brand-new', create = TRUE)",
    try_msg(checkout(repo, "brand-new", create = TRUE)))
say("   now on", head_name(repo))
checkout(repo, "main")
say("   checkout(repo, 'no-such-branch')", try_msg(checkout(repo, "no-such-branch")))
say("   checkout(repo, 'bad..name', create = TRUE)",
    try_msg(checkout(repo, "bad..name", create = TRUE)))
say("   now on", head_name(repo))

# 6. A branch checked out in another worktree (made with command-line git).
wt <- file.path(tmp, "wt")
git_ok <- nzchar(Sys.which("git"))
if (git_ok) {
  system2("git", c("-C", path, "worktree", "add", "-q", wt, "feature"), stdout = FALSE, stderr = FALSE)
  say("6. worktree exists on 'feature'", dir.exists(wt))
  say("   checkout(repo, 'feature') in the main clone", try_msg(checkout(repo, "feature")))
  say("   main clone now on", head_name(repo))
  say("   worktree HEAD file", readLines(file.path(path, ".git", "worktrees", "wt", "HEAD")))
  if (head_name(repo) != "main") checkout(repo, "main", force = TRUE)
} else {
  say("6. worktree", "skipped: no git on PATH")
}

# --- 7. A branch known only on the remote, in a fresh clone ---------------------------------
remote <- file.path(tmp, "remote.git")
dir.create(remote)
init(remote, bare = TRUE, branch = "main")
remote_add(repo, "origin", remote)
push(repo, "origin", "refs/heads/main")
push(repo, "origin", "refs/heads/feature")
clone2 <- clone(remote, file.path(tmp, "clone2"), progress = FALSE)
say("7. fresh clone on", head_name(clone2))
say("   local branches", paste(names(branches(clone2, flags = "local")), collapse = ", "))
say("   remote branches", paste(names(branches(clone2, flags = "remote")), collapse = ", "))
say("   checkout(clone2, 'feature') with no local branch", try_msg(checkout(clone2, "feature")))
say("   now on", head_name(clone2))
if (head_name(clone2) != "feature") {
  rb <- branches(clone2, flags = "remote")[["origin/feature"]]
  lb <- branch_create(lookup(clone2, branch_target(rb)), "feature")
  branch_set_upstream(lb, "origin/feature")
  say("   after branch_create + set_upstream + checkout", try_msg(checkout(clone2, "feature")))
  say("   now on", head_name(clone2))
  say("   upstream", branch_get_upstream(repository_head(clone2))$name)
}

# --- 8. R1.5: a bare remote made beforehand on 'master', init pushes 'main' ----------------
remote3 <- file.path(tmp, "remote3.git")
dir.create(remote3)
init(remote3, bare = TRUE, branch = "master")
dir.create(file.path(tmp, "src"))
src <- init(file.path(tmp, "src"), branch = "main")
config(src, user.name = "probe", user.email = "probe@example.com")
commit_file(src, "a.txt", "a", "init")
remote_add(src, "origin", remote3)
push(src, "origin", "refs/heads/main")
c_before <- clone(remote3, file.path(tmp, "clone-before"), progress = FALSE)
say("8. remote HEAD names master, main pushed: clone on", head_name(c_before))
say("   files checked out", paste(setdiff(list.files(file.path(tmp, "clone-before")), ".git"), collapse = ", "))
writeBin(charToRaw("ref: refs/heads/main\n"), file.path(remote3, "HEAD"))
c_after <- clone(remote3, file.path(tmp, "clone-after"), progress = FALSE)
say("   after writing HEAD as bytes: clone on", head_name(c_after))
say("   files checked out", paste(setdiff(list.files(file.path(tmp, "clone-after")), ".git"), collapse = ", "))

# 8b. The same repoint done BEFORE the first push, which is when init would do it.
remote4 <- file.path(tmp, "remote4.git")
dir.create(remote4)
init(remote4, bare = TRUE, branch = "master")
writeBin(charToRaw("ref: refs/heads/main\n"), file.path(remote4, "HEAD"))
say("8b. empty bare repo still is_empty() after repoint", is_empty(repository(remote4)))
remote_set_url(src, "origin", remote4)
push(src, "origin", "refs/heads/main")
c4 <- clone(remote4, file.path(tmp, "clone4"), progress = FALSE)
say("    repoint before first push: clone on", head_name(c4))

unlink(tmp, recursive = TRUE)
