# Tests for query operations
# Phase 5, Chunk 6

# --- datom_list() --------------------------------------------------------------

test_that("rejects non-datom_conn", {
  expect_error(datom_list("not_conn"), "datom_conn")
})

test_that("returns empty data frame when manifest has no tables", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L, updated_at = "2026-01-01",
        artifacts = list(), summary = list()
      )
    }
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn)

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 0)
  expect_true("name" %in% names(result))
})

test_that("returns data frame with one row per table", {
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      customers = list(
        kind = "table",
        current_version = "v1",
        current_data_sha = "sha1",
        last_updated = "2026-01-01"
      ),
      orders = list(
        kind = "table",
        current_version = "v2",
        current_data_sha = "sha2",
        last_updated = "2026-01-02"
      )
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn)

  expect_equal(nrow(result), 2)
  expect_equal(sort(result$name), c("customers", "orders"))
  expect_equal(result$current_version[result$name == "customers"], "v1")
  expect_equal(result$current_data_sha[result$name == "orders"], "sha2")
})

test_that("filters tables by glob pattern", {
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      customer_us = list(kind = "table", current_version = "v1", last_updated = "2026-01-01"),
      customer_eu = list(kind = "table", current_version = "v2", last_updated = "2026-01-02"),
      orders = list(kind = "table", current_version = "v3", last_updated = "2026-01-03")
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn, pattern = "customer_*")

  expect_equal(nrow(result), 2)
  expect_true(all(grepl("^customer_", result$name)))
})

test_that("returns empty data frame when pattern matches nothing", {
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      customers = list(kind = "table", current_version = "v1", last_updated = "2026-01-01")
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())

  # The fixture has to be non-empty for the pattern to be what makes the result
  # empty. Without this line the test passes just as well against a manifest
  # nothing was read from at all -- the same green either way.
  expect_equal(nrow(datom_list(conn)), 1)

  result <- datom_list(conn, pattern = "zzz_*")

  expect_equal(nrow(result), 0)
})

test_that("includes version_count when include_versions = TRUE", {
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      customers = list(
        kind = "table",
        current_version = "v1",
        last_updated = "2026-01-01",
        version_count = 15L
      )
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())

  result_no <- datom_list(conn, include_versions = FALSE)
  expect_false("version_count" %in% names(result_no))

  result_yes <- datom_list(conn, include_versions = TRUE)
  expect_true("version_count" %in% names(result_yes))
  expect_equal(result_yes$version_count, 15L)
})

test_that("reads correct S3 key for manifest", {
  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      captured_key <<- s3_key
      list(schema_version = 2L, artifacts = list())
    }
  )

  conn <- mock_datom_conn(list())
  datom_list(conn)

  expect_equal(captured_key, ".metadata/manifest.json")
})

test_that("errors when manifest cannot be read from S3", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) stop("NoSuchKey")
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_list(conn), "manifest")
})

test_that("handles missing fields gracefully with NA", {
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      sparse = list(kind = "table")
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn)

  expect_equal(nrow(result), 1)
  expect_equal(result$name, "sparse")
  expect_true(is.na(result$current_version))
  expect_true(is.na(result$last_updated))
})

test_that("truncates hashes by default (short_hash = TRUE)", {
  full_sha <- "a793e733037c6d3152f22063a5e7f7be0fb27cfc0e9bf5b0c841a05997774e0f"
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      dm = list(
        kind = "table",
        current_version = full_sha,
        current_data_sha = full_sha,
        last_updated = "2026-01-01"
      )
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn)

  expect_equal(nchar(result$current_version), 8)
  expect_equal(result$current_version, substr(full_sha, 1, 8))
  expect_equal(nchar(result$current_data_sha), 8)
})

test_that("returns full hashes with short_hash = FALSE", {
  full_sha <- "a793e733037c6d3152f22063a5e7f7be0fb27cfc0e9bf5b0c841a05997774e0f"
  manifest <- list(
    schema_version = 2L,
    artifacts = list(
      dm = list(
        kind = "table",
        current_version = full_sha,
        current_data_sha = full_sha,
        last_updated = "2026-01-01"
      )
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) manifest
  )

  conn <- mock_datom_conn(list())
  result <- datom_list(conn, short_hash = FALSE)

  expect_equal(result$current_version, full_sha)
  expect_equal(result$current_data_sha, full_sha)
})


# --- datom_history() -----------------------------------------------------------

test_that("rejects non-datom_conn", {
  expect_error(datom_history("not_conn", "t"), "datom_conn")
})

test_that("validates table name", {
  conn <- mock_datom_conn(list())
  expect_error(datom_history(conn, ""), "must not be empty")
})

test_that("rejects invalid n", {
  conn <- mock_datom_conn(list())
  expect_error(datom_history(conn, "tbl", n = 0), "positive")
  expect_error(datom_history(conn, "tbl", n = -1), "positive")
  expect_error(datom_history(conn, "tbl", n = "x"), "positive")
})

