# The publish-branch rule (#156; spec publish-branch-and-notes, task 4): every
# command that publishes from the clone to storage runs only on the branch the
# repo records as `publish_branch`, and a repo that records none is refused on
# every branch. A refusal changes nothing: the clone's files, its HEAD, the
# remote's branches and storage are compared before and after.
#
# Real projects throughout (folder git remote, local store), as in test-heal.R.
# Task 4 covers datom_write() (every route), datom_write_set() and datom_sync();
# the direct calls of datom_repo_set_data_store(), datom_repo_attach_governance()
# and datom_validate(fix = TRUE) are task 5's.

# --- fixtures -------------------------------------------------------------------

pb_df <- function(n = 3L, tag = "a") {
  data.frame(id = seq_len(n), val = rep(tag, n), stringsAsFactors = FALSE)
}

pb_write <- function(conn, name, n = 3L, tag = "a", ...) {
  suppressMessages(datom_write(conn, data = pb_df(n, tag), name = name, ...))
}

# A project with `dm` written on its publish branch, and an input file waiting
# for datom_sync(). A product repo when `product = TRUE`, owning set "adam".
pb_project <- function(product = FALSE, ..., env = parent.frame()) {
  fx <- if (product) {
    local_interrupt_project(mode = "product", set = "adam", ..., env = env)
  } else {
    local_interrupt_project(..., env = env)
  }
  fx$dm <- pb_write(fx$conn, "dm")
  fx
}

# Everything a refusal must leave as it was. The clone's HEAD is read from the
# HEAD file, so a HEAD with no commit (an unborn branch) can be compared too.
pb_snapshot <- function(fx) {
  files <- fs::dir_ls(fx$repo, recurse = TRUE, all = TRUE, type = "file")
  rel <- as.character(fs::path_rel(files, fx$repo))
  keep <- !grepl("(^|/)\\.git(/|$)", rel)
  repo <- git2r::repository(fx$repo)
  list(
    head = readLines(file.path(fx$repo, ".git", "HEAD"), warn = FALSE),
    refs = sort(vapply(git2r::references(repo), function(r) r$sha %||% r$target, "")),
    files = stats::setNames(unname(tools::md5sum(files[keep])), rel[keep])[order(rel[keep])],
    remote = snapshot_remote(fx),
    storage = snapshot_storage(fx)
  )
}

pb_new_branch <- function(fx, name = "feature") {
  repo <- git2r::repository(fx$repo)
  git2r::branch_create(git2r::last_commit(repo), name)
  git2r::checkout(repo, name)
  invisible(name)
}

pb_detach <- function(fx) {
  repo <- git2r::repository(fx$repo)
  git2r::checkout(git2r::last_commit(repo))
  stopifnot(git2r::is_detached(repo))
}

# HEAD names a branch with no commits while `main` has them: what
# `git checkout --orphan` leaves (decision 33).
pb_unborn <- function(fx) {
  writeBin(charToRaw("ref: refs/heads/datom-test-unborn\n"),
           file.path(fx$repo, ".git", "HEAD"))
}

# An old repo: `publish_branch` replaced by `value` (removed when NULL),
# committed and pushed, so the clone is clean.
pb_record <- function(fx, value) {
  path <- file.path(fx$repo, ".datom", "project.yaml")
  cfg <- yaml::read_yaml(path)
  cfg["publish_branch"] <- list(value)
  if (is.null(value)) cfg$publish_branch <- NULL
  yaml::write_yaml(cfg, path)
  git_commit_files(fx$repo, ".datom/project.yaml", "edit publish_branch")
}

