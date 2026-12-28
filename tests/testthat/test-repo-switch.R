# datom_repo_switch() (R14; spec publish-branch-and-notes, task 6): moves the
# clone to another branch, records nothing, fetches and pulls nothing, and
# refuses before the checkout whenever the switch would lose a file not
# committed on this branch.
#
# Real projects throughout (folder git remote, local store), as in test-heal.R.

# --- fixtures -------------------------------------------------------------------

sw_project <- function(env = parent.frame()) {
  fx <- local_interrupt_project(env = env)
  suppressMessages(datom_write(fx$conn, data = data.frame(id = 1:3), name = "dm"))
  fx
}

sw_switch <- function(fx, ...) suppressMessages(datom_repo_switch(fx$conn, ...))

sw_branch <- function(fx) test_head_branch(git2r::repository(fx$repo))

# A branch `name` that adds or changes `files` (a named list of path = content;
# NULL removes the path), committed with git2r, then back to where HEAD was.
sw_branch_with <- function(fx, name, files, force = FALSE) {
  repo <- git2r::repository(fx$repo)
  start <- sw_branch(fx)
  git2r::branch_create(git2r::last_commit(repo), name)
  git2r::checkout(repo, name)
  for (p in names(files)) {
    full <- file.path(fx$repo, p)
    if (is.null(files[[p]])) {
      git2r::rm_file(repo, p)
      next
    }
    if (dir.exists(full)) unlink(full, recursive = TRUE)
    dir.create(dirname(full), recursive = TRUE, showWarnings = FALSE)
    writeLines(files[[p]], full)
    git2r::add(repo, p, force = force)
  }
  sig <- .datom_git_signature(repo)
  git2r::commit(repo, paste("branch", name), author = sig, committer = sig)
  git2r::checkout(repo, start)
  invisible(name)
}

# Everything a refused switch must leave as it was: HEAD, every ref, and the
# bytes of every file in the folder outside .git, ignored ones included.
sw_snapshot <- function(fx) {
  repo <- git2r::repository(fx$repo)
  files <- fs::dir_ls(fx$repo, recurse = TRUE, all = TRUE, type = "file")
  rel <- as.character(fs::path_rel(files, fx$repo))
  keep <- !grepl("(^|/)\\.git(/|$)", rel)
  list(
    head = readLines(file.path(fx$repo, ".git", "HEAD"), warn = FALSE),
    refs = sort(vapply(git2r::references(repo), function(r) r$sha %||% r$target, "")),
    files = stats::setNames(unname(tools::md5sum(files[keep])), rel[keep])[order(rel[keep])]
  )
}

sw_expect_refusal <- function(fx, class, ...) {
  before <- sw_snapshot(fx)
  err <- expect_error(sw_switch(fx, ...), class = class, inherit = FALSE)
  expect_identical(sw_snapshot(fx), before, label = class)
  invisible(err)
}

sw_msg <- function(err) gsub("\\s+", " ", cli::ansi_strip(conditionMessage(err)))

# --- what it does (AC17) -------------------------------------------------------------

test_that("it creates a branch with create = TRUE and switches between local branches (AC17)", {
  fx <- sw_project()
  head <- git2r::sha(git2r::last_commit(git2r::repository(fx$repo)))
  expect_identical(sw_switch(fx, "feature", create = TRUE), fx$conn)
  expect_identical(sw_branch(fx), "feature")
  expect_identical(git2r::sha(git2r::last_commit(git2r::repository(fx$repo))), head)
  sw_switch(fx, "main")
  expect_identical(sw_branch(fx), "main")
  sw_switch(fx, "feature")
  expect_identical(sw_branch(fx), "feature")
})

test_that("a branch known only on the remote becomes a local branch tracking it, with no fetch (AC17)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  writeLines("x <- 1", file.path(fx$repo, "analysis.R"))
  suppressMessages(datom_repo_commit(fx$conn, "code", paths = "analysis.R"))
  b <- local_second_clone(fx)
  repo_b <- git2r::repository(b$repo)
  expect_false("feature" %in% names(git2r::branches(repo_b, flags = "local")))
  remote_refs <- vapply(git2r::branches(repo_b, flags = "remote"), git2r::branch_target, "")
  suppressMessages(datom_repo_switch(b$conn, "feature"))
  expect_identical(test_head_branch(repo_b), "feature")
  upstream <- git2r::branch_get_upstream(git2r::repository_head(repo_b))
  expect_identical(upstream$name, "origin/feature")
  expect_true(file.exists(file.path(b$repo, "analysis.R")))
  expect_identical(vapply(git2r::branches(repo_b, flags = "remote"), git2r::branch_target, ""),
                   remote_refs)
})

