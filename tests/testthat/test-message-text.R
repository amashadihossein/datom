# Messages show names, paths and other errors' text exactly as written, braces
# included (R12.9). One test per place, so removing the handling at any one of
# them shows. Also here: the write check's refusals keep their class (R7.4) and a
# new project's first manifest is stamped in UTC (R9).

# The text of an expected condition, escape codes removed.
said <- function(cnd) cli::ansi_strip(conditionMessage(cnd))

printed <- function(expr) {
  cli::ansi_strip(paste(testthat::capture_messages(expr), collapse = ""))
}

expect_says <- function(object, text) {
  testthat::expect_match(object, text, fixed = TRUE)
}

latin1_bytes <- function() rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xe9)))

# A list column and a column of an unfamiliar class: two columns datom refuses,
# with braces in one's name and the other's class.
odd_columns <- function() {
  d <- data.frame(id = 1:2)
  d[["dose{mg"]] <- list(1:2, 3L)
  d$grade <- structure(c(1, 2), class = "level{a}")
  d
}

# --- The helpers --------------------------------------------------------------

test_that("readable text converts Latin-1 and spells out bytes that are not UTF-8", {
  latin1 <- latin1_bytes()
  Encoding(latin1) <- "latin1"
  expect_identical(
    .datom_readable(c(latin1, latin1_bytes(), "plain", NA)),
    c("caf\u00e9", "caf<e9>", "plain", NA)
  )
  expect_identical(.datom_readable(12L), "12")
})

test_that("readable text keeps UTF-8 bytes in a C session", {
  withr::local_locale(c(LC_CTYPE = "C"))
  unmarked <- rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xc3, 0xa9)))
  expect_identical(charToRaw(.datom_readable(unmarked)), charToRaw(unmarked))
})

test_that("a literal line prints with the braces it was given", {
  text <- "a {x} }{ b{?s} {.val {y}}"
  err <- expect_error(cli::cli_abort(c("top", "x" = .datom_cli_literal(text))))
  expect_says(said(err), text)
})

test_that("a literal line is readable even when its bytes are not UTF-8", {
  expect_identical(.datom_cli_literal(latin1_bytes()), "caf<e9>")
})

test_that("two data locations that differ are shown as written", {
  diff <- .datom_location_diff(
    list(type = "s3", root = "b", prefix = "a"),
    list(type = "s3", root = "b", prefix = "dose{mg}"),
    c("store", "project.yaml")
  )
  err <- expect_error(cli::cli_abort(c("Mismatch.", stats::setNames(diff, "x"))))
  expect_says(said(err), "project.yaml dose{mg}")
})

# --- A table datom cannot take ------------------------------------------------

test_that("datom_check_hashable() shows a column's name and class as written", {
  out <- printed(datom_check_hashable(odd_columns()))
  expect_says(out, "Column dose{mg (<list>):")
  expect_says(out, "Column grade (<level{a}>):")
})

test_that("a refused write shows a column's name and class as written", {
  err <- expect_error(.datom_canonical_hash(odd_columns()), "not hashable")
  expect_says(said(err), "Column dose{mg (<list>):")
  expect_says(said(err), "Column grade (<level{a}>):")
})

test_that("a column name that is not UTF-8 is still shown in the refusal", {
  d <- data.frame(id = 1:2, v = 1:2)
  d$v <- list(1:2, 3L)
  names(d)[[2L]] <- latin1_bytes()
  err <- expect_error(.datom_canonical_hash(d), "not hashable")
  expect_says(said(err), "Column caf<e9>")
  expect_says(printed(datom_check_hashable(d)), "Column caf<e9>")
})

test_that("a column class that is not UTF-8 is still shown in the refusal", {
  d <- data.frame(id = 1:2)
  d$v <- structure(c(1, 2), class = latin1_bytes())
  err <- expect_error(.datom_canonical_hash(d), "not hashable")
  expect_says(said(err), "(<caf<e9>>)")
})

test_that("datom_sync() shows a file's failure as written, stopping or not", {
  skip_if_no_git2r()
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  dir.create(input, showWarnings = FALSE)
  d <- data.frame(id = 1:2)
  d[["dose{mg"]] <- list(1:2, 3L)
  arrow::write_parquet(d, file.path(input, "lab.parquet"))
  preview <- suppressMessages(datom_sync_manifest(fx$conn))

  err <- expect_error(
    suppressMessages(datom_sync(fx$conn, preview, continue_on_error = FALSE)),
    "Failed to sync"
  )
  expect_says(said(err), "Column dose{mg")

  result <- suppressMessages(datom_sync(fx$conn, preview))
  expect_says(result$error, "Column dose{mg")
})

# --- File names and paths -----------------------------------------------------

