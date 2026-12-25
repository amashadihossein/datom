# The version-id method a document names (R2, R7.3): a write records it, a
# method this build does not know is refused on every write route before
# anything changes, and where a version is only being named the recorded one is
# used.

# Leave `name`'s document as a newer datom might, committed and pushed.
name_unknown_method <- function(repo, name) {
  rel <- paste0(name, "/metadata.json")
  doc <- jsonlite::read_json(file.path(repo, rel))
  doc$version_algo <- "datom-mv9"
  jsonlite::write_json(doc, file.path(repo, rel), auto_unbox = TRUE,
                       pretty = TRUE)
  git_commit_files(repo, rel, "a newer datom")
}

# `expr` is refused for the method, with its own class, and neither the clone
# nor storage changes.
expect_method_refused <- function(fx, expr, label) {
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))
  testthat::expect_error(expr, class = "datom_version_algo_unknown",
                         inherit = FALSE, label = label)
  testthat::expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)),
    before, label = label
  )
}

head_of <- function(repo) {
  as.character(git2r::revparse_single(git2r::repository(repo), "HEAD")$sha)
}

test_that("a table and a set record the method their version id was computed by", {
  skip_if_no_git2r()
  fx <- local_interrupt_project(mode = "product", set = "s")
  written <- suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  member <- datom_member(fx$conn, "t", written$metadata_sha)
  set <- suppressMessages(datom_write_set(fx$conn, list(member)))

  for (name in c("t", "s")) {
    doc <- jsonlite::read_json(file.path(fx$repo, name, "metadata.json"))
    expect_identical(doc$version_algo, "datom-mv1", label = name)
    expect_identical(.datom_compute_metadata_sha(doc),
                     datom_history(fx$conn, name, short_hash = FALSE)$version[[1L]],
                     label = name)
  }
  expect_identical(set$metadata_sha,
                   datom_history(fx$conn, "s", short_hash = FALSE)$version[[1L]])
})

test_that("a write, a name-only write and the repair refuse an unknown method", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  name_unknown_method(fx$repo, "t")

  expect_method_refused(
    fx, datom_write(fx$conn, data.frame(id = 2), "t"), "a data write"
  )
  expect_method_refused(fx, datom_write(fx$conn, name = "t"), "name only")
  expect_method_refused(
    fx, suppressMessages(datom_validate(fx$conn, fix = TRUE)), "the repair"
  )
})

test_that("a set write refuses an unknown method in the set's document", {
  skip_if_no_git2r()
  fx <- local_interrupt_project(mode = "product", set = "s")
  written <- suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  member <- datom_member(fx$conn, "t", written$metadata_sha)
  suppressMessages(datom_write_set(fx$conn, list(member)))
  name_unknown_method(fx$repo, "s")

  expect_method_refused(
    fx, datom_write_set(fx$conn, list(member), tags = list(k = "v")), "a set"
  )
})

test_that("datom_sync() refuses an unknown method in a previewed table", {
  skip_if_no_git2r()
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  dir.create(input, showWarnings = FALSE)
  write.csv(data.frame(id = 1), file.path(input, "t.csv"), row.names = FALSE)
  scan <- function() suppressMessages(datom_sync_manifest(fx$conn))
  suppressMessages(datom_sync(fx$conn, scan()))
  name_unknown_method(fx$repo, "t")
  write.csv(data.frame(id = 2), file.path(input, "t.csv"), row.names = FALSE)
  preview <- scan()

  expect_method_refused(fx, datom_sync(fx$conn, preview), "a sync")
})

test_that("a write whose pull brings in an unknown method stops before writing", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  suppressMessages(datom_write(fx$conn, data.frame(id = 1), "u"))
  other <- local_second_clone(fx)
  name_unknown_method(other$repo, "u")
  stored <- snapshot_storage(fx)

  expect_error(
    suppressMessages(datom_write(fx$conn, data.frame(id = 2), "t")),
    class = "datom_version_algo_unknown", inherit = FALSE
  )

  expect_identical(snapshot_storage(fx), stored)
  # The pull brought the teammate's commit in; this clone added nothing to it.
  expect_identical(head_of(fx$repo), head_of(other$repo))
})

test_that("the version documents describe is the recorded one for an unknown method", {
  meta <- list(kind = "table", data_sha = "d", hash_algo = "datom-cv1",
               version_algo = "datom-mv9", created_at = "2026-01-01T00:00:00Z")
  history <- list(list(version = "recorded", data_sha = "d",
                       timestamp = "2026-01-01T00:00:00Z"))

  expect_identical(.datom_documents_version(meta, history), "recorded")
})

test_that("datom_validate() names the recorded version for an unknown method", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  suppressMessages(datom_write(fx$conn, data.frame(id = 1), "t"))
  key <- .datom_artifact_meta_key("t", "metadata")
  doc <- .datom_storage_read_json(fx$conn, key)
  doc$version_algo <- "datom-mv9"
  .datom_storage_write_json(fx$conn, key, doc)
  status <- function() {
    result <- suppressMessages(datom_validate(fx$conn))
    result$tables$status[result$tables$table == "t"]
  }
  expect_identical(status(), "ok")

  # A stored manifest row naming another version is still seen.
  manifest <- .datom_storage_read_json(fx$conn, ".metadata/manifest.json")
  manifest$artifacts$t$current_version <- strrep("0", 64L)
  .datom_storage_write_json(fx$conn, ".metadata/manifest.json", manifest)
  expect_identical(status(), "manifest_mismatch_s3")
})