test_that("it neither fetches nor pulls: a newer remote commit stays on the remote (R14.5)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  sw_switch(fx, "main")
  b <- local_second_clone(fx)
  suppressMessages(datom_write(b$conn, data = data.frame(id = 1:5), name = "dm"))
  tip <- git2r::sha(git2r::last_commit(git2r::repository(fx$repo)))
  sw_switch(fx, "feature")
  sw_switch(fx, "main")
  expect_identical(git2r::sha(git2r::last_commit(git2r::repository(fx$repo))), tip)
})

test_that("an uncommitted change that does not clash comes along (AC17, P6)", {
  fx <- sw_project()
  sw_branch_with(fx, "feature", list(other.R = "y <- 2"))
  path <- file.path(fx$repo, "README.md")
  writeLines(c(readLines(path), "edited"), path)
  writeLines("draft", file.path(fx$repo, "NOTES.md"))
  bytes <- tools::md5sum(c(path, file.path(fx$repo, "NOTES.md")))
  sw_switch(fx, "feature")
  expect_identical(sw_branch(fx), "feature")
  expect_identical(tools::md5sum(c(path, file.path(fx$repo, "NOTES.md"))), bytes)
})

test_that("it switches from a detached HEAD (AC18)", {
  fx <- sw_project()
  repo <- git2r::repository(fx$repo)
  git2r::checkout(git2r::last_commit(repo))
  expect_true(git2r::is_detached(repo))
  sw_switch(fx, "main")
  expect_identical(sw_branch(fx), "main")
  git2r::checkout(git2r::last_commit(repo))
  sw_switch(fx, "from-detached", create = TRUE)
  expect_identical(sw_branch(fx), "from-detached")
})

test_that("already on the branch it does nothing and says so (R14.6)", {
  fx <- sw_project()
  before <- sw_snapshot(fx)
  expect_message(datom_repo_switch(fx$conn, "main"), "Already on")
  expect_identical(sw_snapshot(fx), before)
})

test_that("after switching back, a write refused off the publish branch goes through with the same conn (AC19)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  expect_error(suppressMessages(datom_write(fx$conn, data = data.frame(id = 1:4), name = "dm")),
               class = "datom_not_publish_branch")
  sw_switch(fx, "main")
  expect_identical(
    suppressMessages(datom_write(fx$conn, data = data.frame(id = 1:4), name = "dm"))$action, "full"
  )
})

test_that("it works on any branch and in a repo that records no publish branch (R14.8)", {
  fx <- sw_project()
  path <- file.path(fx$repo, ".datom", "project.yaml")
  cfg <- yaml::read_yaml(path)
  cfg$publish_branch <- NULL
  yaml::write_yaml(cfg, path)
  git_commit_files(fx$repo, ".datom/project.yaml", "old repo")
  sw_switch(fx, "feature", create = TRUE)
  sw_switch(fx, "main")
  expect_identical(sw_branch(fx), "main")
})

test_that("it records nothing of its own (I7)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  before <- sw_snapshot(fx)$files
  sw_switch(fx, "main")
  sw_switch(fx, "feature")
  expect_identical(sw_snapshot(fx)$files, before)
})

# --- refusals, each changing nothing (AC18, R14.6) ------------------------------------

test_that("it refuses an invalid branch name and a bad create (R14.6)", {
  fx <- sw_project()
  for (bad in list("bad..name", "", "a b", "a\"b", NULL, 1L, c("a", "b"))) {
    sw_expect_refusal(fx, "datom_invalid_branch_name", bad)
  }
  expect_error(sw_switch(fx, "x", create = NA), "create")
})