# The covered commands of task 4, each as a function of the project. Inputs a
# command needs (an input file, a preview, a member record) are made before the
# snapshot, by `prepare`.
pb_commands <- list(
  datom_write = list(
    run = function(fx) datom_write(fx$conn, data = pb_df(5L, "b"), name = "dm")
  ),
  datom_write_name_only = list(
    fn = "datom_write",
    run = function(fx) datom_write(fx$conn, name = "dm")
  ),
  datom_write_mirror = list(
    fn = "datom_write",
    run = function(fx) datom_write(fx$conn)
  ),
  datom_sync = list(
    prepare = function(fx) {
      skip_if_not_installed("rio")
      fs::dir_create(file.path(fx$repo, "input_files"))
      utils::write.csv(pb_df(4L, "c"), file.path(fx$repo, "input_files", "lb.csv"),
                       row.names = FALSE)
      fx$preview <- suppressMessages(datom_sync_manifest(fx$conn))
      fx
    },
    run = function(fx) datom_sync(fx$conn, fx$preview)
  ),
  datom_write_set = list(
    product = TRUE,
    prepare = function(fx) {
      fx$member <- datom_member(fx$conn, "dm", fx$dm$metadata_sha)
      fx
    },
    run = function(fx) datom_write_set(fx$conn, list(fx$member), tags = list(v = "1"))
  )
)

# Run `cmd` in the state `set_state` makes, expecting a refusal of `class` that
# changes nothing and names the command in its header. Returns the condition.
pb_expect_refusal <- function(cmd_name, set_state, class) {
  cmd <- pb_commands[[cmd_name]]
  fx <- pb_project(product = isTRUE(cmd$product), env = parent.frame())
  if (!is.null(cmd$prepare)) fx <- cmd$prepare(fx)
  set_state(fx)
  before <- pb_snapshot(fx)
  err <- expect_error(suppressMessages(cmd$run(fx)), class = class, inherit = FALSE)
  expect_identical(pb_snapshot(fx), before, label = paste(cmd_name, class))
  expect_identical(as.character(conditionCall(err)[[1]]), cmd$fn %||% cmd_name,
                   label = paste(cmd_name, "header"))
  invisible(err)
}

pb_msg <- function(err) gsub("\\s+", " ", cli::ansi_strip(conditionMessage(err)))

# --- off the publish branch (AC3) -------------------------------------------------

test_that("every covered write refuses on another branch, changing nothing (AC3, P1)", {
  for (nm in names(pb_commands)) {
    err <- pb_expect_refusal(nm, pb_new_branch, "datom_not_publish_branch")
    expect_identical(err$publish_branch, "main")
    expect_identical(err$current_branch, "feature")
    msg <- pb_msg(err)
    expect_match(msg, "\"feature\"", fixed = TRUE)
    expect_match(msg, "datom_repo_switch(conn, \"main\")", fixed = TRUE)
    expect_false(grepl("git (checkout|switch)", msg))
  }
})

test_that("the same writes go through on the publish branch (AC7)", {
  fx <- pb_project()
  expect_identical(pb_write(fx$conn, "dm", 5L, "b")$action, "full")
  expect_identical(nrow(as.data.frame(suppressMessages(datom_read(fx$reader, "dm")))), 5L)
})

test_that("a repo recording another publish branch writes on it and refuses on main (AC6)", {
  fx <- local_interrupt_project(publish_branch = "release")
  expect_identical(test_head_branch(git2r::repository(fx$repo)), "release")
  expect_no_error(pb_write(fx$conn, "dm"))
  pb_new_branch(fx, "main")
  err <- expect_error(pb_write(fx$conn, "dm", 5L, "b"),
                      class = "datom_not_publish_branch", inherit = FALSE)
  expect_identical(err$publish_branch, "release")
  expect_match(pb_msg(err), "datom_repo_switch(conn, \"release\")", fixed = TRUE)
})

test_that("advice naming a branch with a quote in it is valid R", {
  # No valid branch name holds a quote any more (decision 34), so the quoting is
  # a guard; it is tested on the two stops directly. The advice must quote the
  # name as R would, not wrap it in bare quotes.
  want <- "datom_repo_switch(conn, \"a\\\"b\")"
  err <- expect_error(.datom_stop_not_publish_branch("a\"b", "feature", NULL),
                      class = "datom_not_publish_branch")
  expect_match(pb_msg(err), want, fixed = TRUE)
  fx <- pb_project()
  pb_detach(fx)
  err <- expect_error(.datom_git_branch(fx$repo, switch_to = "a\"b"),
                      class = "datom_detached_head")
  expect_match(pb_msg(err), want, fixed = TRUE)
  # The advice parses as R, and its branch argument is the name itself.
  expect_identical(parse(text = want)[[1]][[3]], "a\"b")
})

