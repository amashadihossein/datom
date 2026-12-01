# Tests for S3 path construction and parsing utilities
# Phase 1, Chunk 2

# --- .datom_build_storage_key() -----------------------------------------------------

test_that("build key with prefix and table data file", {
  key <- .datom_build_storage_key("proj", "customers", "abc123.parquet")
  expect_equal(key, "proj/datom/customers/abc123.parquet")
})

test_that("build key with prefix and table metadata", {
  key <- .datom_build_storage_key("proj", "customers", ".metadata", "metadata.json")
  expect_equal(key, "proj/datom/customers/.metadata/metadata.json")
})

test_that("build key with prefix and versioned metadata", {
  key <- .datom_build_storage_key("proj", "customers", ".metadata", "xyz789.json")
  expect_equal(key, "proj/datom/customers/.metadata/xyz789.json")
})

test_that("build key with prefix and repo-level metadata", {
  key <- .datom_build_storage_key("proj", ".metadata", "dispatch.json")
  expect_equal(key, "proj/datom/.metadata/dispatch.json")
})

test_that("build key without prefix", {
  key <- .datom_build_storage_key(NULL, "customers", "abc123.parquet")
  expect_equal(key, "datom/customers/abc123.parquet")
})

test_that("build key with multi-level prefix", {
  key <- .datom_build_storage_key("org/project-alpha", "orders", "def456.parquet")
  expect_equal(key, "org/project-alpha/datom/orders/def456.parquet")
})

test_that("build key strips leading/trailing slashes from segments", {
  key <- .datom_build_storage_key("/proj/", "/customers/", "/abc123.parquet/")
  expect_equal(key, "proj/datom/customers/abc123.parquet")
})

test_that("build key errors with no segments", {
  expect_error(.datom_build_storage_key("proj"), "At least one path segment")
  expect_error(.datom_build_storage_key(NULL), "At least one path segment")
})


# --- .datom_parse_s3_uri() -----------------------------------------------------

test_that("parse URI with bucket and prefix", {
  result <- .datom_parse_s3_uri("s3://my-bucket/data/proj")
  expect_equal(result$bucket, "my-bucket")
  expect_equal(result$prefix, "data/proj")
})

test_that("parse URI with bucket only", {
  result <- .datom_parse_s3_uri("s3://my-bucket")
  expect_equal(result$bucket, "my-bucket")
  expect_null(result$prefix)
})

test_that("parse URI with single-level prefix", {
  result <- .datom_parse_s3_uri("s3://my-bucket/data")
  expect_equal(result$bucket, "my-bucket")
  expect_equal(result$prefix, "data")
})

test_that("parse URI strips trailing slashes", {
  result <- .datom_parse_s3_uri("s3://my-bucket/data/proj/")
  expect_equal(result$bucket, "my-bucket")
  expect_equal(result$prefix, "data/proj")
})

test_that("parse URI with trailing slash and no prefix", {
  result <- .datom_parse_s3_uri("s3://my-bucket/")
  expect_equal(result$bucket, "my-bucket")
  expect_null(result$prefix)
})

test_that("parse URI errors on non-s3 scheme", {
  expect_error(.datom_parse_s3_uri("https://my-bucket/data"), "s3://")
})

test_that("parse URI errors on empty string", {
  expect_error(.datom_parse_s3_uri("s3://"), "bucket name")
})

test_that("parse URI errors on non-character input", {
  expect_error(.datom_parse_s3_uri(123), "single character string")
  expect_error(.datom_parse_s3_uri(c("s3://a", "s3://b")), "single character string")
})


# --- .datom_build_s3_uri() -----------------------------------------------------

test_that("build URI from bucket and key", {
  uri <- .datom_build_s3_uri("my-bucket", "proj/datom/customers/abc.parquet")
  expect_equal(uri, "s3://my-bucket/proj/datom/customers/abc.parquet")
})

test_that("build URI errors on empty bucket", {
  expect_error(.datom_build_s3_uri("", "key"), "non-empty")
})