test_that("the branch switch shows the files at risk as written", {
  err <- expect_error(
    .datom_stop_switch_would_overwrite("other", c("notes/dose{mg}.txt", latin1_bytes())),
    class = "datom_switch_would_overwrite"
  )
  expect_says(said(err), "notes/dose{mg}.txt")
  expect_says(said(err), "caf<e9>")
})

test_that("a commit of a missing file shows its name as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  err <- expect_error(
    .datom_git_commit(fx$repo, "dose{mg}.txt", "x"),
    "files do not exist"
  )
  expect_says(said(err), "dose{mg}.txt")
})

test_that("include_paths outside the repo are shown as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  err <- expect_error(
    .datom_check_include_paths(fx$conn, "s", "../dose{mg}"),
    class = "datom_include_path_outside_repo"
  )
  expect_says(said(err), "../dose{mg}")
})

test_that("include_paths datom owns are shown as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  err <- expect_error(
    .datom_check_include_paths(fx$conn, "dose{mg}", "dose{mg}/metadata.json"),
    class = "datom_include_path_datom_owned"
  )
  expect_says(said(err), "dose{mg}/metadata.json")
})

test_that("include_paths that do not exist are shown as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  err <- expect_error(
    .datom_check_include_paths(fx$conn, "s", "dose{mg}"),
    class = "datom_include_path_missing"
  )
  expect_says(said(err), "dose{mg}")
})

test_that("include_paths git ignores are shown as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  writeLines("x", file.path(fx$repo, "dose{mg}.rds"))
  err <- expect_error(
    .datom_check_include_paths(fx$conn, "s", "dose{mg}.rds"),
    class = "datom_include_path_ignored"
  )
  expect_says(said(err), "dose{mg}.rds")
})

# --- Names read from datom's own files ----------------------------------------

test_that("a set pinning other input versions shows the recorded names as written", {
  local_mocked_bindings(.datom_member_parents = function(conn, id) {
    list(list(source = "P", table = "dose{mg}", version = "{x}"))
  })
  members <- list(
    list(id = list(project = "P", name = "dose{mg}", version = "aaaa")),
    list(id = list(project = "P", name = "out", version = "bbbb"))
  )
  err <- expect_error(
    .datom_check_set_parents(list(project_name = "P"), "s", members),
    class = "datom_set_parent_mismatch"
  )
  expect_says(said(err), "out was built from dose{mg} {x}")
})

test_that("unfinished work is shown as written", {
  err <- expect_error(
    .datom_stop_unfinished_work(c(t = "changed: dose{mg}")),
    class = "datom_unfinished_work"
  )
  expect_says(said(err), "changed: dose{mg}")
})

test_that("a stored version this clone lacks is shown as written", {
  err <- expect_error(
    .datom_stop_stored_version_unseen("t", list(t = list(current_version = "{x}"))),
    class = "datom_stored_version_unseen"
  )
  expect_says(said(err), "{x}")
})

test_that("a failed publish shows the failure as written", {
  err <- expect_error(
    .datom_stop_publish_failed(list(t = simpleError("no route to dose{mg}"))),
    class = "datom_publish_failed"
  )
  expect_says(said(err), "no route to dose{mg}")
})

test_that("the repair report shows a failure as written", {
  results <- list(t = list(name = "t", action = "error", error = "no route to dose{mg}",
                           pushed = FALSE, reset = FALSE))
  out <- printed(.datom_report_repair(results, "not_reached", list(t = simpleError("y"))))
  expect_says(out, "no route to dose{mg}")
})

# --- Another error's text -----------------------------------------------------

test_that("a failed push shows git's text as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  local_mocked_bindings(push = function(...) stop("refused: dose{mg}"), .package = "git2r")
  err <- expect_error(.datom_git_push(fx$repo), "Failed to push")
  expect_says(said(err), "refused: dose{mg}")
})

test_that("an unreadable current branch shows git's text as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  local_mocked_bindings(repository_head = function(...) stop("bad head: dose{mg}"),
                        .package = "git2r")
  err <- expect_error(.datom_git_branch(fx$repo), "Cannot determine branch")
  expect_says(said(err), "bad head: dose{mg}")
})

test_that("a remote that refuses the token shows its text as written", {
  skip_if_no_git2r()
  conn <- list(data_repo_url = "https://example.com/x.git", github_pat = "token",
               role = "developer")
  local_mocked_bindings(remote_ls = function(...) stop("401 dose{mg}"), .package = "git2r")
  err <- expect_error(.datom_check_git_reachable(conn), "authentication failed")
  expect_says(said(err), "401 dose{mg}")
})

test_that("a remote that is not found shows its text as written", {
  skip_if_no_git2r()
  conn <- list(data_repo_url = "https://example.com/x.git", github_pat = "token",
               role = "developer")
  local_mocked_bindings(remote_ls = function(...) stop("404 dose{mg}"), .package = "git2r")
  err <- expect_error(.datom_check_git_reachable(conn), "was not found")
  expect_says(said(err), "404 dose{mg}")
})