test_that("returns data frame with version history", {
  history <- list(
    list(
      version = "meta_sha_1",
      data_sha = "data_sha_1",
      timestamp = "2026-01-15T10:00:00Z",
      author = "jane@co.com",
      commit_message = "Initial load"
    ),
    list(
      version = "meta_sha_2",
      data_sha = "data_sha_2",
      timestamp = "2026-01-14T10:00:00Z",
      author = "john@co.com",
      commit_message = "Fix data"
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "customers", short_hash = FALSE)

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 2)
  expect_equal(result$version[1], "meta_sha_1")
  expect_equal(result$data_sha[2], "data_sha_2")
  expect_equal(result$author[1], "jane@co.com")
  expect_equal(result$commit_message[2], "Fix data")
})

test_that("limits results to n entries", {
  history <- list(
    list(version = "v1", data_sha = "s1", timestamp = "t1"),
    list(version = "v2", data_sha = "s2", timestamp = "t2"),
    list(version = "v3", data_sha = "s3", timestamp = "t3")
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "tbl", n = 2)

  expect_equal(nrow(result), 2)
  expect_equal(result$version, c("v1", "v2"))
})

test_that("returns empty data frame for empty history", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) list()
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "tbl")

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 0)
  expect_true("version" %in% names(result))
})

test_that("reads correct S3 key for version history", {
  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      captured_key <<- s3_key
      list()
    }
  )

  conn <- mock_datom_conn(list())
  datom_history(conn, "ADSL")

  expect_equal(captured_key, "ADSL/.metadata/version_history.json")
})

test_that("errors when version history cannot be read from S3", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) stop("NoSuchKey")
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_history(conn, "ghost"), "No version history")
})

test_that("handles author as list (name + email)", {
  history <- list(
    list(
      version = "v1",
      data_sha = "s1",
      timestamp = "2026-01-01",
      author = list(name = "Jane Doe", email = "jane@co.com"),
      commit_message = "Update"
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "tbl")

  expect_equal(result$author, "Jane Doe <jane@co.com>")
})

test_that("handles missing fields with NA", {
  history <- list(
    list(version = "v1")
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "tbl")

  expect_equal(nrow(result), 1)
  expect_equal(result$version, "v1")
  expect_true(is.na(result$data_sha))
  expect_true(is.na(result$author))
})

test_that("truncates version and data_sha when short_hash = TRUE", {
  full_version <- "a793e733037c6d3152f22063a5e7f7be0fb27cfc0e9bf5b0c841a05997774e0f"
  full_data_sha <- "2320b970ae25b8393e2b421ecfe4fa0b9218f3de69cda83db4a22d002657aed7"
  history <- list(
    list(
      version = full_version,
      data_sha = full_data_sha,
      timestamp = "2026-01-15T10:00:00Z",
      author = "jane@co.com",
      commit_message = "Sync dm"
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "dm", short_hash = TRUE)

  expect_equal(nchar(result$version), 8)
  expect_equal(result$version, substr(full_version, 1, 8))
  expect_equal(nchar(result$data_sha), 8)
  expect_equal(result$data_sha, substr(full_data_sha, 1, 8))
})

test_that("returns full hashes by default (short_hash = FALSE)", {
  full_version <- "a793e733037c6d3152f22063a5e7f7be0fb27cfc0e9bf5b0c841a05997774e0f"
  full_data_sha <- "2320b970ae25b8393e2b421ecfe4fa0b9218f3de69cda83db4a22d002657aed7"
  history <- list(
    list(
      version = full_version,
      data_sha = full_data_sha,
      timestamp = "2026-01-15T10:00:00Z"
    )
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) history
  )

  conn <- mock_datom_conn(list())
  result <- datom_history(conn, "dm")

  expect_equal(result$version, full_version)
  expect_equal(result$data_sha, full_data_sha)
})


# --- datom_get_parents() -------------------------------------------------------

test_that("datom_get_parents rejects non-datom_conn", {
  expect_error(datom_get_parents("not_conn", "tbl"), "datom_conn")
})

test_that("datom_get_parents validates table name", {
  conn <- mock_datom_conn(list())
  expect_error(datom_get_parents(conn, ""), "must not be empty")
  expect_error(datom_get_parents(conn, "bad name!"), class = "rlang_error")
})

test_that("returns parents from current metadata", {
  parents <- list(
    list(source = "proj_a", table = "tbl1", version = "sha_abc"),
    list(source = "proj_b", table = "tbl2", version = "sha_def")
  )
  metadata <- list(
    data_sha = "sha1",
    table_type = "derived",
    parents = parents,
    nrow = 10L
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      expect_equal(s3_key, "customers/.metadata/metadata.json")
      metadata
    }
  )

  conn <- mock_datom_conn(list())
  result <- datom_get_parents(conn, "customers")

  expect_length(result, 2)
  expect_equal(result[[1]]$source, "proj_a")
  expect_equal(result[[1]]$table, "tbl1")
  expect_equal(result[[1]]$version, "sha_abc")
  expect_equal(result[[2]]$source, "proj_b")
})

test_that("returns NULL for imported table (no parents)", {
  metadata <- list(
    data_sha = "sha1",
    table_type = "imported",
    nrow = 10L
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) metadata
  )

  conn <- mock_datom_conn(list())
  result <- datom_get_parents(conn, "imported_tbl")

  expect_null(result)
})

test_that("returns NULL for derived table with no recorded lineage", {
  metadata <- list(
    data_sha = "sha1",
    table_type = "derived",
    nrow = 10L
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) metadata
  )

  conn <- mock_datom_conn(list())
  result <- datom_get_parents(conn, "no_lineage_tbl")

  expect_null(result)
})

