# Tests for read/write infrastructure
# Phase 5: datom_read(), datom_write(), and supporting internals


# --- datom_read() --------------------------------------------------------------

test_that("reads current version end-to-end", {
  test_df <- data.frame(id = 1:5, val = letters[1:5])

  metadata <- list(data_sha = "c0ffee", nrow = 5L, ncol = 2L)
  history <- list(
    list(version = "meta_v1", data_sha = "c0ffee")
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      if (grepl("metadata.json$", s3_key)) metadata else history
    },
    .datom_storage_download = function(conn, s3_key, local_path) {
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  result <- datom_read(conn, "customers")

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 5)
  expect_equal(result$id, 1:5)
})

test_that("reads specific version end-to-end", {
  df_v1 <- data.frame(x = 1:3)
  df_v2 <- data.frame(x = 10:12)

  metadata <- list(data_sha = "bbb222")
  history <- list(
    list(version = "meta_v1", data_sha = "aaa111"),
    list(version = "meta_v2", data_sha = "bbb222")
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      if (grepl("metadata.json$", s3_key)) metadata else history
    },
    .datom_storage_download = function(conn, s3_key, local_path) {
      # Should request aaa111 since we asked for meta_v1
      if (grepl("aaa111", s3_key)) {
        arrow::write_parquet(df_v1, local_path)
      } else {
        arrow::write_parquet(df_v2, local_path)
      }
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  result <- datom_read(conn, "customers", version = "meta_v1")

  expect_equal(result$x, 1:3)
})

test_that("errors when conn is not datom_conn", {
  expect_error(datom_read(list(), "tbl"), "datom_conn")
  expect_error(datom_read("not_conn", "tbl"), "datom_conn")
})

test_that("validates table name", {
  conn <- mock_datom_conn(list())
  expect_error(datom_read(conn, ""), "must not be empty")
  expect_error(datom_read(conn, "bad name!"), class = "rlang_error")
})

test_that("errors when version not found", {
  metadata <- list(data_sha = "sha_current")
  history <- list(
    list(version = "meta_v1", data_sha = "sha_v1")
  )

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      if (grepl("metadata.json$", s3_key)) metadata else history
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_read(conn, "tbl", version = "nonexistent"), "not found")
})

test_that("propagates S3 errors from metadata read", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      cli::cli_abort("Failed to read JSON from S3.")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_read(conn, "customers"), "Failed to read JSON")
})

test_that("propagates S3 errors from parquet download", {
  metadata <- list(data_sha = "aaaa11")
  history <- list(list(version = "v1", data_sha = "aaaa11"))

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      if (grepl("metadata.json$", s3_key)) metadata else history
    },
    .datom_storage_download = function(conn, s3_key, local_path) {
      cli::cli_abort("Failed to download file from S3.")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(datom_read(conn, "tbl"), "Failed to download")
})


# --- .datom_read_metadata() ----------------------------------------------------

test_that("reads both metadata.json and version_history.json from S3", {
  metadata <- list(data_sha = "abc123", nrow = 10L, ncol = 3L)
  history <- list(
    list(version = "v1", data_sha = "abc123", timestamp = "2026-01-01")
  )

  call_keys <- character()
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      call_keys <<- c(call_keys, s3_key)
      if (grepl("metadata.json$", s3_key)) metadata else history
    }
  )

  conn <- mock_datom_conn(list())
  result <- .datom_read_metadata(conn, "customers")

  expect_type(result, "list")
  expect_named(result, c("current", "history"))
  expect_equal(result$current$data_sha, "abc123")
  expect_length(result$history, 1)

  # Verify correct S3 keys were used
  expect_equal(call_keys[1], "customers/.metadata/metadata.json")
  expect_equal(call_keys[2], "customers/.metadata/version_history.json")
})

test_that("validates table name", {
  conn <- mock_datom_conn(list())

  expect_error(.datom_read_metadata(conn, ""), "must not be empty")
  expect_error(.datom_read_metadata(conn, "bad name!"), class = "rlang_error")
})

test_that("propagates S3 errors", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      cli::cli_abort("Failed to read JSON from S3.")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(.datom_read_metadata(conn, "customers"), "Failed to read JSON")
})

test_that("refuses metadata declaring a newer schema, before reading history", {
  # datom_read() never touches the manifest, so this is the only schema check
  # on the data path. It fires before the history read: nothing is gained by
  # fetching a second document in a format this build cannot interpret.
  call_keys <- character()
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      call_keys <<- c(call_keys, s3_key)
      list(schema_version = 3L, data_sha = "abc123")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(
    .datom_read_metadata(conn, "customers"),
    class = "datom_schema_unsupported"
  )
  expect_equal(call_keys, "customers/.metadata/metadata.json")
})

test_that("tolerates metadata with no schema_version", {
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, s3_key) {
      if (grepl("metadata.json$", s3_key)) list(data_sha = "abc123") else list()
    }
  )

  conn <- mock_datom_conn(list())
  expect_equal(.datom_read_metadata(conn, "customers")$current$data_sha, "abc123")
})


# --- .datom_resolve_version() --------------------------------------------------

test_that("NULL version returns current data_sha", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list()
  )

  result <- .datom_resolve_version(metadata_list, version = NULL, name = "tbl")
  expect_equal(result$data_sha, "sha_current")
})

test_that("NULL version returns the current parquet_sha as object_sha", {
  metadata_list <- list(
    current = list(data_sha = "sha_current", parquet_sha = "pq_current"),
    history = list()
  )

  result <- .datom_resolve_version(metadata_list, version = NULL, name = "tbl")
  expect_equal(result$data_sha, "sha_current")
  expect_equal(result$object_sha, "pq_current")
})

test_that("NULL version object_sha is NULL for pre-cv1 metadata", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list()
  )

  result <- .datom_resolve_version(metadata_list, version = NULL, name = "tbl")
  expect_equal(result$data_sha, "sha_current")
  expect_null(result$object_sha)
})

test_that("errors when current metadata has no data_sha", {
  metadata_list <- list(
    current = list(nrow = 10),
    history = list()
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = NULL, name = "tbl"),
    "data_sha"
  )
})

test_that("errors when current data_sha is empty string", {
  metadata_list <- list(
    current = list(data_sha = ""),
    history = list()
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = NULL, name = "tbl"),
    "data_sha"
  )
})

test_that("resolves specific version from history", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "meta_sha_v1", data_sha = "sha_v1"),
      list(version = "meta_sha_v2", data_sha = "sha_v2")
    )
  )

  result <- .datom_resolve_version(metadata_list, version = "meta_sha_v1", name = "tbl")
  expect_equal(result$data_sha, "sha_v1")
})

test_that("resolves the matched history entry's parquet_sha as object_sha", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2", parquet_sha = "pq_v2"),
    history = list(
      list(version = "meta_sha_v1", data_sha = "sha_v1", parquet_sha = "pq_v1"),
      list(version = "meta_sha_v2", data_sha = "sha_v2", parquet_sha = "pq_v2")
    )
  )

  result <- .datom_resolve_version(metadata_list, version = "meta_sha_v1", name = "tbl")
  expect_equal(result$data_sha, "sha_v1")
  expect_equal(result$object_sha, "pq_v1")
})

test_that("history entry without parquet_sha resolves object_sha NULL", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "meta_sha_v1", data_sha = "sha_v1")
    )
  )

  result <- .datom_resolve_version(metadata_list, version = "meta_sha_v1", name = "tbl")
  expect_equal(result$data_sha, "sha_v1")
  expect_null(result$object_sha)
})

test_that("resolves latest version from history", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "meta_sha_v1", data_sha = "sha_v1"),
      list(version = "meta_sha_v2", data_sha = "sha_v2")
    )
  )

  result <- .datom_resolve_version(metadata_list, version = "meta_sha_v2", name = "tbl")
  expect_equal(result$data_sha, "sha_v2")
})

test_that("errors when version not found in history", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list(
      list(version = "meta_sha_v1", data_sha = "sha_v1")
    )
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "nonexistent", name = "tbl"),
    "not found",
    class = "datom_version_not_found", inherit = FALSE
  )
})

test_that("errors when history is empty and version requested", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list()
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "some_sha", name = "tbl"),
    "No version history"
  )
})

test_that("errors when version is empty string", {
  metadata_list <- list(
    current = list(data_sha = "x"),
    history = list()
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "", name = "tbl"),
    "non-empty"
  )
})

test_that("errors when version is non-character", {
  metadata_list <- list(
    current = list(data_sha = "x"),
    history = list()
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = 123, name = "tbl"),
    "non-empty string"
  )
})

test_that("errors when resolved data_sha is NULL in history entry", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list(
      list(version = "v1")
      # no data_sha field
    )
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "v1", name = "tbl"),
    "data_sha"
  )
})

test_that("errors when resolved data_sha is empty in history entry", {
  metadata_list <- list(
    current = list(data_sha = "sha_current"),
    history = list(
      list(version = "v1", data_sha = "")
    )
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "v1", name = "tbl"),
    "data_sha"
  )
})

test_that("handles multiple versions with same data_sha", {
  metadata_list <- list(
    current = list(data_sha = "sha_shared"),
    history = list(
      list(version = "meta_v1", data_sha = "sha_shared"),
      list(version = "meta_v2", data_sha = "sha_shared")
    )
  )

  # Both should resolve to same data_sha
  expect_equal(
    .datom_resolve_version(metadata_list, version = "meta_v1", name = "tbl")$data_sha,
    "sha_shared"
  )
  expect_equal(
    .datom_resolve_version(metadata_list, version = "meta_v2", name = "tbl")$data_sha,
    "sha_shared"
  )
})

test_that("resolves unique prefix (short hash)", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "abc123def456", data_sha = "sha_v1"),
      list(version = "xyz789ghi012", data_sha = "sha_v2")
    )
  )

  # Short prefix that uniquely matches first entry

  expect_equal(
    .datom_resolve_version(metadata_list, version = "abc1", name = "tbl")$data_sha,
    "sha_v1"
  )
  # Short prefix that uniquely matches second entry
  expect_equal(
    .datom_resolve_version(metadata_list, version = "xyz", name = "tbl")$data_sha,
    "sha_v2"
  )
})

