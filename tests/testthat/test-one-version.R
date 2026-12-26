# One version for one meaning (R13): the order and repeats of parents, and an
# empty list where there was nothing, make no new version. And a missing column
# name, or a missing parent or lineage field, is refused with nothing changed
# (R14).

# A parent record as a user could build one by hand: datom_write() checks its
# shape, not that the parent exists.
parent_record <- function(source = "P", table = "p", version = "abc123",
                          data_sha = "d1", lineage = NULL) {
  record <- list(source = source, table = table, version = version,
                 data_sha = data_sha)
  record$source_lineage <- lineage
  record
}

lineage_entry <- function(table, ...) {
  list(project = "P", table = table, version_sha = paste0("sha-", table), ...)
}

written_metadata <- function(fx, name) {
  jsonlite::read_json(file.path(fx$repo, name, "metadata.json"))
}

# `expr` is refused, its message naming `place`, and neither the clone nor
# storage changes.
expect_nothing_written <- function(fx, expr, place) {
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))
  err <- testthat::expect_error(expr)
  testthat::expect_match(cli::ansi_strip(conditionMessage(err)), place,
                         fixed = TRUE, label = place)
  testthat::expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)), before,
    label = paste("state after refusing", place)
  )
}

# The write changed nothing and recorded no second version.
expect_same_version <- function(fx, result, first, name = "out") {
  testthat::expect_identical(result$action, "none")
  testthat::expect_identical(result$metadata_sha, first$metadata_sha)
  testthat::expect_identical(nrow(datom_history(fx$conn, name)), 1L)
}

# --- Parents ------------------------------------------------------------------

test_that("the order and repeats of parents make no new version", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  # Two inputs with lineage of their own, as imported tables have.
  for (input in c("a", "b")) {
    suppressMessages(datom_write(
      fx$conn, data.frame(x = input), input, .table_type = "imported",
      .source_lineage = list(lineage_entry(input))
    ))
  }
  pin <- function(table) {
    datom_parent(fx$conn, table, datom_history(fx$conn, table)$version[[1L]])
  }
  a <- pin("a")
  b <- pin("b")
  write <- function(parents) {
    suppressMessages(
      datom_write(fx$conn, data.frame(y = 1), "out", parents = parents)
    )
  }

  first <- write(list(b, a))
  for (given in list(list(a, b), list(b, a), list(a, b, a))) {
    expect_same_version(fx, write(given), first)
  }

  recorded <- datom_get_parents(fx$conn, "out")
  expect_identical(vapply(recorded, function(p) p$table, ""), c("a", "b"))
  lineage <- datom_get_lineage(fx$conn, "out", depth = "source")
  expect_identical(vapply(lineage, function(e) e$table, ""), c("a", "b"))

  # The recompute in the lineage article still equals the record.
  recomputed <- datom_lineage_union(lapply(recorded, function(p) {
    datom_get_lineage(fx$conn, p$table, version = p$version, depth = "source")
  }))
  expect_identical(recomputed, lineage)
})

test_that("parents are recorded sorted by source, table, version and data_sha", {
  skip_if_no_git2r()
  # testthat collates in the C locale; a user's session usually does not, and
  # two sessions have to record one order.
  suppressWarnings(
    withr::local_collate("en_US.UTF-8", .local_envir = environment())
  )
  fx <- local_interrupt_project()

  # Listed in the order to be recorded. Each key decides somewhere: table "B"
  # before "a" (byte order), then data_sha, then version ahead of data_sha, then
  # source ahead of table. The second and third differ in data_sha alone, so
  # both are kept.
  sorted <- list(
    parent_record("P", "B", "2", "x"),
    parent_record("P", "a", "1", "x"),
    parent_record("P", "a", "1", "y"),
    parent_record("P", "a", "2", "a"),
    parent_record("Q", "A", "1", "a")
  )
  suppressMessages(datom_write(
    fx$conn, data.frame(y = 1), "out", parents = c(rev(sorted), sorted[3L])
  ))

  expect_identical(written_metadata(fx, "out")$parents, sorted)
})

test_that("how a value's encoding is marked does not change the order", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  # e-acute sorts before e-circumflex by UTF-8 bytes, and after it by the one
  # byte that Latin-1 gives e-acute.
  acute <- iconv("\u00e9", "UTF-8", "latin1")
  stopifnot(Encoding(acute) == "latin1")
  suppressMessages(datom_write(
    fx$conn, data.frame(y = 1), "out",
    parents = list(parent_record(table = "\u00ea"), parent_record(table = acute))
  ))

  expect_identical(
    vapply(written_metadata(fx, "out")$parents, function(p) p$table, ""),
    c("\u00e9", "\u00ea")
  )
})