test_that("reads versioned metadata snapshot when version provided", {
  parents <- list(
    list(source = "proj_a", table = "tbl1", version = "sha_v1")
  )
  versioned_meta <- list(
    data_sha = "sha_old",
    table_type = "derived",
    parents = parents,
    nrow = 5L
  )

  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      captured_key <<- s3_key
      versioned_meta
    }
  )

  conn <- mock_datom_conn(list())
  result <- datom_get_parents(conn, "tbl", version = "abc123def456")

  expect_equal(captured_key, "tbl/.metadata/abc123def456.json")
  expect_length(result, 1)
  expect_equal(result[[1]]$source, "proj_a")
})

test_that("errors when table not found (current)", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      stop("Failed to read JSON from S3")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_get_parents(conn, "ghost"), "No metadata found")
})

test_that("errors when versioned snapshot not found", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      stop("Failed to read JSON from S3")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(
    datom_get_parents(conn, "tbl", version = "deadbeef"),
    "not found"
  )
})

test_that("rejects invalid version argument", {
  conn <- mock_datom_conn(list())
  expect_error(datom_get_parents(conn, "tbl", version = ""), "non-empty")
  expect_error(datom_get_parents(conn, "tbl", version = 123), "non-empty")
})


# --- datom_get_lineage() -------------------------------------------------------

test_that("datom_get_lineage rejects non-datom_conn", {
  expect_error(datom_get_lineage("not_conn", "tbl"), "datom_conn")
})

test_that("datom_get_lineage validates table name", {
  conn <- mock_datom_conn(list())
  expect_error(datom_get_lineage(conn, ""), "must not be empty")
  expect_error(datom_get_lineage(conn, "bad name!"), class = "rlang_error")
})

test_that("rejects invalid depth", {
  conn <- mock_datom_conn(list())
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) list(source_lineage = NULL)
  )
  expect_error(datom_get_lineage(conn, "tbl", depth = "all"), "should be one of")
})

test_that("rejects invalid version argument", {
  conn <- mock_datom_conn(list())
  expect_error(datom_get_lineage(conn, "tbl", version = ""), "non-empty")
  expect_error(datom_get_lineage(conn, "tbl", version = 123), "non-empty")
})

test_that("depth = 'source' returns source_lineage from current metadata", {
  sl <- list(
    list(project = "raw-proj", table = "dm", version_sha = "v1"),
    list(project = "raw-proj", table = "lb", version_sha = "v2")
  )
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) list(source_lineage = sl)
  )
  conn <- mock_datom_conn(list())
  result <- datom_get_lineage(conn, "analysis_pop")

  expect_length(result, 2)
  expect_equal(result[[1]]$project, "raw-proj")
  expect_equal(result[[1]]$table, "dm")
  expect_equal(result[[2]]$table, "lb")
})

test_that("depth = 'parents' returns parents from current metadata", {
  parents <- list(list(source = "p", table = "dm_clean", version = "sha_abc"))
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) list(parents = parents)
  )
  conn <- mock_datom_conn(list())
  result <- datom_get_lineage(conn, "analysis_pop", depth = "parents")

  expect_length(result, 1)
  expect_equal(result[[1]]$table, "dm_clean")
})

test_that("depth = 'source' returns NULL when source_lineage absent", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) list(data_sha = "abc")
  )
  conn <- mock_datom_conn(list())
  result <- datom_get_lineage(conn, "old_table")
  expect_null(result)
})

test_that("depth = 'parents' returns NULL when parents absent", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) list(data_sha = "abc")
  )
  conn <- mock_datom_conn(list())
  result <- datom_get_lineage(conn, "old_table", depth = "parents")
  expect_null(result)
})

test_that("reads versioned metadata snapshot when version provided", {
  sl <- list(list(project = "p", table = "t", version_sha = "v1"))
  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) {
      captured_key <<- key
      list(source_lineage = sl)
    }
  )
  conn <- mock_datom_conn(list())
  result <- datom_get_lineage(conn, "tbl", version = "abc123def456")

  expect_true(grepl("abc123def456\\.json$", captured_key))
  expect_equal(result[[1]]$version_sha, "v1")
})

test_that("errors on missing table (no metadata)", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) stop("not found")
  )
  conn <- mock_datom_conn(list())
  expect_error(datom_get_lineage(conn, "ghost"), "No metadata found")
})

test_that("errors on missing version snapshot", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) stop("not found")
  )
  conn <- mock_datom_conn(list())
  expect_error(
    datom_get_lineage(conn, "tbl", version = "deadbeef"),
    "not found"
  )
})

test_that("datom_get_lineage rejects a path-traversal version (#74 G)", {
  conn <- mock_datom_conn(list())
  expect_error(datom_get_lineage(conn, "tbl", version = "../../secret"), "hex")
  expect_error(datom_get_lineage(conn, "tbl", version = "not-hex"), "hex")
  expect_error(datom_get_lineage(conn, "tbl", version = "abc"), "hex")
})


# --- .datom_lineage_union() ----------------------------------------------------

test_that("union of empty lists returns empty list", {
  expect_length(.datom_lineage_union(list(list(), list())), 0)
})