test_that("exact full hash still works with prefix matching", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "abc123def456", data_sha = "sha_v1"),
      list(version = "xyz789ghi012", data_sha = "sha_v2")
    )
  )

  expect_equal(
    .datom_resolve_version(metadata_list, version = "abc123def456", name = "tbl")$data_sha,
    "sha_v1"
  )
})

test_that("errors on ambiguous prefix", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "abc123def456", data_sha = "sha_v1"),
      list(version = "abc123ghi789", data_sha = "sha_v2")
    )
  )

  expect_error(
    .datom_resolve_version(metadata_list, version = "abc123", name = "tbl"),
    "ambiguous",
    class = "datom_version_ambiguous", inherit = FALSE
  )
})

test_that("ambiguous prefix resolved by using longer prefix", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "abc123def456", data_sha = "sha_v1"),
      list(version = "abc123ghi789", data_sha = "sha_v2")
    )
  )

  # "abc123d" uniquely matches the first entry
  expect_equal(
    .datom_resolve_version(metadata_list, version = "abc123d", name = "tbl")$data_sha,
    "sha_v1"
  )
  # "abc123g" uniquely matches the second entry
  expect_equal(
    .datom_resolve_version(metadata_list, version = "abc123g", name = "tbl")$data_sha,
    "sha_v2"
  )
})

test_that("single-character prefix works if unique", {
  metadata_list <- list(
    current = list(data_sha = "sha_v2"),
    history = list(
      list(version = "abc123", data_sha = "sha_v1"),
      list(version = "xyz789", data_sha = "sha_v2")
    )
  )

  expect_equal(
    .datom_resolve_version(metadata_list, version = "a", name = "tbl")$data_sha,
    "sha_v1"
  )
})


# --- .datom_read_parquet() -----------------------------------------------------

test_that("downloads parquet from S3 and reads as data frame", {
  # Create a real parquet file to serve as mock download
  test_df <- data.frame(id = 1:3, name = c("a", "b", "c"))

  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      # Verify correct key construction
      expect_equal(s3_key, "customers/abc123.parquet")
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  result <- .datom_read_parquet(conn, "customers", "abc123")

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 3)
  expect_equal(ncol(result), 2)
  expect_equal(result$id, 1:3)
  expect_equal(result$name, c("a", "b", "c"))
})

test_that("validates table name", {
  conn <- mock_datom_conn(list())
  expect_error(.datom_read_parquet(conn, "", "sha"), "must not be empty")
})

test_that("validates data_sha is non-empty string", {
  conn <- mock_datom_conn(list())

  expect_error(.datom_read_parquet(conn, "tbl", ""), "non-empty")
  expect_error(.datom_read_parquet(conn, "tbl", NULL), "non-empty")
  expect_error(.datom_read_parquet(conn, "tbl", 123), "non-empty")
})

test_that("propagates S3 download errors", {
  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      cli::cli_abort("Failed to download file from S3.")
    }
  )

  conn <- mock_datom_conn(list())
  expect_error(.datom_read_parquet(conn, "customers", "abc123"), "Failed to download")
})

test_that("constructs correct S3 key for nested table names", {
  test_df <- data.frame(x = 1)

  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      captured_key <<- s3_key
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  .datom_read_parquet(conn, "ADSL", "abcdef123456")

  expect_equal(captured_key, "ADSL/abcdef123456.parquet")
})

test_that(".datom_read_parquet rejects a path-traversal data_sha (#74 G)", {
  conn <- mock_datom_conn(list())
  expect_error(.datom_read_parquet(conn, "tbl", "../../etc/passwd"), "hex")
  expect_error(.datom_read_parquet(conn, "tbl", "not-hex-zzz"), "hex")
  expect_error(.datom_read_parquet(conn, "tbl", "abc"), "hex")
})

test_that("read-time integrity: matching parquet_sha reads successfully", {
  test_df <- data.frame(id = 1:3, name = c("a", "b", "c"))

  # Serialize the fixture once so we know its exact stored-object SHA.
  ref <- tempfile(fileext = ".parquet")
  on.exit(unlink(ref), add = TRUE)
  arrow::write_parquet(test_df, ref)
  expected_sha <- digest::digest(file = ref, algo = "sha256")

  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  result <- .datom_read_parquet(conn, "customers", "abc123", parquet_sha = expected_sha)

  expect_s3_class(result, "data.frame")
  expect_equal(nrow(result), 3)
  expect_equal(result$id, 1:3)
})

test_that("read-time integrity: mismatched parquet_sha aborts before parsing", {
  # The stored object is deliberately NOT valid parquet. The integrity check
  # runs on the raw downloaded bytes, so a mismatch must abort with the tamper
  # message BEFORE arrow::read_parquet() is ever reached; if the check were
  # skipped, arrow would instead fail parsing these bytes with a different
  # error and the "integrity check" match below would not hold.
  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      writeBin(charToRaw("not a parquet file"), local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  # 64-char hex that cannot match the real stored-object SHA.
  wrong_sha <- paste(rep("0", 64L), collapse = "")

  expect_error(
    .datom_read_parquet(conn, "customers", "abc123", parquet_sha = wrong_sha),
    "integrity check",
    class = "datom_parquet_integrity_failure", inherit = FALSE
  )
})

test_that("read-time integrity: tamper abort names table, key, and both hashes", {
  test_df <- data.frame(id = 1:3)

  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())
  wrong_sha <- paste(rep("a", 64L), collapse = "")

  err <- tryCatch(
    .datom_read_parquet(conn, "customers", "abc123", parquet_sha = wrong_sha),
    error = function(e) e
  )
  msg <- cli::ansi_strip(paste(conditionMessage(err), collapse = "\n"))

  expect_match(msg, "customers")
  expect_match(msg, "customers/abc123.parquet")
  expect_match(msg, wrong_sha)
  expect_match(msg, "corrupted or tampered")
})

test_that("read-time integrity: absent/empty parquet_sha skips the check (pre-cv1)", {
  test_df <- data.frame(id = 1:3, name = c("a", "b", "c"))

  local_mocked_bindings(
    .datom_storage_download = function(conn, s3_key, local_path) {
      arrow::write_parquet(test_df, local_path)
      invisible(TRUE)
    }
  )

  conn <- mock_datom_conn(list())

  # NULL (default), explicit NULL, and empty string all skip verification.
  expect_s3_class(.datom_read_parquet(conn, "customers", "abc123"), "data.frame")
  expect_s3_class(
    .datom_read_parquet(conn, "customers", "abc123", parquet_sha = NULL),
    "data.frame"
  )
  expect_s3_class(
    .datom_read_parquet(conn, "customers", "abc123", parquet_sha = ""),
    "data.frame"
  )
})


# --- .datom_build_metadata() ---------------------------------------------------

test_that("builds metadata with auto-computed fields", {
  df <- data.frame(id = 1:3, name = c("a", "b", "c"))
  result <- .datom_build_metadata(df, data_sha = "abc123")

  expect_equal(result$data_sha, "abc123")
  expect_equal(result$nrow, 3)
  expect_equal(result$ncol, 2)
  expect_equal(result$colnames, c("id", "name"))
  expect_true(nzchar(result$created_at))
  expect_true(nzchar(result$datom_version))
})

test_that("hash_algo is always present and datom-cv1", {
  df <- data.frame(x = 1)
  expect_identical(.datom_build_metadata(df, "sha")$hash_algo, "datom-cv1")
  expect_identical(
    .datom_build_metadata(df, "sha", table_type = "imported")$hash_algo,
    "datom-cv1"
  )
})

test_that("a table's metadata declares kind = table", {
  df <- data.frame(x = 1)
  expect_identical(.datom_build_metadata(df, "sha")$kind, "table")
  expect_identical(
    .datom_build_metadata(df, "sha", table_type = "imported")$kind,
    "table"
  )
})

test_that("kind participates in metadata_sha, so a table and a set cannot share a version", {
  # The reason `kind` is in the identity list rather than beside `schema_version`
  # on the excluded one. Without this, two artifacts of different kinds whose
  # remaining hashed fields agreed would mint the same version, and
  # `datom_read(version =)` would have two artifacts answering to one identity.
  df <- data.frame(x = 1)

  as_table <- .datom_build_metadata(df, "sha")
  as_set <- as_table
  as_set$kind <- "set"

  expect_false(
    identical(.datom_compute_metadata_sha(as_table),
              .datom_compute_metadata_sha(as_set))
  )
})

test_that("parquet_sha is declared (present but NULL) for datom_write() to populate", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")
  expect_true("parquet_sha" %in% names(result))
  expect_null(result$parquet_sha)
})

test_that("original_file_sha is included only when non-NULL", {
  df <- data.frame(x = 1)
  # derived path: omitted entirely, not present-with-NULL
  derived <- .datom_build_metadata(df, "sha")
  expect_false("original_file_sha" %in% names(derived))
  # imported path: present with the supplied value
  imported <- .datom_build_metadata(
    df, "sha", table_type = "imported", original_file_sha = "f00dfeed"
  )
  expect_equal(imported$original_file_sha, "f00dfeed")
})

test_that("the table builder writes no per-column hashes and takes no argument for them", {
  # Retired: a per-column digest lets anyone holding metadata confirm a guess
  # about one column's values. Both halves asserted, so a builder that quietly
  # regained the argument, or the field, fails here.
  df <- data.frame(x = 1)
  bare <- .datom_build_metadata(df, "sha")
  expect_false("column_hashes" %in% names(bare))
  expect_false("column_hashes" %in% names(formals(.datom_build_metadata)))
})

test_that("includes custom metadata", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha", custom = list(desc = "test", tags = list("a")))

  expect_equal(result$custom$desc, "test")
  expect_equal(result$custom$tags, list("a"))
})