# --- a repo with no usable publish branch (AC4, R5) --------------------------------

test_that("every covered write refuses in a repo that records no publish branch, on any branch (AC4)", {
  for (nm in names(pb_commands)) {
    for (branch in c("publish", "other")) {
      err <- pb_expect_refusal(nm, function(fx) {
        pb_record(fx, NULL)
        if (branch == "other") pb_new_branch(fx)
      }, "datom_no_publish_branch")
      expect_null(err$found)
      msg <- pb_msg(err)
      expect_match(msg, "Found: nothing", fixed = TRUE)
      expect_match(msg, paste0("Installed datom is ", utils::packageVersion("datom")), fixed = TRUE)
      expect_match(msg, "install the datom release it was made with", fixed = TRUE)
      expect_match(msg, "create a new project with this release", fixed = TRUE)
      expect_false(grepl("edit|project.yaml by hand", msg, ignore.case = TRUE))
    }
  }
})

test_that("a recorded publish_branch that is not a branch name is refused like a missing one (decision 18)", {
  for (case in list(list(value = "main branch", shown = "\"main branch\", not a valid branch name"),
                    list(value = "", shown = "\"\", not a valid branch name"),
                    list(value = TRUE, shown = "TRUE, not a branch name"),
                    list(value = list("main", "dev"), shown = "not a branch name"))) {
    err <- pb_expect_refusal("datom_write", function(fx) pb_record(fx, case$value),
                             "datom_no_publish_branch")
    expect_match(pb_msg(err), case$shown, fixed = TRUE)
  }
})

test_that("a project.yaml removed after connecting counts as no publish branch (decision 30)", {
  for (nm in c("datom_write", "datom_write_name_only", "datom_write_mirror")) {
    err <- pb_expect_refusal(nm, function(fx) {
      fs::file_delete(file.path(fx$repo, ".datom", "project.yaml"))
    }, "datom_no_publish_branch")
    expect_match(pb_msg(err), "Found: nothing", fixed = TRUE)
  }
})

test_that("reads keep working in a repo that records no publish branch (AC5, R5.2)", {
  fx <- pb_project()
  pb_record(fx, NULL)
  expect_identical(nrow(as.data.frame(suppressMessages(datom_read(fx$conn, "dm")))), 3L)
  expect_identical(nrow(as.data.frame(suppressMessages(datom_read(fx$reader, "dm")))), 3L)
  expect_identical(nrow(datom_history(fx$conn, "dm")), 1L)
  expect_true("dm" %in% suppressMessages(datom_list(fx$conn))$name)
  pb_new_branch(fx)
  expect_identical(nrow(as.data.frame(suppressMessages(datom_read(fx$conn, "dm")))), 3L)
})

# --- the order of the checks (AC20, first half; decision 20) ----------------------

test_that("off the publish branch, a writer floor above this build is the refusal (AC20)", {
  fx <- pb_project()
  pb_new_branch(fx)
  write_writer_floor(fx$repo, "999.0.0")
  expect_error(pb_write(fx$conn, "dm", 5L, "b"), class = "datom_writer_floor", inherit = FALSE)
})

test_that("a detached HEAD in a repo with no publish branch gets the no-publish-branch refusal", {
  fx <- pb_project()
  pb_record(fx, NULL)
  pb_detach(fx)
  expect_error(pb_write(fx$conn, "dm", 5L, "b"), class = "datom_no_publish_branch",
               inherit = FALSE)
})

# --- no branch to name (AC22, AC25; decisions 27, 28, 31, 33) ------------------------

test_that("on a detached HEAD each covered write stops naming datom_repo_switch(), not git (AC22)", {
  for (nm in names(pb_commands)) {
    err <- pb_expect_refusal(nm, pb_detach, "datom_detached_head")
    msg <- pb_msg(err)
    expect_match(msg, "datom_repo_switch(conn, \"main\")", fixed = TRUE)
    expect_false(grepl("git checkout", msg, fixed = TRUE))
  }
})

