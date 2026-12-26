# A remote that refuses the branch, as GitHub does for a protected one. git2r::push() then returns as if it had worked,
# which is exactly what a function that does nothing looks like, so that is what stands in for it here.

local_remote_refuses <- function(env = parent.frame()) {
  testthat::local_mocked_bindings(push = function(...) invisible(NULL), .package = "git2r", .env = env)
}

test_that("a write whose push the remote refuses publishes nothing and leaves the clone as it was", {
  fx <- local_interrupt_project()
  datom_write(fx$conn, data.frame(x = 1), "dm")
  before <- list(snapshot_clone(fx$conn$path), snapshot_remote(fx), snapshot_storage(fx))
  local_remote_refuses()

  expect_error(datom_write(fx$conn, data.frame(x = 2), "dm"), class = "datom_push_not_allowed")
  after <- list(snapshot_clone(fx$conn$path), snapshot_remote(fx), snapshot_storage(fx))
  added <- setdiff(names(after[[3]]), names(before[[3]]))
  expect_match(added, "[.]parquet$")
  after[[3]] <- after[[3]][names(before[[3]])]
  expect_identical(after, before)
})

test_that("a first write that is refused leaves no folder for the table", {
  fx <- local_interrupt_project()
  local_remote_refuses()

  expect_error(datom_write(fx$conn, data.frame(x = 1), "ae"), class = "datom_push_not_allowed")
  expect_false(dir.exists(file.path(fx$conn$path, "ae")))
})

test_that("a branch started after a refused write carries nothing of datom's", {
  fx <- local_interrupt_project()
  datom_write(fx$conn, data.frame(x = 1), "dm")
  head_before <- git2r::revparse_single(git2r::repository(fx$conn$path), "HEAD")$sha
  with_refusal <- function(code) {
    local_remote_refuses()
    code
  }
  try(with_refusal(datom_write(fx$conn, data.frame(x = 2), "dm")), silent = TRUE)
  datom_repo_switch(fx$conn, "idea", create = TRUE)
  writeLines("limit <- 0.5", file.path(fx$conn$path, "derive.R"))
  datom_repo_commit(fx$conn, "half the limit")
  repo <- git2r::repository(fx$conn$path)
  changed <- git2r::diff(git2r::tree(git2r::lookup(repo, head_before)), git2r::tree(git2r::last_commit(repo)))
  expect_identical(vapply(changed$files, function(f) f$new_file, ""), "derive.R")
})

test_that("a refused push of code says so and keeps the commit", {
  fx <- local_interrupt_project()
  writeLines("x <- 1", file.path(fx$conn$path, "code.R"))
  local_remote_refuses()

  expect_error(datom_repo_commit(fx$conn, "code"), class = "datom_push_not_allowed")
  repo <- git2r::repository(fx$conn$path)
  expect_identical(trimws(git2r::last_commit(repo)$message), "code")
})

test_that("a push the remote takes is not mistaken for a refusal, with and without a tracking branch", {
  fx <- local_interrupt_project()
  repo <- git2r::repository(fx$conn$path)
  git2r::branch_set_upstream(git2r::repository_head(repo), NULL)
  expect_no_error(datom_write(fx$conn, data.frame(x = 1), "dm"))
  expect_no_error(datom_write(fx$conn, data.frame(x = 2), "dm"))
})

test_that("a set's refused write keeps the caller's own files, edited and uncommitted as they were", {
  fx <- local_interrupt_project(mode = "product", set = "adam")
  datom_write(fx$conn, data.frame(x = 1), "dm")
  version <- datom_history(fx$conn, "dm", short_hash = FALSE)$version[[1L]]
  dir.create(file.path(fx$repo, "R"))
  dir.create(file.path(fx$repo, "cfg"))
  for (file in c("R/build.R", "cfg/metadata.json")) {
    writeLines("v1", file.path(fx$repo, file))
    git_commit_files(fx$repo, file, "code")
    writeLines("v2", file.path(fx$repo, file))
  }
  writeLines("new", file.path(fx$repo, "R", "new.R"))
  before <- snapshot_clone(fx$repo)
  local_remote_refuses()

  expect_error(
    datom_write_set(
      fx$conn, list(datom_member(fx$conn, "dm", version)),
      include_paths = c("R", "cfg/metadata.json")
    ),
    class = "datom_push_not_allowed"
  )
  expect_identical(snapshot_clone(fx$repo), before)
})

test_that("a refused write with a teammate's commit merged on top of it leaves both in the clone", {
  fx <- local_interrupt_project()
  datom_write(fx$conn, data.frame(x = 1), "dm")
  mate <- local_second_clone(fx)
  refuse <- FALSE
  real_push <- git2r::push
  testthat::local_mocked_bindings(
    push = function(...) if (refuse) invisible(NULL) else real_push(...), .package = "git2r"
  )
  local_teammate_after_commit(function() {
    writeLines("theirs", file.path(mate$repo, "theirs.R"))
    git_commit_files(mate$repo, "theirs.R", "theirs")
    refuse <<- TRUE
  })

  expect_error(datom_write(fx$conn, data.frame(x = 2), "dm"), class = "datom_push_not_allowed")
  repo <- git2r::repository(fx$conn$path)
  expect_true(file.exists(file.path(fx$conn$path, "theirs.R")))
  expect_length(unlist(git2r::status(repo)), 0L)
  messages <- vapply(git2r::commits(repo), function(x) trimws(x$message), "")
  expect_true("theirs" %in% messages)
})

test_that("without a remote-tracking ref the remote is asked before a push counts as refused", {
  fx <- local_interrupt_project()
  repo <- git2r::repository(fx$conn$path)
  testthat::local_mocked_bindings(branches = function(...) list(), .package = "git2r")

  expect_true(.datom_push_taken(repo, "origin", "main", NULL))
  writeLines("x", file.path(fx$conn$path, "code.R"))
  datom_repo_commit(fx$conn, "code", push = FALSE)
  expect_false(.datom_push_taken(repo, "origin", "main", NULL))
})