test_that("errors when custom is not a named list", {
  df <- data.frame(x = 1)
  expect_error(.datom_build_metadata(df, "sha", custom = "not_list"), "metadata")
  expect_error(.datom_build_metadata(df, "sha", custom = list(1, 2)), "metadata")
})

test_that("metadata with no custom has no custom field", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")

  expect_null(result$custom)
})

test_that("defaults to derived table_type", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")

  expect_equal(result$table_type, "derived")
})

test_that("accepts imported table_type", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha", table_type = "imported")

  expect_equal(result$table_type, "imported")
})

test_that("rejects invalid table_type", {
  df <- data.frame(x = 1)
  expect_error(
    .datom_build_metadata(df, "sha", table_type = "unknown"),
    "table_type"
  )
})

test_that("includes size_bytes when provided", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha", size_bytes = 1024)

  expect_equal(result$size_bytes, 1024)
})

test_that("size_bytes defaults to NULL", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")

  expect_null(result$size_bytes)
})

test_that("includes parents when provided", {
  df <- data.frame(x = 1)
  parents <- list(
    list(source = "proj_a", table = "tbl1", version = "sha_abc"),
    list(source = "proj_b", table = "tbl2", version = "sha_def")
  )
  result <- .datom_build_metadata(df, "sha", parents = parents)

  expect_length(result$parents, 2)
  expect_equal(result$parents[[1]]$source, "proj_a")
  expect_equal(result$parents[[2]]$table, "tbl2")
})

test_that("parents defaults to NULL", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")

  expect_null(result$parents)
})

# --- .datom_build_metadata() -- source_lineage ---------------------------------

test_that("includes source_lineage when provided", {
  df <- data.frame(x = 1)
  sl <- list(list(project = "raw-proj", table = "dm", version_sha = "data_sha_abc"))
  result <- .datom_build_metadata(df, "sha", source_lineage = sl)

  expect_length(result$source_lineage, 1)
  expect_equal(result$source_lineage[[1]]$project, "raw-proj")
  expect_equal(result$source_lineage[[1]]$table, "dm")
  expect_equal(result$source_lineage[[1]]$version_sha, "data_sha_abc")
})

test_that("source_lineage defaults to NULL", {
  df <- data.frame(x = 1)
  result <- .datom_build_metadata(df, "sha")
  expect_null(result$source_lineage)
})

test_that("source_lineage participates in metadata_sha", {
  df <- data.frame(x = 1)

  meta_no_sl <- .datom_build_metadata(df, "sha")
  meta_with_sl <- .datom_build_metadata(df, "sha",
    source_lineage = list(list(project = "p", table = "t", version_sha = "v"))
  )
  meta_with_sl$created_at <- meta_no_sl$created_at

  sha_no <- .datom_compute_metadata_sha(meta_no_sl)
  sha_with <- .datom_compute_metadata_sha(meta_with_sl)

  expect_false(sha_no == sha_with)
})

test_that("source_lineage sha stable across JSON round-trip", {
  df <- data.frame(x = 1)
  sl <- list(list(project = "p", table = "t", version_sha = "v1"))
  meta <- .datom_build_metadata(df, "sha", source_lineage = sl)
  sha1 <- .datom_compute_metadata_sha(meta)

  # Simulate JSON round-trip (as happens when reading back from storage)
  meta_rt <- jsonlite::fromJSON(jsonlite::toJSON(meta, auto_unbox = TRUE), simplifyVector = FALSE)
  sha2 <- .datom_compute_metadata_sha(meta_rt)

  expect_equal(sha1, sha2)
})

# --- .datom_validate_source_lineage() ------------------------------------------

test_that("NULL is valid", {
  expect_invisible(.datom_validate_source_lineage(NULL))
})

test_that("empty list is valid", {
  expect_invisible(.datom_validate_source_lineage(list()))
})

test_that("valid entries pass", {
  sl <- list(
    list(project = "p1", table = "t1", version_sha = "v1"),
    list(project = "p2", table = "t2", version_sha = "v2", extra_field = "ok")
  )
  expect_invisible(.datom_validate_source_lineage(sl))
})

test_that("named list (not a list of entries) is rejected", {
  expect_error(
    .datom_validate_source_lineage(list(project = "p", table = "t", version_sha = "v")),
    "list of entry lists"
  )
})

test_that("non-list entry is rejected", {
  expect_error(
    .datom_validate_source_lineage(list("not_a_list")),
    "Entry 1"
  )
})

test_that("missing required field is rejected", {
  sl <- list(list(project = "p", table = "t"))  # missing version_sha
  expect_error(.datom_validate_source_lineage(sl), "version_sha")
})

test_that("empty string field is rejected", {
  sl <- list(list(project = "p", table = "t", version_sha = ""))
  expect_error(.datom_validate_source_lineage(sl), "non-empty")
})

test_that("non-string field is rejected", {
  sl <- list(list(project = "p", table = "t", version_sha = 123))
  expect_error(.datom_validate_source_lineage(sl), "non-empty string")
})

test_that("table_type and parents participate in metadata_sha", {
  df <- data.frame(x = 1)

  meta_derived <- .datom_build_metadata(df, "sha", table_type = "derived")
  meta_imported <- .datom_build_metadata(df, "sha", table_type = "imported")

  # Force identical timestamps so only table_type differs
  meta_imported$created_at <- meta_derived$created_at

  sha_derived <- .datom_compute_metadata_sha(meta_derived)
  sha_imported <- .datom_compute_metadata_sha(meta_imported)

  expect_false(sha_derived == sha_imported)
})

test_that("size_bytes does NOT participate in metadata_sha (volatile: arrow byte drift)", {
  df <- data.frame(x = 1)

  meta_null <- .datom_build_metadata(df, "sha")
  meta_1k <- .datom_build_metadata(df, "sha", size_bytes = 1024)

  meta_1k$created_at <- meta_null$created_at

  sha_null <- .datom_compute_metadata_sha(meta_null)
  sha_1k <- .datom_compute_metadata_sha(meta_1k)

  # size_bytes is the parquet file size, which drifts with the arrow version
  # for identical logical content -- excluding it keeps arrow upgrades from
  # minting spurious versions (same rationale as parquet_sha).
  expect_identical(sha_null, sha_1k)
})


# --- .datom_build_set_metadata() -----------------------------------------------

# A minimal, valid set payload: one member, no tags. Nothing writes a set yet, so
# every assertion in this block is about the builder's output.
set_payload_fixture <- function(name = "dm", tags = NULL) {
  payload <- list(members = list(list(
    id = list(project = "STUDY_001", name = name, kind = "table",
              version = strrep("a", 64L))
  )))
  if (!is.null(tags)) payload$tags <- tags
  payload
}

test_that("a set's metadata carries exactly the documented fields", {
  meta <- .datom_build_set_metadata(set_payload_fixture(),
                                    project = "STUDY_001")

  # setequal, not a list of absence checks: the point is that a field ADDED to
  # this builder fails here, which an absence-by-absence test would not catch.
  #
  # Named, not counted. This assertion read "the seven documented fields" until
  # `project` made it eight, and the count was written down in six places.
  expect_setequal(
    names(meta),
    c("kind", "schema_version", "data_sha", "hash_algo", "version_algo",
      "document_sha", "project", "created_at", "datom_version")
  )
})

test_that("a set's metadata omits project when the writer did not supply one", {
  # The one spelling that must not appear on disk is a declared-but-empty field:
  # `jsonlite` writes a NULL element as `{}`, so an unpopulated project name would
  # be an empty object where a citable name belongs. Omitted instead.
  meta <- .datom_build_set_metadata(set_payload_fixture())

  expect_false("project" %in% names(meta))
})

test_that("a project name that cannot be cited is refused by both builders", {
  df <- data.frame(id = 1:2)

  expect_error(.datom_build_metadata(df, "sha", project = ""), "project")
  expect_error(.datom_build_metadata(df, "sha", project = NA_character_),
               "project")
  expect_error(.datom_build_metadata(df, "sha", project = c("a", "b")),
               "project")
  expect_error(
    .datom_build_set_metadata(set_payload_fixture(), project = ""),
    "project"
  )
})

test_that("a set's metadata omits every table-shaped and lineage field", {
  # The collapse is the requirement, and `parents` / `source_lineage` are an
  # invariant of their own: a set expresses membership, and membership is not
  # lineage. Omitted, never present-with-NULL, so a reader cannot mistake an
  # empty declaration for a made one.
  meta <- .datom_build_set_metadata(set_payload_fixture())

  absent <- c("parents", "source_lineage", "table_type", "nrow", "ncol",
              "colnames", "column_hashes", "parquet_sha", "size_bytes",
              "custom")

  expect_identical(intersect(absent, names(meta)), character(0))
})

test_that("a set's data_sha is the sv1 hash and its hash_algo says so", {
  # Both values are the ones a copy from the table builder gets wrong, and a
  # wrong `hash_algo` is the quiet half: the digest would be a real sv1 hash
  # while the document claimed the table regime, and no hash comparison anywhere
  # would disagree.
  payload <- set_payload_fixture()
  meta <- .datom_build_set_metadata(payload)

  expect_identical(meta$hash_algo, "datom-sv1")
  expect_identical(meta$data_sha, .datom_canonical_set_hash(payload))
  expect_match(meta$data_sha, "^[0-9a-f]{64}$")
})

test_that("a set's data_sha follows its payload", {
  a <- .datom_build_set_metadata(set_payload_fixture(name = "dm"))
  b <- .datom_build_set_metadata(set_payload_fixture(name = "ae"))
  tagged <- .datom_build_set_metadata(
    set_payload_fixture(tags = list(description = "baseline"))
  )

  expect_false(identical(a$data_sha, b$data_sha))
  expect_false(identical(a$data_sha, tagged$data_sha))
})

