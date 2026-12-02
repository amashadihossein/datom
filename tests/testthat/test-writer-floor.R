# The writer floor from 0.3.0 (R3.8, R5.10; decisions 16, 18, 19).
#
# `min_writer_version` in `.datom/project.yaml` names the lowest datom that may
# write to a repo. From 0.3.0 datom sets it: init writes it, and the repoint
# (`datom_repo_set_data_store()`) raises it inside its own commit. The four
# `datom_repo_*` commands that commit or push pull first and refuse when the
# installed datom is below it; three of them never raise it.
#
# Real projects throughout (folder git remote, local store; no AWS, no GitHub).
# --- fixtures -------------------------------------------------------------------
wf_yaml <- function(path) yaml::read_yaml(fs::path(path, ".datom", "project.yaml"))
# Set the floor in the clone's project.yaml, by hand, and commit it (pushed
# unless `push = FALSE`). NULL removes the field, as in a repo made before 0.3.0.
wf_set_floor <- function(path, version, push = TRUE) {
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  cfg <- yaml::read_yaml(yaml_path)
  cfg$min_writer_version <- version
  yaml::write_yaml(cfg, yaml_path)
  git_commit_files(path, ".datom/project.yaml", "Set the writer floor", push = push)
}
wf_snapshot <- function(fx) {
  list(
    clone = snapshot_clone(fx$repo),
    remote = snapshot_remote(fx),
    storage = snapshot_storage(fx)
  )
}
# The paths one commit changed, against its first parent.
wf_commit_paths <- function(path, sha = "HEAD") {
  repo <- git2r::repository(path)
  commit <- git2r::revparse_single(repo, sha)
  parent <- git2r::parents(commit)[[1]]
  d <- git2r::diff(git2r::tree(parent), git2r::tree(commit))
  sort(vapply(d$files, function(f) f$new_file, character(1)))
}
wf_head <- function(path) git2r::sha(git2r::last_commit(git2r::repository(path)))
wf_set_store <- function(fx, conn = fx$conn) {
  datom_repo_set_data_store(conn, datom_store_local(file.path(fx$root, "storage-moved")))
}
wf_attach_gov <- function(fx, conn = fx$conn) {
  datom_repo_attach_governance(
    conn,
    gov_repo_url = "https://github.com/example/acme-gov",
    gov_store = datom_store_local(file.path(fx$root, "gov-storage"))
  )
}
wf_build_r <- "build <- function() NULL"
wf_commit <- function(fx, conn = fx$conn, push = TRUE) {
  writeLines(wf_build_r, file.path(fx$repo, "build.R"))
  datom_repo_commit(conn, "Add build script", paths = "build.R", push = push)
}
wf_push <- function(fx, conn = fx$conn) datom_repo_push(conn)
wf_commands <- list(
  set_data_store = wf_set_store,
  attach_governance = wf_attach_gov,
  commit = wf_commit,
  commit_no_push = function(fx) wf_commit(fx, push = FALSE),
  push = wf_push
)
# --- init writes the floor ------------------------------------------------------
test_that("datom_init_repo() writes the writer floor into the first project.yaml", {
  fx <- local_interrupt_project()
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  expect_identical(.datom_min_writer_version, "0.3.0")
  # In the first commit, so the remote has it too.
  expect_identical(wf_head(fx$repo), unname(snapshot_remote(fx)))
})
test_that("the installed datom satisfies the floor it writes", {
  # Whoever raises .datom_min_writer_version bumps DESCRIPTION in the same
  # change, or every build refuses its own repos.
  expect_true(utils::packageVersion("datom") >=
                as.package_version(.datom_min_writer_version))
})
# --- every datom_repo_* command that commits or pushes checks it ----------------
for (cmd in names(wf_commands)) {
  test_that(paste0("datom_repo_", cmd, "() refuses below the writer floor, changing nothing"), {
    fx <- local_interrupt_project()
    wf_set_floor(fx$repo, "99.0.0")
    # A commit the remote lacks, so the push has something to send.
    writeLines("x", file.path(fx$repo, "local.R"))
    git_commit_files(fx$repo, "local.R", "Local work", push = FALSE)
    # The user file the commit command names, written with the same bytes it
    # writes, so the snapshot sees no change from the command's own setup.
    writeLines(wf_build_r, file.path(fx$repo, "build.R"))
    before <- wf_snapshot(fx)
    expect_error(
      suppressMessages(wf_commands[[cmd]](fx)),
      class = "datom_writer_floor"
    )
    expect_identical(wf_snapshot(fx), before)
  })
}
test_that("the datom_repo_* commands pull before checking, so a teammate's floor binds them", {
  fx <- local_interrupt_project()
  b <- local_second_clone(fx)
  wf_set_floor(b$repo, "99.0.0")
  for (cmd in c("set_data_store", "attach_governance", "commit", "push")) {
    expect_error(
      suppressMessages(wf_commands[[cmd]](fx)),
      class = "datom_writer_floor",
      info = cmd
    )
  }
})
test_that("datom_repo_commit(push = FALSE) checks the clone as it is, without pulling", {
  fx <- local_interrupt_project()
  b <- local_second_clone(fx)
  wf_set_floor(b$repo, "99.0.0")
  head_before <- wf_head(fx$repo)
  sha <- suppressMessages(wf_commit(fx, push = FALSE))
  expect_false(is.null(sha))
  # Committed on top of this clone's own HEAD: the teammate's commit was not
  # pulled in.
  parents <- git2r::parents(git2r::revparse_single(git2r::repository(fx$repo), sha))
  expect_length(parents, 1L)
  expect_identical(git2r::sha(parents[[1]]), head_before)
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
})
# --- the repoint raises the floor; the other three do not -----------------------
test_that("datom_repo_set_data_store() raises an absent floor in its own commit", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  expect_null(wf_yaml(fx$repo)$min_writer_version)
  head_before <- wf_head(fx$repo)
  sha <- suppressMessages(wf_set_store(fx))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  # One commit, the repoint's own, holding only project.yaml; and pushed.
  parent <- git2r::parents(git2r::revparse_single(git2r::repository(fx$repo), sha))[[1]]
  expect_identical(git2r::sha(parent), head_before)
  expect_identical(wf_commit_paths(fx$repo, sha), ".datom/project.yaml")
  expect_identical(unname(snapshot_remote(fx)), sha)
})
test_that("datom_repo_set_data_store() raises a lower floor", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, "0.2.0")
  suppressMessages(wf_set_store(fx))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
})
test_that("datom_repo_set_data_store() never lowers a higher floor", {
  # A floor above this build's own number, but one the installed datom still
  # meets: possible only by lowering the constant for the test.
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, "0.2.0")
  local_mocked_bindings(.datom_min_writer_version = "0.1.0")
  suppressMessages(wf_set_store(fx))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, "0.2.0")
})
test_that(".datom_floor_raised() raises absent and lower floors and leaves the rest alone", {
  low <- .datom_floor_raised(list(min_writer_version = "0.2.0"))
  expect_identical(low$min_writer_version, .datom_min_writer_version)
  expect_identical(.datom_floor_raised(list(a = 1))$min_writer_version,
                   .datom_min_writer_version)
  # Higher and equal floors are kept.
  expect_identical(.datom_floor_raised(list(min_writer_version = "9.0.0")),
                   list(min_writer_version = "9.0.0"))
  expect_identical(.datom_floor_raised(list(min_writer_version = "0.3.0")),
                   list(min_writer_version = "0.3.0"))
  # A value that will not parse is left for the floor check to refuse.
  expect_identical(.datom_floor_raised(list(min_writer_version = "not-a-version")),
                   list(min_writer_version = "not-a-version"))
})
for (cmd in c("attach_governance", "commit", "push")) {
  test_that(paste0("datom_repo_", cmd, "() checks the floor but never raises it"), {
    fx <- local_interrupt_project()
    wf_set_floor(fx$repo, NULL)
    writeLines("x", file.path(fx$repo, "local.R"))
    git_commit_files(fx$repo, "local.R", "Local work", push = FALSE)
    suppressMessages(wf_commands[[cmd]](fx))
    expect_null(wf_yaml(fx$repo)$min_writer_version)
    # The remote got the command's work, without the floor.
    expect_identical(unname(snapshot_remote(fx)), wf_head(fx$repo))
  })
}
test_that("datom_repo_commit() with staged files commits exactly them", {
  # The floor never rides into this command's commit, which takes the whole
  # index: only what the user staged and named goes in.
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  writeLines("helper <- 1", file.path(fx$repo, "helper.R"))
  git2r::add(git2r::repository(fx$repo), "helper.R")
  sha <- suppressMessages(wf_commit(fx))
  expect_identical(wf_commit_paths(fx$repo, sha), c("build.R", "helper.R"))
  expect_null(wf_yaml(fx$repo)$min_writer_version)
})
