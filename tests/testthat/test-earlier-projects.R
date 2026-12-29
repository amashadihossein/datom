# A project written before datom-mv1 (R6.2, R10.7). Its documents carry no
# version_algo, so their ids come from the JSON text. This build reads them as
# they are, and records one new version per artifact at its next write.

# Write as a build before datom-mv1 did: no version_algo in any document.
local_earlier_build <- function(env = parent.frame()) {
  build_table <- get(".datom_build_metadata", envir = asNamespace("datom"))
  build_set <- get(".datom_build_set_metadata", envir = asNamespace("datom"))
  unnamed <- function(meta) {
    meta$version_algo <- NULL
    meta
  }
  testthat::local_mocked_bindings(
    .datom_build_metadata = function(...) unnamed(build_table(...)),
    .datom_build_set_metadata = function(...) unnamed(build_set(...)),
    .env = env
  )
}

clone_document <- function(fx, name) {
  jsonlite::read_json(file.path(fx$repo, name, "metadata.json"))
}

versions_of <- function(fx, name) {
  datom_history(fx$conn, name, short_hash = FALSE)$version
}

test_that("a project written before datom-mv1 gets one new version per artifact, and keeps its old ones", {
  skip_if_no_git2r()
  source <- local_interrupt_project("src")
  product <- local_interrupt_project("prod", mode = "product", set = "s")
  data <- data.frame(id = 1:3)
  write <- function(name, ...) {
    suppressMessages(datom_write(source$conn, data, name, ...))
  }
  write_set <- function(members) {
    suppressMessages(datom_write_set(product$conn, members))
  }

  old <- local({
    local_earlier_build()
    a <- write("a", metadata = list(note = "x"))
    parent <- datom_parent(source$conn, "a", a$metadata_sha)
    b <- write("b", parents = list(parent))
    member <- datom_member(source$conn, "a", a$metadata_sha)
    s <- write_set(list(member))
    list(a = a, b = b, s = s, parent = parent, member = member)
  })
  for (doc in list(clone_document(source, "a"), clone_document(source, "b"),
                   clone_document(product, "s"))) {
    expect_null(doc$version_algo)
  }

  # The same content again, with this build.
  upload <- mock_upload_absent(NULL)
  local_mocked_bindings(.datom_storage_upload_absent = upload$fn)
  again <- list(
    a = function() write("a", metadata = list(note = "x")),
    b = function() write("b", parents = list(old$parent)),
    s = function() write_set(list(old$member))
  )
  new <- lapply(again, function(run) run())
  for (name in names(again)) {
    expect_identical(new[[name]]$action, "metadata_only", label = name)
    expect_false(identical(new[[name]]$metadata_sha, old[[name]]$metadata_sha),
                 label = name)
    expect_identical(new[[name]]$data_sha, old[[name]]$data_sha, label = name)
    expect_identical(again[[name]]()$action, "none", label = name)
  }
  # The data is stored under its hash, which did not move.
  expect_length(upload$keys(), 0L)

  expect_identical(versions_of(source, "a"),
                   c(new$a$metadata_sha, old$a$metadata_sha))
  expect_identical(versions_of(source, "b"),
                   c(new$b$metadata_sha, old$b$metadata_sha))
  expect_identical(versions_of(product, "s"),
                   c(new$s$metadata_sha, old$s$metadata_sha))

  # The old versions are still found by id.
  expect_equal(
    as.data.frame(datom_read(source$conn, "a", version = old$a$metadata_sha)),
    data
  )
  expect_identical(
    datom_member(source$conn, "a", old$a$metadata_sha)$id$version,
    old$a$metadata_sha
  )
  expect_identical(
    datom_get_set(product$conn, "s", version = old$s$metadata_sha)$version,
    old$s$metadata_sha
  )
  expect_true(suppressMessages(datom_validate(source$conn))$valid)
  expect_true(suppressMessages(datom_validate(product$conn))$valid)

  # The set's next sync moves its pin to the table's new version.
  preview <- suppressMessages(
    datom_sync_manifest(product$conn, sources = source$conn)
  )
  # The preview also offers table b, which the set never held.
  pinned <- preview[preview$name == "a", ]
  expect_identical(pinned$status, "changed")
  synced <- suppressMessages(
    datom_sync(product$conn, pinned, sources = source$conn)
  )
  suppressMessages(datom_write_set(product$conn, synced))
  set <- datom_get_set(product$conn, "s")
  expect_identical(set$members[[1L]]$id$version, new$a$metadata_sha)
})

test_that("a write an earlier build left half done is finished under its old id, then recorded once more", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(data) suppressMessages(datom_write(fx$conn, data, "t"))
  second <- data.frame(id = 2)

  # Committed and pushed, the metadata upload broken.
  local({
    local_earlier_build()
    write(data.frame(id = 1))
    local_break_at("metadata")
    expect_error(write(second), class = "datom_test_break")
  })
  half <- jsonlite::read_json(
    file.path(fx$repo, "t", "version_history.json")
  )[[1L]]$version
  commit <- as.character(
    git2r::revparse_single(git2r::repository(fx$repo), "HEAD")$sha
  )
  snapshot <- .datom_artifact_snapshot_key("t", half)
  expect_false(.datom_storage_exists(fx$conn, snapshot))
  expect_identical(as.integer(.datom_git_ahead(fx$repo)), 0L)

  finished <- write(second)

  # The half-done version is published as it was, under the id it was given.
  expect_true(.datom_storage_exists(fx$conn, snapshot))
  expect_null(.datom_storage_read_json(fx$conn, snapshot)$version_algo)
  # Then this build records the same content once, under its own id.
  expect_identical(finished$action, "metadata_only")
  history <- datom_history(fx$conn, "t", short_hash = FALSE)
  expect_length(history$version, 3L)
  expect_identical(history$version[1:2], c(finished$metadata_sha, half))
  expect_identical(history$data_sha[[1L]], history$data_sha[[2L]])
  expect_identical(history$commit_sha[[2L]], commit)
  expect_equal(as.data.frame(datom_read(fx$conn, "t", version = half)), second)
  # And then nothing.
  expect_identical(write(second)$action, "none")
  expect_length(versions_of(fx, "t"), 3L)
})

test_that("history marks the current version of a project written before datom-mv1", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(status) {
    suppressMessages(datom_write(fx$conn, data.frame(id = 1:3), "a",
                                 metadata = list(status = status)))
  }

  draft <- local({
    local_earlier_build()
    draft <- write("draft")
    write("final")
    write("draft")
    draft
  })
  expect_null(clone_document(fx, "a")$version_algo)

  history <- datom_history(fx$reader, "a")
  expect_identical(nrow(history), 2L)
  expect_identical(subset(history, current)$version, draft$metadata_sha)
})
