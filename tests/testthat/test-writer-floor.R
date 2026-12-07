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
test_that("datom_init_repo() writes the writer floor into the first project.yaml (s3cf AC15)", {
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
  test_that(paste0("datom_repo_", cmd, "() refuses below the writer floor, changing nothing (s3cf AC15)"), {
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
test_that("datom_repo_set_data_store() never lowers a higher floor (s3cf AC15)", {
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
# --- writes raise the floor in their own commit (task 5) ------------------------
wf_df <- function(n = 3L, tag = "a") {
  data.frame(id = seq_len(n), val = rep(tag, n), stringsAsFactors = FALSE)
}
wf_write <- function(conn, name = "dm", n = 3L, tag = "a") {
  suppressMessages(datom_write(conn, data = wf_df(n, tag), name = name))
}
wf_parent <- function(path, sha) {
  commit <- git2r::revparse_single(git2r::repository(path), sha)
  vapply(git2r::parents(commit), git2r::sha, character(1))
}
wf_rows_read <- function(fx, name = "dm") {
  nrow(as.data.frame(suppressMessages(datom_read(fx$reader, name))))
}
# A write of `dm` with the floor absent, stopped at its commit: the clone holds
# dm's uncommitted files and the raised floor, uncommitted.
wf_break_after_floor <- function(fx) {
  local({
    local_break_at("commit")
    expect_error(wf_write(fx$conn, n = 5L, tag = "b"), class = "datom_test_break")
  })
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  expect_null(yaml::yaml.load(.datom_git_head_file(fx$repo, ".datom/project.yaml"))$min_writer_version)
}
# The text of every message and warning `expr` gives; errors propagate.
wf_conditions <- function(expr) {
  texts <- character()
  keep <- function(c) {
    texts <<- c(texts, gsub("\\s+", " ", cli::ansi_strip(conditionMessage(c))))
  }
  value <- withCallingHandlers(
    expr,
    message = function(m) { keep(m); invokeRestart("muffleMessage") },
    warning = function(w) { keep(w); invokeRestart("muffleWarning") }
  )
  list(value = value, texts = texts)
}
wf_names_dot_datom <- function(texts) any(grepl("\".datom\"", texts, fixed = TRUE))
wf_edit_description <- function(path, text, push = TRUE) {
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  cfg <- yaml::read_yaml(yaml_path)
  cfg$project_description <- text
  yaml::write_yaml(cfg, yaml_path)
  git_commit_files(path, ".datom/project.yaml", "Describe the project", push = push)
}
test_that("datom_write() raises an absent floor in its own commit, with no commit of its own (s3cf AC15)", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  head_before <- wf_head(fx$repo)
  res <- wf_write(fx$conn)
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  expect_identical(wf_parent(fx$repo, res$commit_sha), head_before)
  expect_true(".datom/project.yaml" %in% wf_commit_paths(fx$repo, res$commit_sha))
  expect_true("dm/metadata.json" %in% wf_commit_paths(fx$repo, res$commit_sha))
  expect_identical(unname(snapshot_remote(fx)), res$commit_sha)
  # Once raised, the next write leaves the file alone.
  res2 <- wf_write(fx$conn, n = 4L, tag = "c")
  expect_false(".datom/project.yaml" %in% wf_commit_paths(fx$repo, res2$commit_sha))
})
test_that("datom_write()'s commit holds the user's staged files as before, and the floor", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  writeLines("helper <- 1", file.path(fx$repo, "helper.R"))
  git2r::add(git2r::repository(fx$repo), "helper.R")
  head_before <- wf_head(fx$repo)
  res <- wf_write(fx$conn)
  expect_identical(wf_parent(fx$repo, res$commit_sha), head_before)
  paths <- wf_commit_paths(fx$repo, res$commit_sha)
  expect_true(all(c("helper.R", ".datom/project.yaml", "dm/metadata.json") %in% paths))
})
test_that("a write leaves a floor already at or above this build's alone", {
  fx <- local_interrupt_project()
  res <- wf_write(fx$conn)
  expect_false(".datom/project.yaml" %in% wf_commit_paths(fx$repo, res$commit_sha))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
})
test_that("datom_write_set() raises an absent floor in its own commit", {
  fx <- local_interrupt_project(mode = "product", set = "adam")
  suppressMessages(datom_write(fx$conn, data = datom_example_data("dm"), name = "dm"))
  version <- datom_history(fx$conn, "dm", short_hash = FALSE)$version[[1L]]
  members <- list(datom_member(fx$conn, "dm", version, tags = list(type = "input")))
  wf_set_floor(fx$repo, NULL)
  head_before <- wf_head(fx$repo)
  res <- suppressMessages(datom_write_set(fx$conn, members))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  expect_identical(wf_parent(fx$repo, res$commit_sha), head_before)
  expect_true(all(c(".datom/project.yaml", "adam/set.json") %in%
                    wf_commit_paths(fx$repo, res$commit_sha)))
  expect_identical(unname(snapshot_remote(fx)), res$commit_sha)
})
test_that("a first datom_sync() whose first table's upload fails goes on, and the next table carries the floor", {
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  fs::dir_create(input)
  for (nm in c("t1", "t2")) {
    utils::write.csv(wf_df(), file.path(input, paste0(nm, ".csv")), row.names = FALSE)
  }
  wf_set_floor(fx$repo, NULL)
  head_before <- wf_head(fx$repo)
  real_write <- get("datom_write", envir = asNamespace("datom"))
  local_mocked_bindings(
    datom_write = function(conn, data = NULL, name = NULL, ...) {
      if (identical(name, "t1")) local_break_at("upload")
      real_write(conn, data = data, name = name, ...)
    }
  )
  scan <- suppressMessages(datom_sync_manifest(fx$conn))
  expect_identical(scan$name[[1L]], "t1")
  out <- suppressMessages(datom_sync(fx$conn, scan))
  expect_identical(stats::setNames(out$result, out$name), c(t1 = "error", t2 = "success"))
  # One commit, t2's, carrying the floor.
  expect_identical(wf_parent(fx$repo, wf_head(fx$repo)), head_before)
  paths <- wf_commit_paths(fx$repo)
  expect_true(all(c(".datom/project.yaml", "t2/metadata.json") %in% paths))
  expect_false(any(startsWith(paths, "t1/")))
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
})
# --- a leftover floor edit is put back at every pull (task 5) -------------------
test_that("a write stopped after raising the floor finishes on a re-run, after a teammate's project.yaml change", {
  fx <- local_interrupt_project()
  wf_write(fx$conn)
  wf_set_floor(fx$repo, NULL)
  b <- local_second_clone(fx)
  wf_break_after_floor(fx)
  teammate <- wf_edit_description(b$repo, "Described by a teammate")
  res <- wf_write(fx$conn, n = 5L, tag = "b")
  expect_identical(res$action, "full")
  # The pull fast-forwarded to the teammate's commit, then the write made one
  # commit holding the floor.
  expect_identical(wf_parent(fx$repo, res$commit_sha), teammate)
  expect_true(".datom/project.yaml" %in% wf_commit_paths(fx$repo, res$commit_sha))
  cfg <- wf_yaml(fx$repo)
  expect_identical(cfg$min_writer_version, .datom_min_writer_version)
  expect_identical(cfg$project_description, "Described by a teammate")
  expect_identical(unname(snapshot_remote(fx)), res$commit_sha)
  expect_identical(wf_rows_read(fx), 5L)
  expect_length(git2r::status(git2r::repository(fx$repo))$unstaged, 0L)
})
test_that("after a write stopped with a floor edit left, the repo commands and datom_pull() run and name no artifact '.datom'", {
  cmds <- list(
    set_data_store = function(fx) wf_set_store(fx),
    commit = function(fx) wf_commit(fx),
    pull = function(fx) datom_pull(fx$conn)
  )
  for (cmd in names(cmds)) {
    fx <- local_interrupt_project()
    wf_write(fx$conn)
    wf_set_floor(fx$repo, NULL)
    wf_break_after_floor(fx)
    out <- wf_conditions(cmds[[cmd]](fx))
    expect_false(wf_names_dot_datom(out$texts), label = cmd)
    # The pull put the floor edit back; dm's unfinished files are untouched.
    expect_identical(wf_yaml(fx$repo)$min_writer_version,
                     if (cmd == "set_data_store") .datom_min_writer_version else NULL,
                     label = cmd)
    expect_true(length(.datom_unfinished_files(fx$conn)) > 0L, label = cmd)
  }
})
test_that("datom_sync()'s 'failed partway' stop is unchanged by a floor edit left behind", {
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  fs::dir_create(input)
  for (nm in c("t1", "t2")) {
    utils::write.csv(wf_df(), file.path(input, paste0(nm, ".csv")), row.names = FALSE)
  }
  wf_set_floor(fx$repo, NULL)
  real_write <- get("datom_write", envir = asNamespace("datom"))
  local_mocked_bindings(
    datom_write = function(conn, data = NULL, name = NULL, ...) {
      if (identical(name, "t1")) local_break_at("commit")
      real_write(conn, data = data, name = name, ...)
    }
  )
  scan <- suppressMessages(datom_sync_manifest(fx$conn))
  out <- wf_conditions(datom_sync(fx$conn, scan))
  expect_identical(stats::setNames(out$value$result, out$value$name),
                   c(t1 = "error", t2 = "skipped"))
  stops <- grep("failed partway", out$texts, value = TRUE)
  expect_length(stops, 1L)
  expect_match(stops, "\"t1\"", fixed = TRUE)
  expect_false(wf_names_dot_datom(out$texts))
})
test_that("a pull during a merge leaves a floor edit alone and gives the merge stop", {
  # The reset runs after the merge check: nothing may touch the clone while a
  # merge is in progress.
  fx <- local_interrupt_project()
  wf_write(fx$conn)
  wf_set_floor(fx$repo, NULL)
  wf_break_after_floor(fx)
  repo <- git2r::repository(fx$repo)
  home <- git2r::repository_head(repo)$name
  git2r::checkout(repo, "feature", create = TRUE, force = FALSE)
  writeLines("feature", file.path(fx$repo, "feature.R"))
  git_commit_files(fx$repo, "feature.R", "Feature work", push = FALSE)
  git2r::checkout(repo, home, force = FALSE)
  writeLines("main", file.path(fx$repo, "main.R"))
  git_commit_files(fx$repo, "main.R", "Main work", push = FALSE)
  git2r::merge(repo, "feature", commit_on_success = FALSE,
               merger = .datom_git_signature(repo))
  expect_true(fs::file_exists(fs::path(repo$path, "MERGE_HEAD")))
  before <- snapshot_clone(fx$repo)
  expect_identical(wf_yaml(fx$repo)$min_writer_version, .datom_min_writer_version)
  expect_error(suppressMessages(datom_pull(fx$conn)), class = "datom_merge_other")
  expect_identical(snapshot_clone(fx$repo), before)
})
test_that("a pull with project.yaml conflicted gives the merge stop and leaves the file alone", {
  fx <- local_interrupt_project()
  b <- local_second_clone(fx)
  wf_edit_description(fx$repo, "Mine", push = FALSE)
  wf_edit_description(b$repo, "Theirs")
  expect_error(suppressMessages(datom_pull(fx$conn)), class = "datom_merge_conflict")
  before <- snapshot_clone(fx$repo)
  expect_error(suppressMessages(datom_pull(fx$conn)), class = "datom_merge_conflict")
  expect_identical(snapshot_clone(fx$repo), before)
})
test_that(".datom_reset_floor_leftover() puts back only the floor raised by this build's rule", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  yaml_path <- fs::path(fx$repo, ".datom", "project.yaml")
  head_bytes <- readLines(yaml_path)
  raise <- function(extra = NULL) {
    cfg <- yaml::read_yaml(yaml_path)
    if (!is.null(extra)) cfg$project_description <- extra
    yaml::write_yaml(.datom_floor_raised(cfg), yaml_path)
  }
  # The floor raised and nothing else: put back, staged or not, and said.
  raise()
  expect_message(expect_true(.datom_reset_floor_leftover(fx$repo)),
                 class = "datom_floor_leftover_reset")
  expect_identical(readLines(yaml_path), head_bytes)
  raise()
  git2r::add(git2r::repository(fx$repo), ".datom/project.yaml")
  expect_true(.datom_reset_floor_leftover(fx$repo))
  expect_identical(readLines(yaml_path), head_bytes)
  expect_length(git2r::status(git2r::repository(fx$repo))$staged, 0L)
  # Any other difference as well: left alone.
  raise("Edited by hand")
  edited <- readLines(yaml_path)
  expect_no_message(expect_false(.datom_reset_floor_leftover(fx$repo)))
  expect_identical(readLines(yaml_path), edited)
  writeLines(head_bytes, yaml_path)
  # A floor other than this build's: left alone.
  cfg <- yaml::read_yaml(yaml_path)
  cfg$min_writer_version <- "0.2.5"
  yaml::write_yaml(cfg, yaml_path)
  other <- readLines(yaml_path)
  expect_false(.datom_reset_floor_leftover(fx$repo))
  expect_identical(readLines(yaml_path), other)
  writeLines(head_bytes, yaml_path)
  # Staged and working copies that differ: left alone.
  raise("Staged edit")
  git2r::add(git2r::repository(fx$repo), ".datom/project.yaml")
  writeLines(head_bytes, yaml_path)
  raise()
  both <- readLines(yaml_path)
  expect_false(.datom_reset_floor_leftover(fx$repo))
  expect_identical(readLines(yaml_path), both)
})
test_that(".datom_reset_floor_leftover() leaves a project.yaml that does not parse alone, without erroring", {
  fx <- local_interrupt_project()
  wf_set_floor(fx$repo, NULL)
  yaml_path <- fs::path(fx$repo, ".datom", "project.yaml")
  writeLines(c("project_name: [unclosed", "min_writer_version: 0.3.0"), yaml_path)
  broken <- readLines(yaml_path)
  expect_false(.datom_reset_floor_leftover(fx$repo))
  expect_identical(readLines(yaml_path), broken)
})
test_that("a pull that stops for want of a remote leaves a floor edit alone", {
  # The floor reset runs after the remote check: a pull that cannot run
  # changes nothing.
  fx <- local_interrupt_project()
  wf_write(fx$conn)
  wf_set_floor(fx$repo, NULL)
  wf_break_after_floor(fx)
  git2r::remote_remove(git2r::repository(fx$repo), "origin")
  before <- snapshot_clone(fx$repo)
  expect_error(suppressMessages(.datom_git_pull(fx$repo)), "No remote configured")
  expect_identical(snapshot_clone(fx$repo), before)
})