test_that("create = TRUE refuses a name that exists, the current branch and a remote-only one included (decision 25)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  err <- sw_expect_refusal(fx, "datom_branch_exists", "feature", create = TRUE)
  expect_match(sw_msg(err), "datom_repo_switch(conn, \"feature\")", fixed = TRUE)
  sw_expect_refusal(fx, "datom_branch_exists", "main", create = TRUE)
  suppressMessages(datom_repo_push(fx$conn))
  b <- local_second_clone(fx)
  fx_b <- list(repo = b$repo, conn = b$conn)
  err <- sw_expect_refusal(fx_b, "datom_branch_exists", "feature", create = TRUE)
  expect_match(sw_msg(err), "on the remote", fixed = TRUE)
})

test_that("a branch found nowhere is refused, naming create = TRUE and datom_pull() (R14.6)", {
  fx <- sw_project()
  err <- sw_expect_refusal(fx, "datom_branch_not_found", "nope")
  expect_match(sw_msg(err), "create = TRUE", fixed = TRUE)
  expect_match(sw_msg(err), "datom_pull(conn)", fixed = TRUE)
})

test_that("a merge in progress is refused, naming datom_pull(finish_merge = TRUE) (R14.6)", {
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  sw_switch(fx, "main")
  writeLines(git2r::sha(git2r::last_commit(git2r::repository(fx$repo))),
             file.path(fx$repo, ".git", "MERGE_HEAD"))
  err <- sw_expect_refusal(fx, "datom_merge_in_progress", "feature")
  expect_match(sw_msg(err), "datom_pull(conn, finish_merge = TRUE)", fixed = TRUE)
})

test_that("on a branch with no commits yet it refuses with the no-commits stop (AC25, decision 33)", {
  fx <- sw_project()
  writeBinHead <- function() {
    writeBin(charToRaw("ref: refs/heads/datom-test-unborn\n"), file.path(fx$repo, ".git", "HEAD"))
  }
  writeBinHead()
  err <- sw_expect_refusal(fx, "datom_branch_no_commits", "main")
  expect_false(grepl("datom_repo_switch|git ", sw_msg(err)))
})

# --- files at risk (AC23, AC24; decisions 29, 32) -------------------------------------

test_that("an uncommitted change to a file the branches hold differently is refused, naming it (R14.3)", {
  fx <- sw_project()
  sw_branch_with(fx, "feature", list(README.md = "the branch's readme"))
  path <- file.path(fx$repo, "README.md")
  writeLines("my edit", path)
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "README.md")
  expect_match(sw_msg(err), "README.md", fixed = TRUE)
  expect_false(grepl("git ", sw_msg(err)))
})