test_that("document_sha is declared, and carried when supplied", {
  # Mirrors how the table builder declares `parquet_sha`: the byte hash is not
  # knowable until the payload has been serialized, so it is declared here and
  # populated by the write path. Declared rather than conditionally assigned so
  # the key is in the document either way.
  bare <- .datom_build_set_metadata(set_payload_fixture())
  expect_true("document_sha" %in% names(bare))
  expect_null(bare$document_sha)

  given <- .datom_build_set_metadata(set_payload_fixture(),
                                     document_sha = strrep("d", 64L))
  expect_identical(given$document_sha, strrep("d", 64L))
})

test_that("document_sha does not participate in a set's metadata_sha", {
  # It is a fact about stored bytes, not about content. In identity, a
  # pretty-printer change in the JSON writer would mint a new version of every
  # set whose members had not moved -- the same failure the excluded list exists
  # to prevent for `parquet_sha`.
  bare <- .datom_build_set_metadata(set_payload_fixture())
  given <- bare
  given$document_sha <- strrep("d", 64L)

  expect_identical(.datom_compute_metadata_sha(bare),
                   .datom_compute_metadata_sha(given))
})

test_that("a set's metadata declares kind = set and the current schema version", {
  meta <- .datom_build_set_metadata(set_payload_fixture())

  expect_identical(meta$kind, "set")
  expect_identical(meta$schema_version, .datom_supported_schema)
  expect_true(nzchar(meta$created_at))
  expect_true(nzchar(meta$datom_version))
})


# --- .datom_write_metadata_local() — original_file_sha -------------------------

test_that("original_file_sha stored in version_history entry", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    result <- .datom_write_metadata_local(
      conn, "tbl", metadata, meta_sha,
      original_file_sha = "file_sha_abc"
    )

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_equal(history[[1]]$original_file_sha, "file_sha_abc")
  })
})

test_that("original_file_sha is null in version_history for derived tables", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    result <- .datom_write_metadata_local(conn, "tbl", metadata, meta_sha)

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_null(history[[1]]$original_file_sha)
  })
})

test_that("version_history skips duplicate entry when latest version matches", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    # First write — creates version_history with 1 entry
    .datom_write_metadata_local(conn, "tbl", metadata, meta_sha, message = "v1")

    # Second write with same metadata_sha — should NOT append duplicate
    .datom_write_metadata_local(conn, "tbl", metadata, meta_sha, message = "v1 again")

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_length(history, 1L)
    expect_equal(history[[1]]$version, meta_sha)
  })
})

test_that("parquet_sha is persisted in the version_history entry", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(
      data_sha = "sha1", parquet_sha = "pq_abc",
      nrow = 5L, created_at = "2026-01-01T00:00:00Z"
    )
    meta_sha <- .datom_compute_metadata_sha(metadata)

    .datom_write_metadata_local(conn, "tbl", metadata, meta_sha)

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_equal(history[[1]]$parquet_sha, "pq_abc")
  })
})

test_that("parquet_sha absent from version_history entry for pre-cv1 metadata", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    .datom_write_metadata_local(conn, "tbl", metadata, meta_sha)

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_null(history[[1]]$parquet_sha)
  })
})

test_that("document_sha is persisted in the version_history entry", {
  # The set counterpart of the parquet_sha pair above, and the reason it is here
  # before anything computes one: every version of a set then carries the hash of
  # the bytes it pinned, so a set read can treat an absent `document_sha` as an
  # error rather than reproducing the skip-on-absent grace that pre-cv1 tables
  # need. Retro-fitting it later would create exactly the legacy population that
  # grace exists for.
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- .datom_build_set_metadata(
      set_payload_fixture(),
      document_sha = strrep("d", 64L)
    )
    meta_sha <- .datom_compute_metadata_sha(metadata)

    .datom_write_metadata_local(conn, "st", metadata, meta_sha)

    history <- jsonlite::read_json("st/version_history.json")
    expect_identical(history[[1]]$document_sha, strrep("d", 64L))
  })
})

test_that("document_sha absent from a table's version_history entry", {
  # Added only when non-NULL, so a table's entries keep the shape they have
  # today. A present-but-null key would show up as a field every reader has to
  # tolerate, for a hash a table never has.
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- .datom_build_metadata(data.frame(x = 1), "sha1")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    .datom_write_metadata_local(conn, "tbl", metadata, meta_sha)

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_null(history[[1]]$document_sha)
  })
})

test_that("Feature: datom-cv1, Property 17: full-history dedup (non-latest match)", {
  # Validates Requirements 12.1, 12.2, 12.3, 12.4: a new entry whose version
  # (metadata_sha) matches ANY existing history entry -- not just the latest --
  # must not grow the history, while metadata.json (the current pointer) is
  # still written. This is the S4 regression fix.
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    meta_a <- list(data_sha = "sha_a", nrow = 1L, created_at = "2026-01-01T00:00:00Z")
    meta_b <- list(data_sha = "sha_b", nrow = 2L, created_at = "2026-01-02T00:00:00Z")
    sha_a <- .datom_compute_metadata_sha(meta_a)
    sha_b <- .datom_compute_metadata_sha(meta_b)

    # Build a two-entry history: A (older) then B (latest).
    .datom_write_metadata_local(conn, "tbl", meta_a, sha_a, message = "A")
    .datom_write_metadata_local(conn, "tbl", meta_b, sha_b, message = "B")

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_length(history, 2L)
    expect_equal(history[[1]]$version, sha_b) # newest-first

    # Re-write A: its version matches the OLDER (non-latest) entry -> no append.
    .datom_write_metadata_local(conn, "tbl", meta_a, sha_a, message = "A again")

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_length(history, 2L)
    versions <- vapply(history, function(e) e$version, character(1))
    expect_setequal(versions, c(sha_a, sha_b))
    expect_equal(anyDuplicated(versions), 0L)

    # The current pointer (metadata.json) is still written -- now carries A.
    current <- jsonlite::read_json("tbl/metadata.json")
    expect_equal(current$data_sha, "sha_a")
  })
})


# --- datom_write() — Phase 8 enriched params -----------------------------------

test_that("datom_write records lean parents and derived source_lineage", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    # Resolved parent records as produced by datom_parent(): each carries
    # source, table, version, data_sha, and source_lineage.
    parents <- list(
      list(
        source = "proj_a", table = "tbl1", version = "sha_abc",
        data_sha = "data_sha_abc",
        source_lineage = list(list(
          project = "proj_a", table = "tbl1", version_sha = "data_sha_abc"
        ))
      ),
      list(
        source = "proj_b", table = "tbl2", version = "sha_def",
        data_sha = "data_sha_def",
        source_lineage = list(list(
          project = "proj_b", table = "tbl2", version_sha = "data_sha_def"
        ))
      )
    )

    datom_write(
      conn, data = data.frame(x = 1), name = "derived_tbl",
      parents = parents, .table_type = "derived"
    )

    expect_equal(captured_meta$table_type, "derived")
    expect_length(captured_meta$parents, 2)

    # parents[] are lean: exactly source, table, version, data_sha and
    # never carry a nested source_lineage.
    for (p in captured_meta$parents) {
      expect_setequal(names(p), c("source", "table", "version", "data_sha"))
      expect_null(p$source_lineage)
    }
    expect_equal(captured_meta$parents[[1]]$source, "proj_a")
    expect_equal(captured_meta$parents[[1]]$data_sha, "data_sha_abc")
    expect_equal(captured_meta$parents[[2]]$table, "tbl2")

    # Top-level source_lineage equals the union of the parents' lineages.
    expected_sl <- datom_lineage_union(
      lapply(parents, function(p) p$source_lineage)
    )
    expect_equal(captured_meta$source_lineage, expected_sl)
    expect_length(captured_meta$source_lineage, 2)
  })
})

test_that("datom_write rejects raw parents lacking data_sha", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- tempdir()

  # Raw list without a resolved data_sha (i.e. not a datom_parent() record).
  parents <- list(list(source = "p", table = "t", version = "v"))
  expect_error(
    datom_write(conn, data = data.frame(x = 1), name = "tbl",
                parents = parents),
    "datom_parent"
  )
})

test_that("datom_write refuses a missing or non-finite value in custom metadata, changing nothing", {
  # None of them reads back from the JSON file as written, and NA and
  # NA_character_ (saved as null) also change the version id the document hashes
  # to, so lookups of that version by id fail (review of 5bdb7da).
  fx <- local_interrupt_project()
  suppressMessages(datom_write(fx$conn, data = data.frame(id = 1:3), name = "dm"))
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))

  refused <- list(
    list(metadata = list(note = NA), at = "metadata$note"),
    list(metadata = list(note = NA_character_), at = "metadata$note"),
    list(metadata = list(n = NA_integer_), at = "metadata$n"),
    list(metadata = list(x = NA_real_), at = "metadata$x"),
    list(metadata = list(x = NaN), at = "metadata$x"),
    list(metadata = list(x = Inf), at = "metadata$x"),
    list(metadata = list(x = -Inf), at = "metadata$x"),
    list(metadata = list(x = c(1, NA)), at = "metadata$x"),
    list(metadata = list(tags = c("a", NA)), at = "metadata$tags"),
    list(metadata = list(a = list(b = list(c = NA))), at = "metadata$a$b$c"),
    list(metadata = list(a = list(1, NA)), at = "metadata$a[[2]]")
  )
  for (case in refused) {
    err <- expect_error(
      datom_write(fx$conn, data = data.frame(id = 1:5), name = "dm",
                  metadata = case$metadata),
      class = "datom_custom_value_unstorable", label = case$at
    )
    expect_match(cli::ansi_strip(conditionMessage(err)), case$at, fixed = TRUE,
                 label = case$at)
  }
  expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)),
    before
  )

  # What is accepted keeps its version id through the trip to disk, so the
  # version the history names is the one lookups find.
  suppressMessages(datom_write(
    fx$conn, data = data.frame(id = 1:5), name = "dm",
    metadata = list(note = "fine", n = 2L, ok = TRUE, x = c(1.5, 2), a = list(b = "c"))
  ))
  version <- datom_history(fx$conn, "dm", short_hash = FALSE)$version[[1L]]
  expect_no_error(suppressMessages(datom_member(fx$conn, "dm", version)))
})