test_that("union deduplicates identical entries", {
  e <- list(project = "p", table = "t", version_sha = "v")
  result <- .datom_lineage_union(list(list(e), list(e)))
  expect_length(result, 1)
})

test_that("union keeps distinct entries", {
  a <- list(project = "p", table = "t1", version_sha = "v1")
  b <- list(project = "p", table = "t2", version_sha = "v2")
  result <- .datom_lineage_union(list(list(a), list(b)))
  expect_length(result, 2)
})

test_that("union keeps both versions when project+table same but sha differs", {
  v1 <- list(project = "p", table = "t", version_sha = "v1")
  v2 <- list(project = "p", table = "t", version_sha = "v2")
  result <- .datom_lineage_union(list(list(v1), list(v2)))
  expect_length(result, 2)
})


# --- datom_history(): which version is current ---------------------------------

test_that("going back to earlier content moves the label, not the lines", {
  fx <- local_interrupt_project()
  write <- function(x, message) {
    suppressMessages(datom_write(fx$conn, data.frame(x = x), name = "t",
                                 message = message))
  }
  a <- write(1:3, "write A")
  b <- write(1:5, "write B")
  expect_identical(datom_history(fx$reader, "t")$current, c(TRUE, FALSE))

  write(1:3, "back to A")

  for (conn in list(fx$conn, fx$reader)) {
    history <- datom_history(conn, "t")
    expect_identical(history$version, c(b$metadata_sha, a$metadata_sha))
    expect_identical(history$current, c(FALSE, TRUE))
    # The documented way to name the current version gives the one a read returns.
    current <- subset(history, current)$version
    expect_identical(datom_read(conn, "t"),
                     datom_read(conn, "t", version = current))
  }
})

test_that("the label tells apart versions that hold the same data", {
  # Same data three times, so `data_sha` cannot say which version is current.
  fx <- local_interrupt_project()
  write <- function(status) {
    suppressMessages(datom_write(fx$conn, data.frame(x = 1:3), name = "t",
                                 metadata = list(status = status,
                                                 note = "caf\u00e9")))
  }
  draft <- write("draft")
  write("final")
  write("draft")

  history <- datom_history(fx$reader, "t")
  expect_length(unique(history$data_sha), 1L)
  expect_identical(subset(history, current)$version, draft$metadata_sha)
})

test_that("the current version is shown even when it is older than n", {
  fx <- local_interrupt_project()
  versions <- purrr::map_chr(c(1:4, 1L), function(i) {
    suppressMessages(
      datom_write(fx$conn, data.frame(x = i), name = "t")
    )$metadata_sha
  })

  history <- datom_history(fx$reader, "t", n = 2)
  expect_identical(history$version, versions[c(4, 3, 1)])
  expect_identical(history$current, c(FALSE, FALSE, TRUE))
})

test_that("a set's current version is labelled too", {
  fx <- local_interrupt_project(mode = "product", set = "s")
  dm <- suppressMessages(datom_write(fx$conn, data.frame(x = 1:3), name = "dm"))
  write <- function(label) {
    suppressMessages(datom_write_set(
      fx$conn, list(datom_member(fx$conn, "dm", dm$metadata_sha,
                                 tags = list(type = label)))
    ))
  }
  first <- write("input")
  write("output")
  write("input")

  history <- datom_history(fx$reader, "s")
  expect_identical(history$current, c(FALSE, TRUE))
  expect_identical(subset(history, current)$version, first$metadata_sha)
})

# One table, "t". `x` sets the data and `status` the custom metadata, so two
# writes can differ in either alone.
write_t <- function(fx, x, status = "draft") {
  suppressMessages(datom_write(fx$conn, data.frame(x = x), name = "t",
                               metadata = list(status = status)))
}

# The one stored metadata.json of a project holding one table.
stored_record <- function(fx) {
  path <- list.files(file.path(fx$root, "storage"), "^metadata[.]json$",
                     recursive = TRUE, full.names = TRUE, all.files = TRUE)
  stopifnot(length(path) == 1L)
  path
}

edit_record <- function(fx, ...) {
  path <- stored_record(fx)
  record <- utils::modifyList(jsonlite::read_json(path), list(...))
  writeLines(.datom_to_json(record), path)
}

test_that("after a write stopped partway, the label names the version the record holds", {
  cases <- list(
    "new data" = list(before = list(list(1:3)), stopped = list(1:5)),
    "back to earlier data" = list(before = list(list(1:3), list(1:5)),
                                  stopped = list(1:3)),
    "back to earlier custom metadata" = list(
      before = list(list(1:3, "draft"), list(1:3, "final")),
      stopped = list(1:3, "draft")
    )
  )
  # The record is uploaded after the history and before the list of tables: a
  # stop at the first leaves the earlier record, at the second the new one.
  for (step in c("metadata_json", "manifest")) {
    for (case in names(cases)) {
      label <- paste(case, "- stopped at", step)
      fx <- local_interrupt_project()
      ids <- purrr::map_chr(cases[[case]]$before, function(args) {
        do.call(write_t, c(list(fx), args))$metadata_sha
      })
      local({
        local_break_at(step, "t")
        expect_error(do.call(write_t, c(list(fx), cases[[case]]$stopped)),
                     class = "datom_test_break", label = label)
      })

      history <- datom_history(fx$reader, "t")
      # The stopped write added a line, or went back to the first version.
      stopped <- c(setdiff(history$version, ids), ids[[1L]])[[1L]]
      expected <- if (step == "metadata_json") ids[[length(ids)]] else stopped
      current <- subset(history, current)$version

      expect_identical(current, expected, label = label)
      expect_identical(datom_read(fx$reader, "t"),
                       datom_read(fx$reader, "t", version = current),
                       label = label)
    }
  }
})