test_that("an untracked file the other branch tracks is refused (R14.3)", {
  fx <- sw_project()
  sw_branch_with(fx, "feature", list(NOTES.md = "branch notes"))
  writeLines("my notes", file.path(fx$repo, "NOTES.md"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "NOTES.md")
})

test_that("an ignored file under input_files/ that the other branch tracks is refused (AC23)", {
  fx <- sw_project()
  sw_branch_with(fx, "feature", list("input_files/a.csv" = "branch copy"), force = TRUE)
  dir.create(file.path(fx$repo, "input_files"), showWarnings = FALSE)
  writeLines("USER DATA", file.path(fx$repo, "input_files", "a.csv"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "input_files/a.csv")
  expect_identical(readLines(file.path(fx$repo, "input_files", "a.csv")), "USER DATA")
})

test_that("an ignored folder the other branch has as a file, and the reverse, are refused (AC24)", {
  # Folder here, file there: libgit2 would delete the folder with no error.
  fx <- sw_project()
  sw_branch_with(fx, "feature", list(input_files = "a file named input_files"), force = TRUE)
  dir.create(file.path(fx$repo, "input_files"), showWarnings = FALSE)
  writeLines("USER DATA", file.path(fx$repo, "input_files", "mine.csv"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "input_files/mine.csv")
  # File here, folder there.
  fx <- sw_project()
  sw_branch_with(fx, "other", list("out.txt/file.txt" = "branch"), force = TRUE)
  writeLines("USER DATA", file.path(fx$repo, "out.txt"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "other")
  expect_identical(err$files, "out.txt")
})

test_that("an ignored file differing from a target path only in case is refused (decision 37)", {
  # On a case-insensitive disk the target's input_files/mine.csv would land on
  # the user's input_files/Mine.csv, and libgit2 overwrites ignored files. The
  # same refusal on a case-sensitive disk is harmless.
  fx <- sw_project()
  sw_branch_with(fx, "feature", list("input_files/mine.csv" = "branch copy"), force = TRUE)
  dir.create(file.path(fx$repo, "input_files"), showWarnings = FALSE)
  writeLines("USER DATA", file.path(fx$repo, "input_files", "Mine.csv"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "input_files/Mine.csv")
  expect_identical(readLines(file.path(fx$repo, "input_files", "Mine.csv")), "USER DATA")
})

test_that("a folder differing from a target path only in case is expanded and refused (decision 37)", {
  # The target tracks Notes/a.R; the untracked folder here is notes/. A folder no
  # fixture creates, so the branch records the name as given even on a
  # case-insensitive disk.
  fx <- sw_project()
  sw_branch_with(fx, "feature", list("Notes/a.R" = "branch copy"))
  expect_true("Notes/a.R" %in% names(.datom_tree_blobs(git2r::tree(git2r::lookup(
    git2r::repository(fx$repo),
    git2r::branch_target(git2r::branches(git2r::repository(fx$repo), flags = "local")[["feature"]])
  )))))
  unlink(file.path(fx$repo, "Notes"), recursive = TRUE)
  dir.create(file.path(fx$repo, "notes"), showWarnings = FALSE)
  writeLines("mine", file.path(fx$repo, "notes", "a.R"))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_identical(err$files, "notes/a.R")
})

test_that("an ignored file the other branch does not touch is carried, not refused (R14.3)", {
  fx <- sw_project()
  sw_branch_with(fx, "feature", list(other.R = "y <- 2"))
  dir.create(file.path(fx$repo, "input_files"), showWarnings = FALSE)
  writeLines("USER DATA", file.path(fx$repo, "input_files", "keep.csv"))
  sw_switch(fx, "feature")
  expect_identical(readLines(file.path(fx$repo, "input_files", "keep.csv")), "USER DATA")
})

test_that("the refusal names at most ten files, then how many more (R14.3)", {
  fx <- sw_project()
  files <- stats::setNames(as.list(paste("branch", 1:12)), sprintf("f%02d.md", 1:12))
  sw_branch_with(fx, "feature", files)
  for (p in names(files)) writeLines("mine", file.path(fx$repo, p))
  err <- sw_expect_refusal(fx, "datom_switch_would_overwrite", "feature")
  expect_length(err$files, 12L)
  expect_match(sw_msg(err), "and 2 more", fixed = TRUE)
  expect_false(grepl("f11.md", sw_msg(err), fixed = TRUE))
})

# --- other working folders (R14.6; design 6.4) ---------------------------------------

test_that("a branch checked out in another working folder is refused, from either side (R14.6)", {
  skip_if(!nzchar(Sys.which("git")), "needs command-line git to make a worktree")
  fx <- sw_project()
  sw_switch(fx, "feature", create = TRUE)
  sw_switch(fx, "main")
  wt <- file.path(fx$root, "wt")
  rc <- system2("git", c("-C", fx$repo, "worktree", "add", "-q", wt, "feature"),
                stdout = FALSE, stderr = FALSE)
  skip_if(rc != 0L, "git worktree add failed")
  # The main clone asks for the branch the linked folder holds.
  sw_expect_refusal(fx, "datom_branch_in_worktree", "feature")
  # Some Windows builds of git write a Unix-style path (/cygdrive/d/...) into the
  # linked folder, which git2r cannot follow. The check above does not need it.
  skip_if(is.null(git2r::discover_repository(wt)), "git2r cannot open this git's worktree")
  # The linked folder asks for the branch the main clone holds.
  conn_wt <- fx$conn
  conn_wt$path <- wt
  repo_wt <- git2r::repository(wt)
  head_wt <- readLines(file.path(repo_wt$path, "HEAD"))
  expect_error(suppressMessages(datom_repo_switch(conn_wt, "main")),
               class = "datom_branch_in_worktree", inherit = FALSE)
  expect_identical(readLines(file.path(repo_wt$path, "HEAD")), head_wt)
  expect_identical(sort(.datom_branches_in_other_worktrees(repo_wt)), "main")
  expect_identical(.datom_branches_in_other_worktrees(git2r::repository(fx$repo)), "feature")
})

test_that("a reader connection is refused (R14.1)", {
  fx <- sw_project()
  expect_error(datom_repo_switch(fx$reader, "main"), "developer")
})