test_that("on a branch with no commits yet each covered write says so, with no way out (AC25)", {
  for (nm in names(pb_commands)) {
    err <- pb_expect_refusal(nm, pb_unborn, "datom_branch_no_commits")
    expect_false(inherits(err, "datom_detached_head"))
    msg <- pb_msg(err)
    expect_match(msg, "no commits yet", fixed = TRUE)
    expect_false(grepl("detached|datom_repo_switch|git ", msg))
  }
})

test_that(".datom_git_branch() names no branch in its detached advice unless told one", {
  fx <- pb_project()
  pb_detach(fx)
  err <- expect_error(.datom_git_branch(fx$repo), class = "datom_detached_head")
  expect_match(pb_msg(err), "datom_repo_switch(conn, \"<branch>\")", fixed = TRUE)
})

test_that("a connection with no clone passes the branch check quietly (R2.2)", {
  fx <- pb_project()
  expect_null(.datom_check_publish_branch(fx$reader))
})

# --- a pull's manifest-conflict step never checks the branch (AC5, I4, R3.2) ----------

# A clone `b` whose write of `lb` committed and broke at its push, while the
# project's own clone wrote `ae`: `b`'s next pull conflicts only in the manifest.
pb_diverged <- function(env = parent.frame()) {
  fx <- local_interrupt_project(env = env)
  pb_write(fx$conn, "dm")
  b <- local_second_clone(fx)
  local({
    local_break_at("push", "lb")
    expect_error(pb_write(b$conn, "lb", 5L, "b"), class = "datom_test_break")
  })
  pb_write(fx$conn, "ae")
  list(fx = fx, b = b)
}

test_that("datom_pull() finishes a manifest-only conflict on a branch that is not the publish branch (AC5)", {
  s <- pb_diverged()
  repo_b <- git2r::repository(s$b$repo)
  git2r::branch_rename(git2r::repository_head(repo_b), "feature")
  expect_identical(test_head_branch(repo_b), "feature")
  expect_false(is.null(git2r::branch_get_upstream(git2r::repository_head(repo_b))))
  expect_no_error(suppressMessages(datom_pull(s$b$conn)))
  expect_false(fs::file_exists(file.path(s$b$repo, ".git", "MERGE_HEAD")))
  expect_identical(length(git2r::parents(git2r::last_commit(repo_b))), 2L)
})

test_that("datom_pull() finishes a manifest-only conflict in a repo that records no publish branch (AC5)", {
  s <- pb_diverged()
  pb_record(s$fx, NULL)  # the teammate's side drops the key; it merges cleanly
  expect_no_error(suppressMessages(datom_pull(s$b$conn)))
  expect_false(fs::file_exists(file.path(s$b$repo, ".git", "MERGE_HEAD")))
  cfg <- yaml::read_yaml(file.path(s$b$repo, ".datom", "project.yaml"))
  expect_null(cfg$publish_branch)
})

# === task 5: the commands that call the branch check directly ======================

pb_direct <- list(
  datom_repo_set_data_store = list(
    prepare = function(fx) {
      fx$new_store <- suppressMessages(datom_store_local(file.path(fx$root, "new-store")))
      fx
    },
    run = function(fx) datom_repo_set_data_store(fx$conn, fx$new_store)
  ),
  datom_repo_attach_governance = list(
    prepare = function(fx) {
      fx$gov_dir <- file.path(fx$root, "gov-storage")
      dir.create(fx$gov_dir)
      fx
    },
    run = function(fx) {
      datom_repo_attach_governance(fx$conn, "https://github.com/acme/gov.git",
                                   datom_store_local(fx$gov_dir, validate = FALSE))
    }
  ),
  datom_validate = list(
    run = function(fx) datom_validate(fx$conn, fix = TRUE)
  )
)