test_that("build URI errors on empty key", {
  expect_error(.datom_build_s3_uri("bucket", ""), "non-empty")
})


# --- Round-trip ----------------------------------------------------------------

test_that("parse then build produces correct key", {
  parsed <- .datom_parse_s3_uri("s3://my-bucket/proj")
  key <- .datom_build_storage_key(parsed$prefix, "customers", ".metadata", "metadata.json")
  uri <- .datom_build_s3_uri(parsed$bucket, key)
  expect_equal(uri, "s3://my-bucket/proj/datom/customers/.metadata/metadata.json")
})

test_that("round-trip with no prefix", {
  parsed <- .datom_parse_s3_uri("s3://my-bucket")
  key <- .datom_build_storage_key(parsed$prefix, "orders", "abc.parquet")
  uri <- .datom_build_s3_uri(parsed$bucket, key)
  expect_equal(uri, "s3://my-bucket/datom/orders/abc.parquet")
})


# --- .datom_render_readme() ----------------------------------------------------

test_that("render_readme leaves out the token for a folder remote (#134)", {
  folder <- .datom_render_readme(
    project_name = "STUDY_001", backend = "local", root = "/srv/storage",
    prefix = NULL, remote_url = "/srv/git/study.git"
  )
  expect_match(folder, "a folder remote needs no token", fixed = TRUE)
  expect_no_match(folder, 'Sys.getenv("GITHUB_PAT")', fixed = TRUE)

  web <- .datom_render_readme(
    project_name = "STUDY_001", backend = "local", root = "/srv/storage",
    prefix = NULL, remote_url = "https://github.com/org/repo.git"
  )
  expect_match(web, 'Sys.getenv("GITHUB_PAT")', fixed = TRUE)
  expect_no_match(web, "a folder remote needs no token", fixed = TRUE)
})

test_that("render_readme returns a character string", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    root = "my-bucket",
    prefix = "data/",
    region = "us-east-1",
    remote_url = "https://github.com/org/repo.git"
  )

  expect_type(readme, "character")
  expect_length(readme, 1L)
})

test_that("render_readme includes project name as heading", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    root = "b",
    prefix = NULL,
    region = "us-east-1",
    remote_url = "https://github.com/org/repo.git"
  )

  expect_match(readme, "# STUDY_001", fixed = TRUE)
})

test_that("render_readme includes root and region", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    root = "clinical-data-bucket",
    prefix = NULL,
    region = "eu-west-1",
    remote_url = "https://github.com/org/repo.git"
  )

  expect_match(readme, "clinical-data-bucket", fixed = TRUE)
  expect_match(readme, "eu-west-1", fixed = TRUE)
})

test_that("render_readme shows prefix when provided", {
  readme <- .datom_render_readme(
    project_name = "P",
    root = "b",
    prefix = "study-001/",
    region = "us-east-1",
    remote_url = "url"
  )

  expect_match(readme, "study-001/", fixed = TRUE)
  expect_match(readme, '"study-001/"', fixed = TRUE)
})

test_that("render_readme shows *(none)* when prefix is NULL", {
  readme <- .datom_render_readme(
    project_name = "P",
    root = "b",
    prefix = NULL,
    region = "us-east-1",
    remote_url = "url"
  )

  expect_match(readme, "*(none)*", fixed = TRUE)
})

test_that("render_readme includes store-based connection examples for s3", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    backend = "s3",
    root = "b",
    prefix = NULL,
    region = "us-east-1",
    remote_url = "url"
  )

  expect_match(readme, "datom_get_conn", fixed = TRUE)
  expect_match(readme, "datom_store_s3", fixed = TRUE)
})

test_that("render_readme includes store-based connection examples for local", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    backend = "local",
    root = "/data/store",
    prefix = NULL,
    remote_url = "url"
  )

  expect_match(readme, "datom_get_conn", fixed = TRUE)
  expect_match(readme, "datom_store_local", fixed = TRUE)
})