test_that("a placeholder identity that cannot be removed shows git's text as written", {
  skip_if_no_git2r()
  repo <- git2r::init(withr::local_tempdir())
  local_mocked_bindings(
    config = function(...) {
      if (length(list(...)) > 1L) stop("locked: dose{mg}")
      list(local = list(user.name = "datom", user.email = "datom@noreply"),
           global = list())
    },
    .package = "git2r"
  )
  warned <- expect_warning(.datom_git_drop_placeholder_identity(repo),
                           "Could not finish removing")
  expect_says(said(warned), "locked: dose{mg}")
})

test_that("a failed clone shows git's text as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  local_mocked_bindings(clone = function(...) stop("refused: dose{mg}"), .package = "git2r")
  err <- expect_error(
    suppressMessages(datom_clone(file.path(fx$root, "new"), fx$store)),
    "Failed to clone"
  )
  expect_says(said(err), "refused: dose{mg}")
})

test_that("a governance clone that cannot be made shows git's text as written", {
  skip_if_no_git2r()
  local_mocked_bindings(clone = function(...) stop("refused: dose{mg}"), .package = "git2r")
  err <- expect_error(
    .datom_gov_clone_init("https://example.com/x.git",
                          file.path(withr::local_tempdir(), "gov")),
    "Failed to clone governance repo"
  )
  expect_says(said(err), "refused: dose{mg}")
})

test_that("a governance clone that cannot be opened shows git's text as written", {
  skip_if_no_git2r()
  dir <- withr::local_tempdir()
  dir.create(file.path(dir, ".git"))
  local_mocked_bindings(repository = function(...) stop("corrupt: dose{mg}"),
                        .package = "git2r")
  err <- expect_error(.datom_gov_clone_open(dir), "Failed to open git repository")
  expect_says(said(err), "corrupt: dose{mg}")
})

test_that("a namespace that cannot be checked shows storage's text as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  local_mocked_bindings(.datom_storage_exists = function(...) stop("timeout: dose{mg}"))
  err <- expect_error(.datom_check_namespace_free(fx$conn),
                      class = "datom_namespace_unverified")
  expect_says(said(err), "timeout: dose{mg}")
})

test_that("a governance upload that fails shows storage's text as written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  gov <- datom_store_local(withr::local_tempdir(), validate = FALSE)
  local_mocked_bindings(.datom_storage_write_governance_json = function(...) {
    stop("timeout: dose{mg}")
  })
  warned <- expect_warning(
    suppressMessages(
      datom_repo_attach_governance(fx$conn, "https://github.com/acme/gov.git", gov)
    ),
    "upload failed"
  )
  expect_says(said(warned), "timeout: dose{mg}")
})

# --- The write check's refusals keep their class (R7.4) -----------------------

# A project holding table `t`, with one of its documents edited as a newer datom
# might leave it.
local_edited_project <- function(rel, edit, env = parent.frame()) {
  fx <- local_interrupt_project(env = env)
  suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  path <- file.path(fx$repo, rel)
  doc <- edit(jsonlite::read_json(path))
  jsonlite::write_json(doc, path, auto_unbox = TRUE, pretty = TRUE)
  fx
}

test_that("an unknown field in a manifest entry is refused with its own class", {
  skip_if_no_git2r()
  fx <- local_edited_project(".datom/manifest.json", function(m) {
    m$artifacts$t$a_later_field <- 1
    m
  })
  expect_error(datom_write(fx$conn, data.frame(id = 2), "t"),
               class = "datom_vocabulary_unknown", inherit = FALSE)
})

test_that("an unknown field in a metadata document is refused with its own class", {
  skip_if_no_git2r()
  fx <- local_edited_project("t/metadata.json", function(m) {
    m$a_later_field <- 1
    m
  })
  expect_error(datom_write(fx$conn, data.frame(id = 2), "t"),
               class = "datom_vocabulary_unknown", inherit = FALSE)
})

test_that("a metadata document in a newer format is refused with its own class", {
  skip_if_no_git2r()
  fx <- local_edited_project("t/metadata.json", function(m) {
    m$schema_version <- 99
    m
  })
  expect_error(datom_write(fx$conn, data.frame(id = 2), "t"),
               class = "datom_schema_unsupported", inherit = FALSE)
})

# --- The first manifest's stamp (R9) ------------------------------------------

test_that("a new project's first manifest is stamped in UTC", {
  skip_if_no_git2r()
  withr::local_timezone("America/Los_Angeles")
  fx <- local_interrupt_project()
  stamp <- jsonlite::read_json(file.path(fx$repo, ".datom", "manifest.json"))$updated_at
  written <- as.POSIXct(stamp, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  expect_lt(abs(as.numeric(difftime(Sys.time(), written, units = "hours"))), 1)
})