test_that("the record is read before the history, so a write landing between is harmless", {
  fx <- local_interrupt_project()
  first <- write_t(fx, 1:3)
  real <- get(".datom_storage_read_json", envir = asNamespace("datom"))
  landed <- FALSE
  local_mocked_bindings(.datom_storage_read_json = function(conn, key) {
    out <- real(conn, key)
    if (!landed) {
      landed <<- TRUE
      write_t(fx, 1:5)
    }
    out
  })

  history <- datom_history(fx$reader, "t")

  expect_true(landed)
  expect_identical(nrow(history), 2L)
  expect_identical(subset(history, current)$version, first$metadata_sha)
})

test_that("a record from a newer datom is matched on its data and time, never guessed", {
  fx <- local_interrupt_project()
  write_t(fx, 1:3)
  second <- write_t(fx, 1:5)
  edit_record(fx, newer_field = "x")

  # One line carries both its data_sha and its created_at.
  history <- datom_history(fx$reader, "t")
  expect_identical(subset(history, current)$version, second$metadata_sha)
})

test_that("going back under a record from a newer datom gives NA, not a guess", {
  fx <- local_interrupt_project()
  # Times are recorded to the second; keep the three writes apart.
  draft <- write_t(fx, 1:3, "draft")
  Sys.sleep(1.1)
  write_t(fx, 1:3, "final")
  Sys.sleep(1.1)
  write_t(fx, 1:3, "draft")
  expect_identical(
    subset(datom_history(fx$reader, "t"), current)$version, draft$metadata_sha
  )

  edit_record(fx, newer_field = "x")

  expect_identical(datom_history(fx$reader, "t")$current, c(NA, NA))
})

test_that(".datom_certain_current_version() never picks between candidates", {
  history <- list(
    list(version = "v2", data_sha = "d", timestamp = "t2"),
    list(version = "v1", data_sha = "d", timestamp = "t1")
  )
  # A field no build knows, so the record has no own version to use.
  current_of <- function(..., entries = history) {
    .datom_certain_current_version(list(newer_field = "x", ...), entries)
  }

  expect_identical(current_of(data_sha = "d", created_at = "t1"), "v1")
  expect_identical(current_of(data_sha = "d", created_at = "t3"), NA_character_)
  expect_identical(current_of(data_sha = "e", created_at = "t1"), NA_character_)
  expect_identical(current_of(data_sha = "d"), NA_character_)
  expect_identical(current_of(created_at = "t1"), NA_character_)
  # Two versions written in one second.
  same_time <- purrr::map(history, utils::modifyList, list(timestamp = "t1"))
  expect_identical(
    current_of(data_sha = "d", created_at = "t1", entries = same_time),
    NA_character_
  )
  # One line holds this data, at another time: still not settled.
  expect_identical(
    current_of(data_sha = "d", created_at = "t3", entries = history[1L]),
    NA_character_
  )
  expect_identical(.datom_certain_current_version(NULL, history), NA_character_)
  expect_identical(.datom_certain_current_version("a", history),
                   NA_character_)
  # A record that cannot be hashed (a blank name) is still matched this way.
  unhashable <- list(version_algo = "datom-mv1", data_sha = "d",
                     created_at = "t1", custom = stats::setNames(list(1), ""))
  expect_identical(.datom_certain_current_version(unhashable, history), "v1")
})

test_that("a record that cannot be read costs the label, not the history", {
  fx <- local_interrupt_project()
  write_t(fx, 1:3)
  record <- stored_record(fx)

  # Damaged, then missing.
  writeLines("not json", record)
  history <- datom_history(fx$reader, "t")
  expect_identical(nrow(history), 1L)
  expect_identical(history$current, NA)
  unlink(record)
  expect_identical(datom_history(fx$reader, "t")$current, NA)
  # No answer rather than a wrong one.
  expect_length(subset(datom_history(fx$reader, "t"), current)$version, 0L)
})

test_that("a record in a newer format is not used, and the history says so", {
  fx <- local_interrupt_project()
  write_t(fx, 1:3)
  edit_record(fx, schema_version = 99L)

  expect_warning(history <- datom_history(fx$reader, "t"), "newer\\s+format")

  expect_identical(nrow(history), 1L)
  expect_identical(history$current, NA)
})

test_that("an expired login while reading the record is not swallowed", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) {
      if (endsWith(key, "version_history.json")) return(list(list(version = "v1")))
      stop(errorCondition("expired", class = "datom_credentials_error"))
    }
  )
  expect_error(datom_history(mock_datom_conn(list()), "dm"),
               class = "datom_credentials_error", inherit = FALSE)
})

test_that("the zero-row history frame has the same columns", {
  one <- list(list(version = "v1"))
  local_mocked_bindings(.datom_storage_read_json = function(conn, key) one)
  full <- datom_history(mock_datom_conn(list()), "dm")
  one <- list()
  empty <- datom_history(mock_datom_conn(list()), "dm")
  expect_identical(nrow(empty), 0L)
  expect_identical(names(empty), names(full))
  expect_type(empty$current, "logical")
})