test_that("datom_write does not read parent snapshots (no enrichment)", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      # Any parent-snapshot read during write would abort -- proves the
      # old enrichment path is gone.
      .datom_storage_read_json = function(conn, s3_key) {
        cli::cli_abort("no parent snapshot reads allowed during write")
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    parents <- list(list(
      source = "proj_a", table = "tbl1", version = "sha_abc",
      data_sha = "data_sha_abc",
      source_lineage = list(list(
        project = "proj_a", table = "tbl1", version_sha = "data_sha_abc"
      ))
    ))

    expect_no_error(
      datom_write(
        conn, data = data.frame(x = 1), name = "derived_tbl",
        parents = parents
      )
    )
    expect_equal(captured_meta$parents[[1]]$data_sha, "data_sha_abc")
  })
})

test_that("datom_write computes size_bytes from parquet", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1:100), name = "tbl")

    expect_true(is.numeric(captured_meta$size_bytes))
    expect_true(captured_meta$size_bytes > 0)
  })
})

test_that("datom_write passes original_file_sha to version_history", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(
      conn, data = data.frame(x = 1), name = "imported_tbl",
      .table_type = "imported", .original_file_sha = "file_sha_xyz"
    )

    history <- jsonlite::read_json("imported_tbl/version_history.json")
    expect_equal(history[[1]]$original_file_sha, "file_sha_xyz")
  })
})

test_that("datom_write defaults: derived type, no parents, no original_file_sha", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "plain_tbl")

    expect_equal(captured_meta$table_type, "derived")
    expect_null(captured_meta$parents)

    history <- jsonlite::read_json("plain_tbl/version_history.json")
    expect_null(history[[1]]$original_file_sha)
  })
})

# --- datom_write() -- source_lineage -------------------------------------------

test_that("datom_write validates parent source_lineage structure", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- tempdir()

  # Resolved parent (has data_sha) but a malformed nested source_lineage.
  parents <- list(list(
    source = "p", table = "t", version = "v", data_sha = "d",
    source_lineage = list(list(project = "p", table = "t"))  # no version_sha
  ))
  expect_error(
    datom_write(conn, data = data.frame(x = 1), name = "tbl",
                parents = parents),
    "version_sha"
  )
})

test_that("datom_write records .source_lineage on the imported path", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    # Imported self-entry path (as datom_sync passes it): no parents.
    sl <- list(list(
      project = "test-project", table = "raw_dm", version_sha = "data_sha_abc"
    ))
    datom_write(conn, data = data.frame(x = 1), name = "raw_dm",
                .source_lineage = sl, .table_type = "imported")

    expect_null(captured_meta$parents)
    expect_length(captured_meta$source_lineage, 1)
    expect_equal(captured_meta$source_lineage[[1]]$project, "test-project")
    expect_equal(captured_meta$source_lineage[[1]]$table, "raw_dm")
    expect_equal(captured_meta$source_lineage[[1]]$version_sha, "data_sha_abc")
  })
})

test_that("datom_write allows NULL source_lineage when parents is also NULL", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    captured_meta <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        if (grepl("metadata.json$", sk)) captured_meta <<- d
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    # No parents, no source_lineage -- this is the rare direct datom_write() without parents
    datom_write(conn, data = data.frame(x = 1), name = "plain_tbl")
    expect_null(captured_meta$source_lineage)
  })
})

test_that("datom_write updates manifest.json locally", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    jsonlite::write_json(
      list(
        schema_version = 2L, artifacts = list(),
        summary = list(total_tables = 0L)
      ),
      ".datom/manifest.json", auto_unbox = TRUE
    )

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1:5), name = "my_tbl")

    m <- jsonlite::read_json(".datom/manifest.json")
    expect_true("my_tbl" %in% names(m$artifacts))
    expect_equal(m$summary$total_tables, 1)
    expect_false(is.null(m$artifacts$my_tbl$current_version))
    expect_false(is.null(m$artifacts$my_tbl$current_data_sha))
  })
})

test_that("datom_write includes manifest.json in git commit", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    jsonlite::write_json(
      list(
        schema_version = 2L, artifacts = list(),
        summary = list(total_tables = 0L)
      ),
      ".datom/manifest.json", auto_unbox = TRUE
    )

    committed_files <- NULL
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_commit = function(path, files, message) {
        committed_files <<- files
        "fake_sha"
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "tbl")

    expect_true(".datom/manifest.json" %in% committed_files)
  })
})

test_that("datom_write pushes manifest.json to S3", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    jsonlite::write_json(
      list(
        schema_version = 2L, artifacts = list(),
        summary = list(total_tables = 0L)
      ),
      ".datom/manifest.json", auto_unbox = TRUE
    )

    s3_keys <- character()
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) {
        s3_keys <<- c(s3_keys, sk)
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "tbl")

    expect_true(".metadata/manifest.json" %in% s3_keys)
  })
})

test_that("datom_write stores sync fields in manifest when provided", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    jsonlite::write_json(
      list(
        schema_version = 2L, artifacts = list(),
        summary = list(total_tables = 0L)
      ),
      ".datom/manifest.json", auto_unbox = TRUE
    )

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(
      conn, data = data.frame(x = 1), name = "synced_tbl",
      .table_type = "imported",
      .original_file_sha = "file_sha_123",
      .original_format = "csv"
    )

    m <- jsonlite::read_json(".datom/manifest.json")
    expect_equal(m$artifacts$synced_tbl$original_file_sha, "file_sha_123")
    expect_equal(m$artifacts$synced_tbl$original_format, "csv")
  })
})

test_that("datom_write omits sync fields in manifest for derived tables", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    jsonlite::write_json(
      list(
        schema_version = 2L, artifacts = list(),
        summary = list(total_tables = 0L)
      ),
      ".datom/manifest.json", auto_unbox = TRUE
    )

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "derived_tbl")

    m <- jsonlite::read_json(".datom/manifest.json")
    expect_null(m$artifacts$derived_tbl$original_file_sha)
    expect_null(m$artifacts$derived_tbl$original_format)
  })
})

test_that("datom_write skips manifest update when no changes detected", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create(".datom")
    empty_manifest <- list(
      schema_version = 2L, artifacts = list(),
      summary = list(total_tables = 0L)
    )
    jsonlite::write_json(empty_manifest, ".datom/manifest.json", auto_unbox = TRUE)
    # Committed, as a repo's manifest always is: an uncommitted one is an
    # unfinished write, which heal would put back.
    git2r::add(repo, ".datom/manifest.json")
    git2r::commit(repo, "manifest")

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "none", current = NULL),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "unchanged_tbl")

    m <- jsonlite::read_json(".datom/manifest.json")
    expect_equal(length(m$artifacts), 0)
  })
})


# --- .datom_has_changes() ------------------------------------------------------

test_that("returns 'full' when table is new (no metadata in S3)", {
  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) FALSE
  )

  conn <- mock_datom_conn(list())
  result <- .datom_has_changes(conn, "new_table", "sha1", "meta_sha1")

  expect_equal(result$change_type, "full")
  expect_null(result$current)
})

test_that("returns 'none' when metadata_sha matches", {
  current_meta <- list(data_sha = "sha1", nrow = 10L, ncol = 3L)
  current_meta_sha <- .datom_compute_metadata_sha(current_meta)

  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) TRUE,
    .datom_storage_read_json = function(conn, s3_key) current_meta
  )

  conn <- mock_datom_conn(list())
  result <- .datom_has_changes(conn, "tbl", "sha1", current_meta_sha)

  expect_equal(result$change_type, "none")
  expect_equal(result$current, current_meta)
})

test_that("returns 'metadata_only' when data same but metadata different", {
  current_meta <- list(data_sha = "sha1", nrow = 10L, ncol = 3L)

  # New metadata has different nrow but same data_sha
  new_meta <- list(data_sha = "sha1", nrow = 20L, ncol = 3L)
  new_meta_sha <- .datom_compute_metadata_sha(new_meta)

  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) TRUE,
    .datom_storage_read_json = function(conn, s3_key) current_meta
  )

  conn <- mock_datom_conn(list())
  result <- .datom_has_changes(conn, "tbl", "sha1", new_meta_sha)

  expect_equal(result$change_type, "metadata_only")
  expect_equal(result$current, current_meta)
})

test_that("returns 'full' when data changed", {
  current_meta <- list(data_sha = "sha_old", nrow = 10L, ncol = 3L)

  new_meta <- list(data_sha = "sha_new", nrow = 10L, ncol = 3L)
  new_meta_sha <- .datom_compute_metadata_sha(new_meta)

  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) TRUE,
    .datom_storage_read_json = function(conn, s3_key) current_meta
  )

  conn <- mock_datom_conn(list())
  result <- .datom_has_changes(conn, "tbl", "sha_new", new_meta_sha)

  expect_equal(result$change_type, "full")
  expect_equal(result$current, current_meta)
})

test_that("checks correct S3 key for metadata", {
  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) {
      captured_key <<- s3_key
      FALSE
    }
  )

  conn <- mock_datom_conn(list())
  .datom_has_changes(conn, "customers", "sha1", "meta_sha1")

  expect_equal(captured_key, "customers/.metadata/metadata.json")
})


# --- .datom_lookup_history_parquet_sha() --------------------------------------

test_that("history parquet_sha lookup returns NULL when no history file exists", {
  conn <- mock_datom_conn(list())
  conn$path <- withr::local_tempdir()
  expect_null(.datom_lookup_history_parquet_sha(conn, "tbl", "sha_a"))
})

test_that("history parquet_sha lookup returns NULL when no entry matches the data_sha", {
  conn <- mock_datom_conn(list())
  conn$path <- withr::local_tempdir()
  fs::dir_create(fs::path(conn$path, "tbl"))
  jsonlite::write_json(
    list(list(version = "v1", data_sha = "sha_other", parquet_sha = "pq1")),
    fs::path(conn$path, "tbl", "version_history.json"),
    auto_unbox = TRUE
  )
  expect_null(.datom_lookup_history_parquet_sha(conn, "tbl", "sha_a"))
})