test_that("render_readme includes remote URL in clone command", {
  readme <- .datom_render_readme(
    project_name = "P",
    root = "b",
    prefix = NULL,
    region = "us-east-1",
    remote_url = "https://github.com/org/study-data.git"
  )

  expect_match(readme, "git clone https://github.com/org/study-data.git",
               fixed = TRUE)
})

test_that("render_readme includes datom version and date", {
  readme <- .datom_render_readme(
    project_name = "P",
    root = "b",
    prefix = NULL,
    region = "us-east-1",
    remote_url = "url"
  )

  expect_match(readme, format(Sys.Date(), "%Y-%m-%d"), fixed = TRUE)
  expect_match(readme, as.character(utils::packageVersion("datom")),
               fixed = TRUE)
})

test_that("render_readme uses data_repo_url, never the removed remote_url arg", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    backend = "local",
    root = "/data/store",
    prefix = NULL,
    remote_url = "https://github.com/org/study-data.git"
  )

  # The store snippet must use the current argument name ...
  expect_match(readme, "data_repo_url = ", fixed = TRUE)
  # ... and never the renamed-away `remote_url =` argument.
  expect_no_match(readme, "remote_url = ", fixed = TRUE)
})

test_that("render_readme renders governance = NULL for a solo project (no gov)", {
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    backend = "local",
    root = "/data/store",
    prefix = NULL,
    remote_url = "url",
    gov = NULL
  )

  expect_match(readme, "governance    = NULL", fixed = TRUE) # developer
  expect_match(readme, "governance = NULL", fixed = TRUE)    # reader
  # Must NOT hardcode the data store as the governance store.
  expect_no_match(readme, "governance = datom_store_local", fixed = TRUE)
})

test_that("render_readme renders a gov constructor when governance is attached", {
  gov <- datom_store_local(path = tempfile("gov"), prefix = NULL,
                           validate = FALSE)
  readme <- .datom_render_readme(
    project_name = "STUDY_001",
    backend = "local",
    root = "/data/store",
    prefix = NULL,
    remote_url = "url",
    gov = gov
  )

  expect_no_match(readme, "governance    = NULL", fixed = TRUE)
  expect_match(readme, "governance    = datom_store_local", fixed = TRUE)
})

test_that(".datom_store_constructor_snippet covers component types", {
  loc <- datom_store_local(path = tempfile("loc"), prefix = "p/",
                           validate = FALSE)
  expect_match(.datom_store_constructor_snippet(loc),
               'datom_store_local("', fixed = TRUE)
  expect_match(.datom_store_constructor_snippet(loc), '"p/"', fixed = TRUE)

  creds <- datom_store_s3_creds(access_key = "AK", secret_key = "SK")
  expect_match(.datom_store_constructor_snippet(creds),
               "datom_store_s3_creds(", fixed = TRUE)

  s3 <- datom_store_s3(bucket = "b", access_key = "AK", secret_key = "SK",
                       validate = FALSE)
  expect_no_match(.datom_store_constructor_snippet(s3), "endpoint", fixed = TRUE)
  minio <- datom_store_s3(bucket = "b", access_key = "AK", secret_key = "SK",
                          endpoint = "https://minio.example.org", validate = FALSE)
  snippet <- .datom_store_constructor_snippet(minio)
  expect_match(snippet, 'endpoint = "https://minio.example.org")', fixed = TRUE)
  # The README shows code a teammate can paste: it must parse.
  expect_no_error(parse(text = snippet))
})


# --- relative artifact keys ---------------------------------------------------
# These build the RELATIVE keys the .datom_storage_*() dispatch layer takes,
# as distinct from .datom_build_storage_key()'s FULL keys (tested above).
# Passing a full key to the dispatch layer would double-prefix it, so the two
# shapes must stay distinguishable.

test_that("payload key uses .parquet for a table and .json for a set", {
  sha <- strrep("a1", 32L)
  expect_equal(.datom_artifact_payload_key("dm", sha, "table"),
               paste0("dm/", sha, ".parquet"))
  expect_equal(.datom_artifact_payload_key("dm", sha, "set"),
               paste0("dm/", sha, ".json"))
})