# --- datom_status() ------------------------------------------------------------

test_that("datom_status rejects non-datom_conn", {
  expect_error(datom_status("not_conn"), "datom_conn")
})

test_that("datom_status returns connection info for reader", {
  conn <- mock_datom_conn(list())
  conn$role <- "reader"

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(a = list(kind = "table"), b = list(kind = "table"))
      )
    }
  )

  result <- datom_status(conn)

  expect_equal(result$connection$project_name, "test-project")
  expect_equal(result$connection$role, "reader")
  expect_equal(result$tables$count, 2)
  expect_true(result$tables$available)
  expect_false(result$connection$has_path)
})

test_that("datom_status handles S3 manifest read failure", {
  conn <- mock_datom_conn(list())

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) stop("S3 error")
  )

  result <- datom_status(conn)

  expect_false(result$tables$available)
  expect_equal(result$tables$count, 0)
})

test_that("datom_status shows git info for developer", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = c("R/foo.R"), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(result$git$branch, "main")
    expect_equal(result$git$uncommitted, "R/foo.R")
  })
})

test_that("datom_status shows clean git when no changes", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(length(result$git$uncommitted), 0)
  })
})

test_that("datom_status shows input_files sync state", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")
    writeLines("id\n1", "input_files/new_tbl.csv")
    writeLines("id\n2", "input_files/existing.csv")

    # Manifest has existing with matching SHA
    existing_sha <- .datom_compute_original_file_sha("input_files/existing.csv")
    fs::dir_create(".datom")
    jsonlite::write_json(list(
      schema_version = 2L,
      artifacts = list(
        existing = list(kind = "table", original_file_sha = existing_sha)
      )
    ), ".datom/manifest.json", auto_unbox = TRUE)

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(result$input_files$n_total, 2)
    expect_equal(result$input_files$n_new, 1)
    expect_equal(result$input_files$n_unchanged, 1)
    expect_equal(result$input_files$n_changed, 0)
  })
})

test_that("datom_status reports the product mode and skips the input-files line", {
  # The input-files line is the misreport this fixes: on a product repo it said
  # "directory empty", which describes a repo with nothing to onboard rather than
  # one that never will. The directory is still created at init -- not creating it
  # would change what init guarantees about the tree for a cosmetic gain -- so the
  # skip lives here.
  #
  # The mode is read off the CONNECTION, because this verb reports rather than
  # decides. Every check that authorises a write re-reads the config file.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    conn$mode <- "product"

    fs::dir_create("input_files")

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) {
        list(schema_version = 2L, artifacts = list())
      },
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_identical(result$connection$mode, "product")
    expect_null(result$input_files)

    printed <- cli::ansi_strip(paste(
      capture.output(datom_status(conn), type = "message"), collapse = "\n"
    ))
    expect_match(printed, "Mode:")
    expect_no_match(printed, "Input files")
  })
})

test_that("datom_status says nothing about mode on an ordinary repo", {
  # Absent IS "ordinary data repo", so a "Mode: standard" line would invent a
  # state the config does not record -- and a reader connection never parses that
  # config at all, so it cannot know either way.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    fs::dir_create("input_files")

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) {
        list(schema_version = 2L, artifacts = list())
      },
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)
    expect_null(result$connection$mode)
    expect_false(is.null(result$input_files))

    printed <- cli::ansi_strip(paste(
      capture.output(datom_status(conn), type = "message"), collapse = "\n"
    ))
    expect_no_match(printed, "Mode:")
    expect_match(printed, "Input files")
  })
})

test_that("datom_status omits input_files when dir missing", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_null(result$input_files)
  })
})

test_that("datom_status detects changed input files", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")
    writeLines("id\n99", "input_files/orders.csv")

    fs::dir_create(".datom")
    jsonlite::write_json(list(
      schema_version = 2L,
      artifacts = list(orders = list(kind = "table", original_file_sha = "old_sha"))
    ), ".datom/manifest.json", auto_unbox = TRUE)

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(result$input_files$n_changed, 1)
    expect_equal(result$input_files$n_new, 0)
  })
})

test_that("datom_status returns correct structure", {
  conn <- mock_datom_conn(list())

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list())
  )

  result <- datom_status(conn)

  expect_type(result, "list")
  expect_true("connection" %in% names(result))
  expect_true("tables" %in% names(result))
  expect_equal(result$connection$root, "test-bucket")
})

test_that("datom_status handles empty input_files dir", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(result$input_files$n_total, 0)
  })
})


# --- schema_version gate: reader entry points ----------------------------------

test_that("datom_list rebuilds a manifest declaring a newer schema", {
  # AMENDED. This test used to assert an abort, which was correct until the
  # manifest gained something to rebuild it from: every fact in it is also
  # recorded in the per-artifact documents it summarises. A READER now
  # reconstructs and warns; a WRITER meeting this same document is still refused
  # (test-forward-compat.R). Same evidence, opposite responses.
  mock_rebuildable_store(
    manifest = list(schema_version = 99L, artifacts = list(dm = list())),
    artifacts = list(dm = mock_stored_artifact())
  )

  conn <- mock_datom_conn(list())
  warnings <- capture_warnings(result <- datom_list(conn))

  # Exactly one, not one per artifact and not one per read.
  expect_length(warnings, 1L)
  # Still the one thing the user can act on. Reported as its own outcome, never
  # reworded into datom_list()'s "Could not read manifest" -- which is what the
  # abort this replaced was guarding.
  expect_match(warnings, "install_github")
  expect_false(any(grepl("Could not read manifest", warnings)))

  expect_equal(nrow(result), 1L)
  expect_equal(result$name, "dm")
  expect_equal(result$kind, "table")
})