# As pb_expect_refusal(), for the direct callers; also checks that nothing at
# all was printed, so datom_validate(fix = TRUE) refuses before any report.
pb_expect_direct_refusal <- function(cmd_name, set_state, class, header = TRUE) {
  cmd <- pb_direct[[cmd_name]]
  fx <- pb_project(env = parent.frame())
  if (!is.null(cmd$prepare)) fx <- cmd$prepare(fx)
  set_state(fx)
  before <- pb_snapshot(fx)
  said <- character()
  err <- withCallingHandlers(
    expect_error(cmd$run(fx), class = class, inherit = FALSE),
    message = function(m) {
      said <<- c(said, conditionMessage(m))
      invokeRestart("muffleMessage")
    }
  )
  expect_identical(pb_snapshot(fx), before, label = paste(cmd_name, class))
  expect_length(said, 0L)
  if (header) {
    expect_identical(as.character(conditionCall(err)[[1]]), cmd_name,
                     label = paste(cmd_name, "header"))
  }
  invisible(err)
}

test_that("the direct callers refuse on another branch, changing nothing and printing nothing (AC3)", {
  for (nm in names(pb_direct)) {
    err <- pb_expect_direct_refusal(nm, pb_new_branch, "datom_not_publish_branch")
    expect_identical(err$current_branch, "feature")
  }
})

test_that("the direct callers refuse in a repo that records no publish branch, on any branch (AC4)", {
  for (nm in names(pb_direct)) {
    for (branch in c("publish", "other")) {
      pb_expect_direct_refusal(nm, function(fx) {
        pb_record(fx, NULL)
        if (branch == "other") pb_new_branch(fx)
      }, "datom_no_publish_branch")
    }
  }
})

test_that("the direct callers stop on a detached HEAD and on a branch with no commits", {
  for (nm in names(pb_direct)) {
    pb_expect_direct_refusal(nm, pb_detach, "datom_detached_head")
    # The two repo commands check for uncommitted files before the branch
    # (decision 20); against a branch with no commits every tracked file looks
    # uncommitted, so that check is the one that refuses. Nothing changes either
    # way, which is all decision 33 asks of state made with git directly.
    own <- nm == "datom_validate"
    pb_expect_direct_refusal(nm, pb_unborn,
                             if (own) "datom_branch_no_commits" else "datom_unfinished_work",
                             header = own)
  }
})

test_that("datom_validate() without fix still reports on another branch and in an old repo", {
  fx <- pb_project()
  pb_record(fx, NULL)
  pb_new_branch(fx)
  expect_no_error(suppressMessages(datom_validate(fx$conn)))
})

test_that("off the publish branch, the direct callers meet the writer floor first (AC20)", {
  for (nm in names(pb_direct)) {
    cmd <- pb_direct[[nm]]
    fx <- pb_project()
    if (!is.null(cmd$prepare)) fx <- cmd$prepare(fx)
    pb_new_branch(fx)
    write_writer_floor(fx$repo, "999.0.0")
    git_commit_files(fx$repo, ".datom/project.yaml", "floor", push = FALSE)
    expect_error(suppressMessages(cmd$run(fx)), class = "datom_writer_floor",
                 inherit = FALSE, label = nm)
  }
})

test_that("a conflicted project.yaml gets the merge message in the two repo commands (AC20)", {
  # Two clones change project.yaml differently; the second's pull stops with
  # the conflict, leaving the merge in progress. The merge check comes first, so
  # the floor check never reads the conflict markers.
  for (nm in c("datom_repo_set_data_store", "datom_repo_attach_governance")) {
    cmd <- pb_direct[[nm]]
    fx <- pb_project()
    if (!is.null(cmd$prepare)) fx <- cmd$prepare(fx)
    b <- local_second_clone(fx)
    edit <- function(repo, text) {
      path <- file.path(repo, ".datom", "project.yaml")
      cfg <- yaml::read_yaml(path)
      cfg$project_description <- text
      yaml::write_yaml(cfg, path)
    }
    edit(fx$repo, "one")
    git_commit_files(fx$repo, ".datom/project.yaml", "one")
    edit(b$repo, "two")
    git_commit_files(b$repo, ".datom/project.yaml", "two", push = FALSE)
    expect_error(suppressMessages(datom_pull(b$conn)))
    expect_true(fs::file_exists(file.path(b$repo, ".git", "MERGE_HEAD")))
    fx_b <- fx
    fx_b$conn <- b$conn
    expect_error(suppressMessages(cmd$run(fx_b)), class = "datom_merge_conflict",
                 inherit = FALSE, label = nm)
  }
})