test_that("payload key defaults to table", {
  sha <- strrep("a1", 32L)
  expect_equal(.datom_artifact_payload_key("dm", sha),
               .datom_artifact_payload_key("dm", sha, "table"))
})

test_that("payload key rejects an unknown kind", {
  expect_error(.datom_artifact_payload_key("dm", strrep("a1", 32L), "widget"))
})

test_that("meta key builds both fixed metadata paths", {
  expect_equal(.datom_artifact_meta_key("dm", "metadata"),
               "dm/.metadata/metadata.json")
  expect_equal(.datom_artifact_meta_key("dm", "version_history"),
               "dm/.metadata/version_history.json")
})

test_that("meta key defaults to metadata.json", {
  expect_equal(.datom_artifact_meta_key("dm"), "dm/.metadata/metadata.json")
})

test_that("snapshot key is addressed by metadata_sha under .metadata", {
  v <- strrep("c3", 32L)
  expect_equal(.datom_artifact_snapshot_key("dm", v),
               paste0("dm/.metadata/", v, ".json"))
})

test_that("snapshot and set-payload keys are different directories", {
  # Both end in .json for a set, which is exactly why they are easy to confuse:
  # the payload is addressed by data_sha, the snapshot by metadata_sha.
  data_sha <- strrep("a1", 32L)
  meta_sha <- strrep("c3", 32L)
  expect_equal(.datom_artifact_payload_key("s", data_sha, "set"),
               paste0("s/", data_sha, ".json"))
  expect_equal(.datom_artifact_snapshot_key("s", meta_sha),
               paste0("s/.metadata/", meta_sha, ".json"))
  expect_false(identical(
    .datom_artifact_payload_key("s", data_sha, "set"),
    .datom_artifact_snapshot_key("s", data_sha)
  ))
})

test_that("all three key builders validate the artifact name", {
  sha <- strrep("a1", 32L)
  # A reserved name that starts with a letter reaches the reserved-name check;
  # `.metadata` and a traversal segment are stopped earlier, by the rule that a
  # name must start with a letter.
  expect_error(.datom_artifact_payload_key("renv", sha), "reserved")
  expect_error(.datom_artifact_payload_key(".metadata", sha), "start with a letter")
  expect_error(.datom_artifact_meta_key("../escape"), "start with a letter")
  expect_error(.datom_artifact_snapshot_key("../escape", sha), "start with a letter")
})

test_that("sha-bearing key builders reject path traversal and non-hex", {
  # The guard exists because these values are spliced into a storage key: on the
  # local backend `fs::path()` would resolve "../.." and escape the namespace.
  expect_error(.datom_artifact_payload_key("dm", "../../etc/passwd"))
  expect_error(.datom_artifact_snapshot_key("dm", "../../etc/passwd"))
  expect_error(.datom_artifact_payload_key("dm", "NOTHEX"))
  expect_error(.datom_artifact_payload_key("dm", "abc"), "6-64")  # too short
  expect_error(.datom_artifact_payload_key("dm", strrep("a", 65L)))  # too long
  expect_error(.datom_artifact_payload_key("dm", toupper(strrep("a1", 32L))))
})

test_that("a non-hex data_sha in metadata.json is reported, not raised", {
  # `.datom_validate_one_table()` wraps its payload-key build in tryCatch, so a
  # corrupt metadata.json surfaces as a `data_missing_s3` finding rather than
  # aborting the whole validation run. Guard behavior must not change that.
  withr::with_tempdir({
    conn <- mock_datom_conn(list())
    conn$role <- "developer"
    conn$path <- getwd()
    fs::dir_create(".datom")
    fs::dir_create("corrupt_tbl")
    jsonlite::write_json(list(data_sha = "../../escape", hash_algo = "datom-cv1"),
                         "corrupt_tbl/metadata.json", auto_unbox = TRUE)
    local_mocked_bindings(.datom_storage_exists = function(conn, s3_key) TRUE)

    result <- datom_validate(conn)
    expect_match(
      result$tables$status[result$tables$table == "corrupt_tbl"],
      "data_missing_s3"
    )
  })
})