test_that("datom_list tolerates a manifest with no schema_version", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(tables = list(dm = list(current_version = "v1")))
    }
  )

  conn <- mock_datom_conn(list())
  expect_equal(nrow(datom_list(conn)), 1)
})

test_that("datom_list reads the frozen old-format manifest as non-empty (AC30)", {
  # tests/testthat/fixtures/manifest-v1.json is a preserved copy of the manifest
  # shape every repo written so far has: no schema_version, artifacts under
  # `tables`. It is frozen -- do not update it to a newer shape. It is the only
  # mechanical evidence that existing repos still list their contents.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      jsonlite::read_json(testthat::test_path("fixtures", "manifest-v1.json"))
    }
  )

  result <- datom_list(mock_datom_conn(list()))

  expect_equal(nrow(result), 1)
  expect_equal(result$name, "dm")
  # The fixture's entry declares no kind -- nothing did, before sets existed --
  # so this row is typed only because the conversion typed it on the way in.
  expect_equal(result$kind, "table")
})

test_that("datom_status rebuilds on a newer schema rather than reporting it unreadable", {
  # AMENDED from an abort, for the reason in the datom_list test above. What has
  # NOT changed is the part that mattered: datom_status() tolerates an unreadable
  # manifest so it can still describe a connection when storage is down, and a
  # too-new document must never ride that tolerance. It does not -- the outcome
  # here is a rebuild with a warning, and the manifest is reported available.
  mock_rebuildable_store(
    manifest = list(schema_version = 3L),
    artifacts = list(dm = mock_stored_artifact())
  )

  conn <- mock_datom_conn(list())
  warnings <- capture_warnings(result <- datom_status(conn))

  expect_length(warnings, 1L)
  expect_match(warnings, "install_github")
  expect_true(result$tables$available)
  expect_equal(result$tables$count, 1L)
})

test_that("datom_status still reports an unreadable manifest as unavailable", {
  # Guard for the restructure above: making the schema check fatal must not
  # make an ordinary storage failure fatal too.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) stop("S3 error")
  )

  conn <- mock_datom_conn(list())
  result <- datom_status(conn)

  expect_false(result$tables$available)
  expect_equal(result$tables$count, 0)
  expect_match(result$tables$error, "S3 error")
})

test_that("datom_status rebuilds a local clone declaring a newer schema", {
  # AMENDED from an abort. The clone can be ahead of this build: a collaborator on
  # a newer datom writes, this developer pulls. Storage is fine here, so the
  # rebuild can only have been triggered by the local file -- and it is
  # reconstructed FROM STORAGE, which is the only copy of the facts a build in
  # this position can read.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")
    writeLines("id\n1", "input_files/dm.csv")
    fs::dir_create(".datom")
    jsonlite::write_json(
      list(schema_version = 3L, artifacts = list()),
      ".datom/manifest.json",
      auto_unbox = TRUE
    )

    # The storage copy is current and carries an empty-but-present artifact list,
    # so it does NOT trigger a rebuild of its own -- only the clone read does.
    mock_rebuildable_store(
      manifest = list(schema_version = 2L, artifacts = list()),
      artifacts = list(dm = mock_stored_artifact())
    )
    local_mocked_bindings(
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    warnings <- capture_warnings(result <- datom_status(conn))

    expect_length(warnings, 1L)
    expect_match(warnings, "\\.datom/manifest\\.json")
    expect_true(result$tables$available)
  })
})

test_that("datom_list reports an unreadable manifest with the underlying cause", {
  # The read failure now travels back as a value rather than through a handler,
  # so pin that its message still reaches the user.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) stop("bucket unreachable")
  )

  err <- expect_error(datom_list(mock_datom_conn(list())))

  expect_match(conditionMessage(err), "Could not read manifest")
  expect_match(conditionMessage(err), "bucket unreachable")
})

test_that("datom_status input file scan sees entries in an old-format manifest", {
  # The clone-copy reader must find artifacts under the old key. With a real
  # entry present, a reader looking in the wrong place reports the file as new
  # rather than changed.
  # Absolute path resolved before with_tempdir() changes the working directory.
  fixture <- fs::path_abs(testthat::test_path("fixtures", "manifest-v1.json"))

  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")
    writeLines("id\n1", "input_files/dm.csv")
    fs::dir_create(".datom")
    fs::file_copy(fixture, ".datom/manifest.json")

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    result <- datom_status(conn)

    expect_equal(result$input_files$n_total, 1)
    expect_equal(result$input_files$n_changed, 1)
    expect_equal(result$input_files$n_new, 0)
  })
})