test_that("history parquet_sha lookup returns NULL when the match carries no parquet_sha", {
  # The dormant / pre-cv1 state: entries carry data_sha but no parquet_sha.
  conn <- mock_datom_conn(list())
  conn$path <- withr::local_tempdir()
  fs::dir_create(fs::path(conn$path, "tbl"))
  jsonlite::write_json(
    list(list(version = "v1", data_sha = "sha_a")),
    fs::path(conn$path, "tbl", "version_history.json"),
    auto_unbox = TRUE
  )
  expect_null(.datom_lookup_history_parquet_sha(conn, "tbl", "sha_a"))
})

test_that("history parquet_sha lookup returns the most recent matching parquet_sha", {
  # History is newest-first; the first match carrying a parquet_sha wins.
  conn <- mock_datom_conn(list())
  conn$path <- withr::local_tempdir()
  fs::dir_create(fs::path(conn$path, "tbl"))
  jsonlite::write_json(
    list(
      list(version = "v3", data_sha = "sha_b", parquet_sha = "pq_b"),
      list(version = "v2", data_sha = "sha_a", parquet_sha = "pq_a2"),
      list(version = "v1", data_sha = "sha_a", parquet_sha = "pq_a1")
    ),
    fs::path(conn$path, "tbl", "version_history.json"),
    auto_unbox = TRUE
  )
  expect_equal(.datom_lookup_history_parquet_sha(conn, "tbl", "sha_a"), "pq_a2")
})


# --- .datom_resolve_parquet_sha() ---------------------------------------------

# The resolver stores the data file itself (only if absent), so each case is
# checked for what it records AND for whether it called the upload.
resolver_tmp_parquet <- function(env = parent.frame()) {
  tmp <- withr::local_tempfile(fileext = ".parquet", .local_envir = env)
  arrow::write_parquet(data.frame(x = 1:3), tmp)
  tmp
}

test_that("resolve parquet_sha: metadata_only carries current parquet_sha, no upload", {
  upload <- mock_upload_absent()
  local_mocked_bindings(.datom_storage_upload_absent = upload$fn)
  current <- list(data_sha = "sha_a", parquet_sha = "pq_current")
  res <- .datom_resolve_parquet_sha(
    mock_datom_conn(list()), "tbl", "sha_a", resolver_tmp_parquet(),
    "metadata_only", current
  )
  expect_equal(res$parquet_sha, "pq_current")
  expect_identical(res$outcome, "carried")
  expect_length(upload$keys(), 0L)
})

test_that("resolve parquet_sha: metadata_only on a pre-cv1 table carries NULL, no upload", {
  upload <- mock_upload_absent()
  local_mocked_bindings(.datom_storage_upload_absent = upload$fn)
  current <- list(data_sha = "sha_a")  # no parquet_sha recorded
  res <- .datom_resolve_parquet_sha(
    mock_datom_conn(list()), "tbl", "sha_a", resolver_tmp_parquet(),
    "metadata_only", current
  )
  expect_null(res$parquet_sha)
  expect_identical(res$outcome, "carried")
  expect_length(upload$keys(), 0L)
})

test_that("resolve parquet_sha: full with nothing recorded or stored uploads the new bytes and records their hash", {
  upload <- mock_upload_absent("uploaded")
  local_mocked_bindings(
    .datom_lookup_history_parquet_sha = function(conn, name, data_sha) NULL,
    .datom_storage_upload_absent = upload$fn
  )
  tmp <- resolver_tmp_parquet()
  data_sha <- strrep("a", 64L)
  res <- .datom_resolve_parquet_sha(
    mock_datom_conn(list()), "tbl", data_sha, tmp, "full", NULL
  )
  expect_equal(res$parquet_sha, digest::digest(file = tmp, algo = "sha256"))
  expect_identical(res$outcome, "uploaded")
  expect_identical(upload$keys(), .datom_artifact_payload_key("tbl", data_sha, "table"))
  # One hash per write: the upload is given the hash recorded, not left to
  # hash the file again.
  expect_identical(upload$shas(), res$parquet_sha)
})

test_that("resolve parquet_sha: full reverting to a recorded data_sha reuses its sha, no upload", {
  # Revert-to-older: a prior version pinned this data_sha's parquet_sha, so we
  # reuse it and do not even attempt an upload.
  upload <- mock_upload_absent()
  local_mocked_bindings(
    .datom_lookup_history_parquet_sha = function(conn, name, data_sha) "pq_reused",
    .datom_storage_upload_absent = upload$fn
  )
  res <- .datom_resolve_parquet_sha(
    mock_datom_conn(list()), "tbl", "sha_a", resolver_tmp_parquet(), "full", NULL
  )
  expect_equal(res$parquet_sha, "pq_reused")
  expect_identical(res$outcome, "history")
  expect_length(upload$keys(), 0L)
})

test_that("resolve parquet_sha: full with the file already stored records the stored file's hash, not the fresh one", {
  # An earlier broken run, or a colleague, stored this content first -- maybe in
  # different bytes. Recording the fresh bytes' hash would make every read of
  # this version fail its integrity check.
  upload <- mock_upload_absent("exists")
  local_mocked_bindings(
    .datom_lookup_history_parquet_sha = function(conn, name, data_sha) NULL,
    .datom_storage_upload_absent = upload$fn,
    .datom_storage_object_sha256 = function(conn, key) "pq_stored"
  )
  tmp <- resolver_tmp_parquet()
  res <- .datom_resolve_parquet_sha(
    mock_datom_conn(list()), "tbl", strrep("a", 64L), tmp, "full", NULL
  )
  expect_equal(res$parquet_sha, "pq_stored")
  expect_false(identical(res$parquet_sha, digest::digest(file = tmp, algo = "sha256")))
  expect_identical(res$outcome, "exists")
  expect_length(upload$keys(), 1L)
})

test_that("full datom_write records parquet_sha and hash_algo, and no per-column hashes, in metadata.json", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(id = 1:3, v = letters[1:3]), name = "t")

    meta <- jsonlite::read_json("t/metadata.json", simplifyVector = FALSE)
    expect_equal(meta$hash_algo, "datom-cv1")
    expect_match(meta$parquet_sha, "^[0-9a-f]{64}$")
    # Asserted on the file as written, not the in-memory object: this is what
    # a metadata-only reader sees.
    expect_false("column_hashes" %in% names(meta))
  })
})

test_that("a written table's metadata.json records the repo's project name", {
  # Asserted on the FILE, because the field set is what matters: a value present
  # in the in-memory object but serialised as `{}` would satisfy a check on the
  # builder's return value and still be unciteable on disk.
  #
  # The name is the repo's own declaration, not a label. A write requires a clone,
  # and a connection built from one reads `project_name` out of
  # `.datom/project.yaml` -- which is why recording it here is a fix rather than
  # copying an unverified string into a second place.
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    conn$project_name <- "STUDY_001"

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(id = 1:3, v = letters[1:3]), name = "t")

    meta <- jsonlite::read_json("t/metadata.json", simplifyVector = FALSE)
    expect_identical(meta$project, "STUDY_001")

    # A real string on disk, not an empty object standing in for a NULL.
    txt <- paste(readLines("t/metadata.json", warn = FALSE), collapse = "\n")
    expect_match(txt, "\"project\"")
    expect_false(grepl("\"project\": {}", txt, fixed = TRUE))
  })
})

test_that("full datom_write persists all columns of a wide frame, in order, untruncated", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    wide <- data.frame(
      c1 = 1:3,
      c2 = c(1.5, 2.5, 3.5),
      c3 = c(TRUE, FALSE, TRUE),
      c4 = letters[1:3],
      c5 = factor(c("x", "y", "x")),
      c6 = as.Date(c("2026-01-01", "2026-06-15", "2026-12-31")),
      stringsAsFactors = FALSE
    )
    datom_write(conn, data = wide, name = "w")

    meta <- jsonlite::read_json("w/metadata.json", simplifyVector = FALSE)
    # every column is described, none dropped, in table order
    expect_equal(meta$ncol, ncol(wide))
    expect_identical(unlist(meta$colnames), names(wide))
    # and nothing per-column beyond the name leaves the data
    expect_false("column_hashes" %in% names(meta))
  })
})


# --- .datom_write_metadata() ---------------------------------------------------

test_that("writes metadata.json and version_history.json to git repo", {
  withr::with_tempdir({
    # Set up a minimal git repo for git author
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test User", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(
      data_sha = "sha1",
      nrow = 5L,
      ncol = 2L,
      colnames = c("id", "val"),
      created_at = "2026-01-01T00:00:00Z",
      datom_version = "0.0.1"
    )
    meta_sha <- .datom_compute_metadata_sha(metadata)

    # Mock S3 writes — just capture calls
    s3_keys <- character()
    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) {
        s3_keys <<- c(s3_keys, s3_key)
        invisible(TRUE)
      }
    )

    result <- .datom_write_metadata(conn, "customers", metadata, meta_sha, message = "Add data")

    # Git files written
    expect_true(fs::file_exists("customers/metadata.json"))
    expect_true(fs::file_exists("customers/version_history.json"))

    # metadata.json content
    written_meta <- jsonlite::read_json("customers/metadata.json")
    expect_equal(written_meta$data_sha, "sha1")
    expect_equal(written_meta$nrow, 5L)

    # version_history.json content
    history <- jsonlite::read_json("customers/version_history.json")
    expect_length(history, 1)
    expect_equal(history[[1]]$version, meta_sha)
    expect_equal(history[[1]]$data_sha, "sha1")
    expect_equal(history[[1]]$commit_message, "Add data")
    expect_equal(history[[1]]$author$name, "Test User")
    expect_equal(history[[1]]$author$email, "test@test.com")
  })
})