test_that("publish_branch survives a writer floor raise and datom_repo_set_data_store() (AC21)", {
  fx <- pb_project()
  write_writer_floor(fx$repo, "0.2.0")
  git_commit_files(fx$repo, ".datom/project.yaml", "older floor")
  pb_write(fx$conn, "dm", 5L, "b")
  cfg <- yaml::read_yaml(file.path(fx$repo, ".datom", "project.yaml"))
  expect_identical(cfg$min_writer_version, .datom_min_writer_version)
  expect_identical(cfg$publish_branch, "main")
  suppressMessages(pb_direct$datom_repo_set_data_store$run(
    pb_direct$datom_repo_set_data_store$prepare(fx)
  ))
  cfg <- yaml::read_yaml(file.path(fx$repo, ".datom", "project.yaml"))
  expect_identical(cfg$publish_branch, "main")
})

test_that("git-only commands and the storage tools work off the publish branch and in an old repo (AC5)", {
  for (state in c("other", "old")) {
    fx <- pb_project()
    if (state == "old") pb_record(fx, NULL) else pb_new_branch(fx)
    writeLines("x <- 1", file.path(fx$repo, "analysis.R"))
    expect_no_error(suppressMessages(
      datom_repo_commit(fx$conn, "my code", paths = "analysis.R", push = FALSE)
    ))
    expect_no_error(suppressMessages(datom_repo_push(fx$conn)))
    to <- suppressMessages(datom_get_conn(
      store = datom_store(data = datom_store_local(file.path(fx$root, "copy"))),
      project_name = fx$conn$project_name
    ))
    expect_no_error(suppressMessages(datom_storage_copy(fx$conn, to)))
    expect_no_error(suppressMessages(datom_storage_delete_prefix(to, "dm")))
  }
})

test_that("the two repo commands may finish a pull's manifest-only merge before refusing (decision 36)", {
  # A pull interrupted after its merge began, with only the manifest in
  # conflict, on a branch that is not the publish branch. The commands' merge
  # check finishes that merge, as datom_pull() would on any branch, and then the
  # branch check refuses: a local merge commit, nothing pushed, nothing stored.
  for (nm in c("datom_repo_set_data_store", "datom_repo_attach_governance")) {
    s <- pb_diverged()
    cmd <- pb_direct[[nm]]
    fx_b <- s$fx
    if (!is.null(cmd$prepare)) fx_b <- cmd$prepare(fx_b)
    fx_b$conn <- s$b$conn
    repo_b <- git2r::repository(s$b$repo)
    git2r::branch_rename(git2r::repository_head(repo_b), "feature")
    git2r::fetch(repo_b, "origin")
    suppressWarnings(git2r::merge(repo_b, "origin/main", merger = .datom_git_signature(repo_b)))
    expect_true(fs::file_exists(file.path(s$b$repo, ".git", "MERGE_HEAD")), label = nm)
    head_before <- git2r::sha(git2r::last_commit(repo_b))
    remote_before <- snapshot_remote(s$fx)
    storage_before <- snapshot_storage(s$fx)
    expect_error(suppressMessages(cmd$run(fx_b)), class = "datom_not_publish_branch",
                 inherit = FALSE, label = nm)
    expect_false(fs::file_exists(file.path(s$b$repo, ".git", "MERGE_HEAD")), label = nm)
    expect_false(identical(git2r::sha(git2r::last_commit(repo_b)), head_before), label = nm)
    expect_identical(length(git2r::parents(git2r::last_commit(repo_b))), 2L, label = nm)
    expect_identical(snapshot_remote(s$fx), remote_before, label = nm)
    expect_identical(snapshot_storage(s$fx), storage_before, label = nm)
  }
})