test_that("datom_status input file scan re-signals a corrupt local manifest", {
  # A present-but-unparseable manifest must not fall into the empty-manifest
  # fallback, which would report every input file as new.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("input_files")
    writeLines("id\n1", "input_files/dm.csv")
    fs::dir_create(".datom")
    writeLines('{"tables": {', ".datom/manifest.json")

    local_mocked_bindings(
      .datom_storage_read_json = function(conn, s3_key) list(schema_version = 2L, artifacts = list()),
      .datom_status_git = function(path) {
        list(uncommitted = character(), branch = "main")
      }
    )

    expect_error(datom_status(conn))
  })
})

test_that("datom_status's stored error has no escape codes when colour is on", {
  # $tables$error is a returned field, so a user prints or logs the string
  # itself. cli's colour and hyperlink escapes would appear as literal text.
  # Colour is forced ON here: with it off, cli emits no escapes and the
  # assertion would pass no matter what the code did.
  withr::local_options(cli.num_colors = 256, cli.hyperlink = TRUE)

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      cli::cli_abort(c(
        "JSON file not found in local store.",
        "x" = "Key: {.val {s3_key}}"
      ))
    }
  )

  result <- datom_status(mock_datom_conn(list()))

  expect_false(result$tables$available)
  expect_match(result$tables$error, "JSON file not found")
  expect_false(grepl("\033", result$tables$error, fixed = TRUE))
})


# --- typed artifacts: kind on every row and in the counters --------------------
# The fixture carrying a `kind = "set"` entry is what makes these assertions
# mean anything: nothing writes a set yet, so a filter left out would pass
# against a tables-only manifest.

test_that("datom_list surfaces kind on every row, for both kinds", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(
          dm = list(kind = "table", current_version = "v1"),
          adam = list(kind = "set", current_version = "v2")
        )
      )
    }
  )

  result <- datom_list(mock_datom_conn(list()))

  expect_true("kind" %in% names(result))
  expect_equal(result$kind[result$name == "dm"], "table")
  expect_equal(result$kind[result$name == "adam"], "set")
})


test_that("datom_list carries the kind column in both of its empty returns", {
  # Two different early returns build the zero-row frame, and a caller binding
  # results together needs the same columns from each. The pattern-matched-
  # nothing path is the one an addition gets left out of.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(schema_version = 2L, artifacts = list())
    }
  )
  empty_manifest <- datom_list(mock_datom_conn(list()))
  expect_equal(nrow(empty_manifest), 0)
  expect_true("kind" %in% names(empty_manifest))

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(dm = list(kind = "table", current_version = "v1"))
      )
    }
  )
  no_match <- datom_list(mock_datom_conn(list()), pattern = "zzz_*")
  expect_equal(nrow(no_match), 0)
  expect_true("kind" %in% names(no_match))

  expect_equal(names(empty_manifest), names(no_match))
})


test_that("datom_list's empty result matches a populated one with include_versions too", {
  # The narrower case of the same defect: version_count is opt-in, and a caller
  # can ask for it and get an empty repo, so the zero-row frame has to carry it
  # whenever the same call would have carried it on a populated repo.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(
          dm = list(
            kind = "table", current_version = "v1", current_data_sha = "d1",
            last_updated = "2026-01-01", version_count = 3L
          )
        )
      )
    }
  )
  populated <- datom_list(mock_datom_conn(list()), include_versions = TRUE)
  empty <- datom_list(
    mock_datom_conn(list()), pattern = "zzz_*", include_versions = TRUE
  )

  expect_true("version_count" %in% names(populated))
  expect_equal(names(empty), names(populated))
  expect_equal(nrow(rbind(populated, empty)), 1)

  # And it stays absent when it was not asked for.
  expect_false("version_count" %in% names(
    datom_list(mock_datom_conn(list()), pattern = "zzz_*")
  ))
})


test_that("datom_list's empty result has the same columns as a populated one", {
  # Not cosmetic: rbind() of frames with different columns errors outright, so a
  # caller collecting results from several projects breaks as soon as one of them
  # has nothing in it.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(
          dm = list(
            kind = "table", current_version = "v1",
            current_data_sha = "d1", last_updated = "2026-01-01"
          )
        )
      )
    }
  )
  populated <- datom_list(mock_datom_conn(list()))
  empty <- datom_list(mock_datom_conn(list()), pattern = "zzz_*")

  expect_equal(names(empty), names(populated))
  expect_equal(nrow(rbind(populated, empty)), 1)
})


test_that("datom_status survives a malformed manifest entry", {
  # datom_status exists to describe a connection when the manifest cannot be
  # trusted, and the artifact count sits OUTSIDE the handler that gives it that
  # tolerance -- so an entry that is not a record would abort the whole
  # diagnostic rather than being skipped. A hand-edited manifest is exactly the
  # document most likely to reach it.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(dm = list(kind = "table"), oops = "not a record")
      )
    }
  )

  result <- datom_status(mock_datom_conn(list()))

  expect_true(result$tables$available)
  expect_equal(result$tables$count, 1)
})


test_that("datom_status counts tables only, not every artifact", {
  # The line it prints says "Tables", so a set must not be counted into it.
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      list(
        schema_version = 2L,
        artifacts = list(
          dm = list(kind = "table"),
          lb = list(kind = "table"),
          adam = list(kind = "set")
        )
      )
    }
  )

  result <- datom_status(mock_datom_conn(list()))

  expect_equal(result$tables$count, 2)
})