test_that("appends to existing version_history.json", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    # Pre-populate history
    fs::dir_create("tbl")
    existing_history <- list(
      list(version = "old_sha", data_sha = "old_data", timestamp = "2025-12-01")
    )
    jsonlite::write_json(existing_history, "tbl/version_history.json",
                         auto_unbox = TRUE, pretty = TRUE)

    metadata <- list(data_sha = "new_data", nrow = 10L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE)
    )

    .datom_write_metadata(conn, "tbl", metadata, meta_sha)

    history <- jsonlite::read_json("tbl/version_history.json")
    expect_length(history, 2)
    # New entry is prepended (most recent first)
    expect_equal(history[[1]]$version, meta_sha)
    expect_equal(history[[2]]$version, "old_sha")
  })
})

test_that("writes versioned metadata snapshot to S3", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    s3_keys <- character()
    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) {
        s3_keys <<- c(s3_keys, s3_key)
        invisible(TRUE)
      }
    )

    result <- .datom_write_metadata(conn, "tbl", metadata, meta_sha)

    # Should write 3 S3 keys: metadata.json, version_history.json, {meta_sha}.json
    expect_length(s3_keys, 3)
    expect_true(any(grepl("metadata.json$", s3_keys)))
    expect_true(any(grepl("version_history.json$", s3_keys)))
    expect_true(any(grepl(paste0(meta_sha, ".json$"), s3_keys)))
  })
})

test_that("uses default commit message when none provided", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE)
    )

    .datom_write_metadata(conn, "my_table", metadata, meta_sha)

    history <- jsonlite::read_json("my_table/version_history.json")
    expect_equal(history[[1]]$commit_message, "Update my_table")
  })
})

test_that("returns metadata_sha and paths", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")

    conn <- mock_datom_conn(list())
    conn$path <- getwd()

    metadata <- list(data_sha = "sha1", nrow = 5L, created_at = "2026-01-01T00:00:00Z")
    meta_sha <- .datom_compute_metadata_sha(metadata)

    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE)
    )

    result <- .datom_write_metadata(conn, "tbl", metadata, meta_sha)

    expect_equal(result$metadata_sha, meta_sha)
    expect_length(result$git_paths, 2)
    expect_length(result$s3_keys, 3)
  })
})


# --- datom_write() -------------------------------------------------------------

test_that("rejects non-datom_conn", {
  expect_error(datom_write(list(), data = data.frame(x = 1), name = "t"), "datom_conn")
})

test_that("rejects non-data-frame data", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- "/tmp"
  expect_error(datom_write(conn, data = "nope", name = "t"), "data frame")
})

test_that("validates table name", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- "/tmp"
  expect_error(datom_write(conn, data = data.frame(x = 1), name = ""), "must not be empty")
})

test_that("rejects reader role", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "reader"
  conn$path <- "/tmp"
  expect_error(
    datom_write(conn, data = data.frame(x = 1), name = "t"),
    "developer"
  )
})

test_that("rejects conn without path", {
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- NULL
  expect_error(
    datom_write(conn, data = data.frame(x = 1), name = "t"),
    "local git repo"
  )
})

test_that("NULL data + NULL name delegates to data-only metadata sync", {
  conn <- mock_datom_conn(list())
  local_mocked_bindings(
    .datom_sync_data_metadata = function(conn) "sync_data_metadata_called"
  )
  result <- datom_write(conn, data = NULL, name = NULL)
  expect_equal(result, "sync_data_metadata_called")
})

test_that("NULL data + name delegates to .datom_sync_metadata", {
  conn <- mock_datom_conn(list())
  local_mocked_bindings(
    .datom_sync_metadata = function(conn, name) paste0("sync_meta_", name)
  )
  result <- datom_write(conn, data = NULL, name = "tbl")
  expect_equal(result, "sync_meta_tbl")
})

test_that("skips write when no changes detected", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- "/tmp/fakerepo"

  # No repo at that path: heal and the pull are stubbed, as git is elsewhere here.
  local_mocked_bindings(
    .datom_has_changes = function(conn, name, new_data_sha, new_metadata_sha) list(change_type = "none", current = NULL),
    .datom_heal = function(...) invisible(NULL),
    .datom_pull_before_write = function(...) invisible(FALSE),
    .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
  )

  df <- data.frame(x = 1:3)
  result <- datom_write(conn, data = df, name = "unchanged_tbl")

  expect_equal(result$action, "none")
  expect_equal(result$name, "unchanged_tbl")
})

test_that("performs full write: parquet + metadata + git", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    # Need an initial commit for push to work
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    upload <- mock_upload_absent()
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, new_data_sha, new_metadata_sha) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = upload$fn,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    df <- data.frame(id = 1:5, val = letters[1:5])
    result <- datom_write(conn, data = df, name = "sales", message = "Add sales")
    uploaded_keys <- upload$keys()

    # Returns correct structure
    expect_equal(result$name, "sales")
    expect_equal(result$action, "full")
    expect_true(nzchar(result$data_sha))
    expect_true(nzchar(result$metadata_sha))
    expect_true(nzchar(result$commit_sha))

    # Parquet uploaded to S3
    expect_length(uploaded_keys, 1)
    expect_match(uploaded_keys, "\\.parquet$")
    expect_match(uploaded_keys, "^sales/")

    # Metadata files written to git
    expect_true(fs::file_exists("sales/metadata.json"))
    expect_true(fs::file_exists("sales/version_history.json"))

    # Git commit was made
    log <- git2r::commits(repo)
    expect_equal(log[[1]]$message, "Add sales")
  })
})

test_that("metadata-only write skips parquet upload", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    upload <- mock_upload_absent()
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, new_data_sha, new_metadata_sha) list(change_type = "metadata_only", current = NULL),
      .datom_storage_upload_absent = upload$fn,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    df <- data.frame(x = 1)
    result <- datom_write(conn, data = df, name = "tbl")

    expect_equal(result$action, "metadata_only")
    # No parquet upload
    expect_length(upload$keys(), 0)

    # But metadata was written + committed
    expect_true(fs::file_exists("tbl/metadata.json"))
    log <- git2r::commits(repo)
    expect_equal(log[[1]]$message, "Update tbl")
  })
})

test_that("uses default commit message when none provided", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1), name = "my_table")

    log <- git2r::commits(repo)
    expect_equal(log[[1]]$message, "Update my_table")
  })
})

test_that("data_sha is deterministic for same data", {
  local_on_publish_branch()  # a plain folder: no branch to check
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- "/tmp/fakerepo"

  shas <- character()
  local_mocked_bindings(
    .datom_has_changes = function(conn, name, new_data_sha, new_metadata_sha) {
      shas <<- c(shas, new_data_sha)
      list(change_type = "none", current = NULL)
    },
    .datom_heal = function(...) invisible(NULL),
    .datom_pull_before_write = function(...) invisible(FALSE),
    .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
  )

  df <- data.frame(x = 1:10, y = letters[1:10])
  datom_write(conn, data = df, name = "t1")
  datom_write(conn, data = df, name = "t2")

  expect_equal(shas[1], shas[2])
})


# --- .datom_sync_metadata() ---------------------------------------------------

test_that("validates table name", {
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- "/tmp"
  expect_error(.datom_sync_metadata(conn, ""), "must not be empty")
})

test_that("rejects reader role", {
  conn <- mock_datom_conn(list())
  conn$role <- "reader"
  conn$path <- "/tmp"
  expect_error(.datom_sync_metadata(conn, "tbl"), "developer")
})

test_that("rejects conn without path", {
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- NULL
  expect_error(.datom_sync_metadata(conn, "tbl"), "local git repo")
})

test_that("errors when metadata.json missing from local repo", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    # Not a git repo: heal and the route's pull are stubbed, as the push is in
    # the tests below, so the missing file is what is reported.
    local_mocked_bindings(
      .datom_heal = function(...) invisible(NULL),
      .datom_pull_before_write = function(...) invisible(FALSE)
    )

    expect_error(.datom_sync_metadata(conn, "ghost"), "No metadata found")
  })
})

test_that("skips sync when no changes detected", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    # Create local metadata
    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "none", current = NULL),
      .datom_heal = function(...) invisible(NULL),
      .datom_pull_before_write = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    result <- .datom_sync_metadata(conn, "tbl")

    expect_equal(result$action, "none")
    expect_equal(result$name, "tbl")
  })
})

test_that("syncs metadata.json to S3 on change", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)

    s3_keys <- character()
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "metadata_only", current = NULL),
      .datom_git_pull = function(...) invisible(TRUE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE)),
      .datom_storage_write_json = function(conn, s3_key, data) {
        s3_keys <<- c(s3_keys, s3_key)
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE)
    )

    result <- .datom_sync_metadata(conn, "tbl")

    expect_equal(result$action, "published")
    expect_true(any(grepl("metadata.json$", s3_keys)))
  })
})

test_that("syncs version_history.json to S3 when present", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)
    history <- list(list(version = "v1", data_sha = "sha1"))
    jsonlite::write_json(history, "tbl/version_history.json", auto_unbox = TRUE)

    s3_keys <- character()
    local_mocked_bindings(
      # The store in this fixture is EMPTY, and saying so is what keeps it
      # quiet: reading an absent stored history fails exactly like reading a
      # corrupt one, and the uploader reports lost commit links on the second.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_has_changes = function(conn, name, d, m) list(change_type = "full", current = NULL),
      .datom_git_pull = function(...) invisible(TRUE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE)),
      .datom_storage_write_json = function(conn, s3_key, data) {
        s3_keys <<- c(s3_keys, s3_key)
        invisible(TRUE)
      },
      .datom_git_push = function(...) invisible(FALSE)
    )

    result <- .datom_sync_metadata(conn, "tbl")

    # The one publish path: the snapshot, the history, then metadata.json.
    expect_equal(result$action, "published")
    expect_identical(s3_keys, c(
      .datom_artifact_snapshot_key("tbl", result$metadata_sha),
      .datom_artifact_meta_key("tbl", "version_history"),
      .datom_artifact_meta_key("tbl", "metadata")
    ))
  })
})