test_that("a name or a class on a parent or lineage value is not recorded", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  record <- parent_record(
    source = I("P"), version = c(p = "abc123"),
    lineage = list(lineage_entry("raw", note = I("kept")))
  )

  suppressMessages(
    datom_write(fx$conn, data.frame(y = 1), "out", parents = list(record))
  )

  meta <- written_metadata(fx, "out")
  expect_identical(meta$parents, list(parent_record()))
  expect_identical(meta$source_lineage,
                   list(lineage_entry("raw", note = "kept")))
})

# --- Empty lists --------------------------------------------------------------

test_that("an empty list of parents means none", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(parents) {
    suppressMessages(
      datom_write(fx$conn, data.frame(y = 1), "out", parents = parents)
    )
  }

  first <- write(list())
  expect_false(any(c("parents", "source_lineage") %in%
                     names(written_metadata(fx, "out"))))
  for (given in list(NULL, list(), stats::setNames(list(), character()))) {
    expect_same_version(fx, write(given), first)
  }

  # Anything else that is not a list of records is refused.
  expect_error(write(character()), "list of entry lists")
})

test_that("an empty list as metadata means none", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(metadata) {
    suppressMessages(
      datom_write(fx$conn, data.frame(y = 1), "out", metadata = metadata)
    )
  }

  first <- write(list())
  expect_false("custom" %in% names(written_metadata(fx, "out")))
  for (given in list(NULL, list(), stats::setNames(list(), character()))) {
    expect_same_version(fx, write(given), first)
  }
})

# --- Missing names and fields -------------------------------------------------

test_that("a column with no name is refused, naming its position", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  d <- data.frame(a = 1, b = 2)
  names(d)[[2L]] <- NA

  expect_nothing_written(fx, datom_write(fx$conn, d, "t"),
                         "The name of column 2 is missing")

  report <- suppressMessages(datom_check_hashable(d))
  expect_identical(report$status, c("ok", "unsupported"))
  expect_match(report$recourse[[2L]], "The name of column 2 is missing",
               fixed = TRUE)
})

test_that("NA in a parent or lineage field is refused, naming entry and field", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  # The record under test is given second and sorts first: the message names
  # the entry as it was given.
  write <- function(second) {
    datom_write(fx$conn, data.frame(y = 1), "out",
                parents = list(parent_record(table = "q"), second))
  }

  for (field in c("source", "table", "version", "data_sha")) {
    bad <- parent_record()
    bad[[field]] <- NA_character_
    expect_nothing_written(fx, write(bad),
                           paste0("Entry 2 of `parents`: field ", field))
  }
  for (field in c("project", "table", "version_sha", "note")) {
    entry <- lineage_entry("raw", note = "n")
    entry[[field]] <- NA_character_
    bad <- parent_record(lineage = list(lineage_entry("ok"), entry))
    expect_nothing_written(fx, write(bad),
                           paste0("Entry 2 of `source_lineage`: field ", field))
  }
})

test_that("a lineage field with no name, or a name used twice, is refused", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(entry) {
    datom_write(fx$conn, data.frame(y = 1), "out", parents = list(
      parent_record(lineage = list(lineage_entry("ok"), entry))
    ))
  }
  base <- lineage_entry("raw")

  empty <- c(base, "extra")
  missing <- stats::setNames(empty, c(names(base), NA))
  for (entry in list(empty, missing)) {
    expect_nothing_written(
      fx, write(entry), "Entry 2 of `source_lineage`: field 4 has no name"
    )
  }
  for (field in c("note", "project", "table", "version_sha")) {
    entry <- c(lineage_entry("raw", note = "n"),
               stats::setNames(list("other"), field))
    expect_nothing_written(
      fx, write(entry),
      paste0("Entry 2 of `source_lineage`: field ", field, " is named")
    )
  }
})

test_that("an extra lineage field is one non-empty string", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write <- function(note) {
    entry <- c(lineage_entry("raw"), list(note = note))
    datom_write(fx$conn, data.frame(y = 1), "out",
                parents = list(parent_record(lineage = list(entry))))
  }

  for (note in list(1, TRUE, NULL, NA, "", character(), c("a", "b"), list("a"))) {
    expect_nothing_written(fx, write(note),
                           "field note must be a non-empty string")
  }
})