test_that("makes no commit", {
  # The route publishes what is committed and rewrites nothing, so it has
  # nothing to commit. (The push of a commit the remote lacks, before any
  # publish, is heal's: test-heal-publish.R.)
  withr::with_tempdir({
    repo <- git2r::init(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)
    git2r::add(repo, "tbl/metadata.json")
    git2r::commit(repo, "Write tbl")
    head_before <- git2r::commits(repo)[[1]]$sha

    events <- character()
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "metadata_only", current = NULL),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE)),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_storage_write_json = function(conn, s3_key, data) {
        events <<- c(events, "upload")
        invisible(TRUE)
      },
      .datom_git_commit = function(...) stop("the route must not commit")
    )

    expect_identical(.datom_sync_metadata(conn, "tbl")$action, "published")

    expect_identical(git2r::commits(repo)[[1]]$sha, head_before)
    expect_true("upload" %in% events)
  })
})

test_that(".datom_sync_metadata forwards conn$github_pat to pull and push (#74 A)", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Test", user.email = "test@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")

    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    conn$github_pat <- "ghp_testtoken123"

    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)

    pull_pat <- "unset"
    push_pat <- "unset"
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "metadata_only", current = NULL),
      .datom_git_pull = function(path, pat = NULL, ...) {
        pull_pat <<- pat
        invisible(TRUE)
      },
      # An empty store: no stored manifest, so heal's publish has nothing to
      # compare with; with no upstream it pushes, which is the call checked.
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) invisible(TRUE),
      .datom_git_push = function(path, pat = NULL, ...) {
        push_pat <<- pat
        invisible(FALSE)
      }
    )

    .datom_sync_metadata(conn, "tbl")

    expect_equal(pull_pat, "ghp_testtoken123")
    expect_equal(push_pat, "ghp_testtoken123")
  })
})

test_that("a failed push publishes nothing", {
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()

    fs::dir_create("tbl")
    meta <- list(data_sha = "sha1", nrow = 5L, ncol = 2L)
    jsonlite::write_json(meta, "tbl/metadata.json", auto_unbox = TRUE)

    s3_called <- FALSE
    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) list(change_type = "metadata_only", current = NULL),
      .datom_heal = function(...) invisible(NULL),
      .datom_pull_before_write = function(...) invisible(FALSE),
      .datom_git_ahead = function(path) 1L,
      .datom_storage_exists = function(conn, key) FALSE,
      .datom_storage_write_json = function(conn, s3_key, data) {
        s3_called <<- TRUE
        invisible(TRUE)
      },
      .datom_git_push = function(...) stop("push refused")
    )

    # Git failure aborts the operation (heal's push, before any publish) and
    # storage is never touched.
    expect_error(.datom_sync_metadata(conn, "tbl"), "push refused")
    expect_false(s3_called)
  })
})


# --- writing into a repo whose manifest is in an older shape --------------------

test_that("datom_write converts an old-shape manifest and keeps counting the tables that were already there (AC31)", {
  # The failing shape this guards against is not an error: an entry added under
  # the current key while the old key sits untouched leaves the repo reporting
  # one table when it holds two, in a file that is now half in each format.
  fixture <- fs::path_abs(testthat::test_path("fixtures", "manifest-v1.json"))

  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    fs::dir_create(".datom")
    fs::file_copy(fixture, ".datom/manifest.json")
    # Committed, as a repo's manifest always is: an uncommitted one is an
    # unfinished write, which heal would put back.
    git2r::add(repo, ".datom/manifest.json")
    git2r::commit(repo, "v1 manifest")

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) {
        list(change_type = "full", current = NULL)
      },
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1:5), name = "lb")

    m <- jsonlite::read_json(".datom/manifest.json")
    expect_null(m$tables)
    expect_equal(m$schema_version, 2L)
    expect_setequal(names(m$artifacts), c("dm", "lb"))
    expect_equal(m$artifacts$dm$kind, "table")
    expect_equal(m$artifacts$lb$kind, "table")
    # The pre-existing table is still counted, not replaced by the new one.
    expect_equal(m$summary$total_tables, 2)
    expect_equal(m$summary$total_sets, 0)
  })
})


test_that("datom_write stamps the format on the metadata document it writes", {
  withr::with_tempdir({
    repo <- git2r::init(".")
    test_record_publish_branch(".")
    git2r::config(repo, user.name = "Writer", user.email = "w@test.com")
    writeLines("init", "README.md")
    git2r::add(repo, "README.md")
    git2r::commit(repo, "init")
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    fs::dir_create(".datom")
    jsonlite::write_json(
      list(schema_version = 2L, artifacts = list(), summary = list()),
      ".datom/manifest.json", auto_unbox = TRUE
    )
    git2r::add(repo, ".datom/manifest.json")
    git2r::commit(repo, "manifest")

    local_mocked_bindings(
      .datom_has_changes = function(conn, name, d, m) {
        list(change_type = "full", current = NULL)
      },
      .datom_storage_upload_absent = mock_upload_absent()$fn,
      .datom_storage_write_json = function(conn, sk, d) invisible(TRUE),
      .datom_git_push = function(...) invisible(FALSE),
      .datom_git_pull = function(...) invisible(FALSE),
      .datom_heal_publish = function(...) invisible(list(published = character(), pushed = FALSE))
    )

    datom_write(conn, data = data.frame(x = 1:5), name = "dm")

    meta <- jsonlite::read_json("dm/metadata.json")
    expect_equal(meta$schema_version, 2L)
  })
})


test_that("stamping the format does not turn an unchanged table into a new version", {
  # Every metadata document datom writes now declares its format. A document
  # stored before that must still compare equal, or the first write after
  # upgrading would mint a version for every table while its content stood
  # still.
  df <- data.frame(x = 1:5, y = c("a", "b", "c", "d", "e"),
                   stringsAsFactors = FALSE)
  hashed <- .datom_canonical_hash(df)

  stored <- .datom_build_metadata(df, hashed$data_sha, size_bytes = 128)
  stored$schema_version <- NULL
  stored$parquet_sha <- "deadbeef"

  fresh <- .datom_build_metadata(df, hashed$data_sha, size_bytes = 128)
  expect_equal(fresh$schema_version, 2L)

  local_mocked_bindings(
    .datom_storage_exists = function(conn, s3_key) TRUE,
    .datom_storage_read_json = function(conn, s3_key) stored
  )

  chg <- .datom_has_changes(
    mock_datom_conn(list()), "dm",
    hashed$data_sha, .datom_compute_metadata_sha(fresh)
  )

  expect_equal(chg$change_type, "none")
})


# --- the write-side schema door -------------------------------------------------

# A clone whose manifest declares a format this build does not know. Every write
# route has to stop at the door: an older build writing into a newer repo
# produces a file that is well-formed for a shape nobody agreed on, and no
# reader-side check can catch it, because the older build is the one writing.
.setup_too_new_clone <- function(env = parent.frame()) {
  local_on_publish_branch(env = env)  # a plain folder: no branch to check
  fs::dir_create(".datom")
  jsonlite::write_json(
    list(schema_version = 99L, artifacts = list()),
    ".datom/manifest.json", auto_unbox = TRUE
  )
  conn <- mock_datom_conn(list())
  conn$role <- "developer"
  conn$path <- getwd()
  conn
}

test_that("datom_write refuses a too-new repo on the table-write route", {
  withr::with_tempdir({
    conn <- .setup_too_new_clone()
    err <- expect_error(
      datom_write(conn, data = data.frame(x = 1), name = "dm"),
      class = "datom_schema_unsupported"
    )
    # The verb matters: this build can read the file, it just must not write it.
    expect_match(conditionMessage(err), "cannot write")
    # Nothing was written on the way to the refusal.
    expect_false(fs::dir_exists("dm"))
  })
})

test_that("datom_write refuses a too-new repo on the metadata-only route", {
  withr::with_tempdir({
    conn <- .setup_too_new_clone()
    err <- expect_error(
      datom_write(conn, name = "dm"),
      class = "datom_schema_unsupported"
    )
    expect_match(conditionMessage(err), "cannot write")
  })
})

test_that("datom_write refuses a too-new repo on the mirror-everything route", {
  # The route that never reaches the manifest-writing step: it copies the whole
  # local manifest to storage, so a check placed after the routing decision
  # would miss it entirely.
  withr::with_tempdir({
    conn <- .setup_too_new_clone()
    wrote <- 0L
    local_mocked_bindings(
      .datom_storage_write_json = function(conn, sk, d) {
        wrote <<- wrote + 1L
        invisible(TRUE)
      }
    )
    err <- expect_error(
      datom_write(conn),
      class = "datom_schema_unsupported"
    )
    expect_match(conditionMessage(err), "cannot write")
    expect_equal(wrote, 0L)
  })
})

test_that("the write door passes a repo with no manifest and one with no clone", {
  local_on_publish_branch()  # a plain folder: no branch to check
  # A brand-new repo has nothing to disagree with, and a reader-role connection
  # has no clone to inspect -- it fails a few lines later with a clearer message
  # about needing the developer role, and that message should stand.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    expect_silent(.datom_check_write_entry(conn, "dm"))
  })

  reader <- mock_datom_conn(list())
  expect_silent(.datom_check_write_entry(reader, "dm"))
  err <- expect_error(datom_write(reader, data = data.frame(x = 1), name = "dm"))
  expect_match(conditionMessage(err), "developer")
})

test_that("the write door leaves an unparseable manifest to the parser", {
  local_on_publish_branch()  # a plain folder: no branch to check
  # A corrupt file is not a schema disagreement, and reporting it as one would
  # send the user to upgrade datom over a truncated write.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    fs::dir_create(".datom")
    writeLines('{"artifacts": {', ".datom/manifest.json")

    expect_silent(.datom_check_write_entry(conn, "dm"))
  })
})
