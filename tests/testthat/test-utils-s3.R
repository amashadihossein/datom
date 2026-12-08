# Tests for S3 utility functions
# Phase 2, Chunks 1-4: client, write/read JSON, upload, download, exists, redirect

# --- .datom_s3_client() --------------------------------------------------------

test_that("creates client with access_key and secret_key", {
  mock_s3 <- mockery::mock("mock-s3-client")
  mockery::stub(.datom_s3_client, "paws.storage::s3", mock_s3)

  result <- .datom_s3_client("fake-access-key", "fake-secret-key", region = "us-west-2")

  expect_equal(result, "mock-s3-client")
  mockery::expect_called(mock_s3, 1)

  call_args <- mockery::mock_args(mock_s3)[[1]]
  config <- call_args$config
  expect_equal(config$credentials$creds$access_key_id, "fake-access-key")
  expect_equal(config$credentials$creds$secret_access_key, "fake-secret-key")
  expect_equal(config$region, "us-west-2")
})

test_that("uses default region us-east-1", {
  mock_s3 <- mockery::mock("client")
  mockery::stub(.datom_s3_client, "paws.storage::s3", mock_s3)

  .datom_s3_client("key", "secret")

  call_args <- mockery::mock_args(mock_s3)[[1]]
  expect_equal(call_args$config$region, "us-east-1")
})

test_that("errors when access_key is invalid", {
  expect_error(.datom_s3_client("", "secret"), "access_key")
  expect_error(.datom_s3_client(NULL, "secret"), "access_key")
  expect_error(.datom_s3_client(NA_character_, "secret"), "access_key")
  expect_error(.datom_s3_client(123, "secret"), "access_key")
})

test_that("errors when secret_key is invalid", {
  expect_error(.datom_s3_client("key", ""), "secret_key")
  expect_error(.datom_s3_client("key", NULL), "secret_key")
  expect_error(.datom_s3_client("key", NA_character_), "secret_key")
  expect_error(.datom_s3_client("key", 123), "secret_key")
})

test_that("passes session_token to paws config", {
  mock_s3 <- mockery::mock("client")
  mockery::stub(.datom_s3_client, "paws.storage::s3", mock_s3)

  .datom_s3_client("key", "secret", session_token = "tok123")

  call_args <- mockery::mock_args(mock_s3)[[1]]
  expect_equal(call_args$config$credentials$creds$session_token, "tok123")
})

test_that("passes endpoint to paws config", {
  mock_s3 <- mockery::mock("client")
  mockery::stub(.datom_s3_client, "paws.storage::s3", mock_s3)

  .datom_s3_client("key", "secret", endpoint = "https://custom.endpoint.com")

  call_args <- mockery::mock_args(mock_s3)[[1]]
  expect_equal(call_args$config$endpoint, "https://custom.endpoint.com")
  # paws keeps a custom address in path style unless told otherwise
  expect_null(call_args$config$s3_virtual_address)
})

test_that("with no endpoint, passes the standard address and keeps the bucket in the hostname (R3.4)", {
  mock_s3 <- mockery::mock("client")
  mockery::stub(.datom_s3_client, "paws.storage::s3", mock_s3)

  .datom_s3_client("key", "secret", region = "eu-west-2")

  config <- mockery::mock_args(mock_s3)[[1]]$config
  expect_equal(config$endpoint, "https://s3.eu-west-2.amazonaws.com")
  expect_true(config$s3_virtual_address)
})


# --- Where requests go: the address checks (R3.4, decision 10) --------------

test_that(".datom_s3_check_address accepts AWS's standard regions and GovCloud", {
  for (region in c("us-east-1", "eu-west-2", "ap-southeast-1", "sa-east-1",
                   "ca-central-1", "me-south-1", "af-south-1", "il-central-1",
                   "mx-central-1", "us-gov-west-1", "us-gov-east-1")) {
    expect_no_error(.datom_s3_check_address(region), message = region)
  }
})

test_that(".datom_s3_check_address refuses a region with no standard address unless an endpoint is given (s3cf AC7)", {
  for (region in c("cn-north-1", "cn-northwest-1", "us-iso-east-1",
                   "us-isob-east-1", "us-isof-south-1", "eu-isoe-west-1",
                   "eusc-de-east-1", "not-a-region")) {
    err <- expect_error(.datom_s3_check_address(region),
                        class = "datom_s3_region_unsupported")
    expect_match(conditionMessage(err), region, fixed = TRUE)
    expect_match(conditionMessage(err), "endpoint", fixed = TRUE)
    expect_no_error(.datom_s3_check_address(region, "https://s3.example.org"))
  }
})

test_that(".datom_s3_check_address refuses AWS_ENDPOINT_URL* with no endpoint, and ignores it with one (s3cf AC7)", {
  for (var in c("AWS_ENDPOINT_URL_S3", "AWS_ENDPOINT_URL")) {
    local({
      withr::local_envvar(stats::setNames("https://elsewhere.example", var))
      err <- expect_error(.datom_s3_check_address("us-east-1"),
                          class = "datom_s3_endpoint_from_env")
      expect_match(conditionMessage(err), var, fixed = TRUE)
      expect_no_error(.datom_s3_check_address("us-east-1", "https://minio.example.org"))
    })
  }
})

test_that(".datom_s3_standard_address builds s3.<region>.amazonaws.com and refuses other regions", {
  expect_equal(.datom_s3_standard_address("us-gov-west-1"),
               "https://s3.us-gov-west-1.amazonaws.com")
  expect_error(.datom_s3_standard_address("cn-north-1"), "standard")
})


# --- What paws would send (a real paws client; nothing leaves the machine) ---

s3_request_host_path <- function(client) {
  cap <- local_capture_s3_requests()
  try(client$head_bucket(Bucket = "my-bucket"), silent = TRUE)
  # Without a captured request the test would pass on a call that never got
  # this far (the egress guard, an error before signing).
  expect_length(cap$requests, 1L)
  url <- cap$requests[[1L]]$url
  list(host = url$host, path = url$path)
}

test_that("a request goes to the standard address, bucket in the hostname", {
  local_real_s3_client_factory()
  client <- .datom_s3_client("AKIDSTORE", "storesecret", region = "eu-west-2")
  got <- s3_request_host_path(client)
  expect_equal(got$host, "my-bucket.s3.eu-west-2.amazonaws.com")
})

test_that("a request goes to the endpoint, bucket in the path", {
  local_real_s3_client_factory()
  client <- .datom_s3_client("AKIDSTORE", "storesecret",
                             endpoint = "https://minio.example.org")
  got <- s3_request_host_path(client)
  expect_equal(got$host, "minio.example.org")
  expect_match(got$path, "^/my-bucket")
})

test_that("nothing on the machine moves a request off the standard address (R3.4, FM7, s3cf AC7)", {
  # paws reads all three when it is given no address (research F6, probe case H).
  home <- withr::local_tempdir()
  fs::dir_create(fs::path(home, ".aws"))
  config_file <- fs::path(home, ".aws", "config")
  writeLines(c("[default]", "endpoint_url = https://from-config.example"),
             config_file)
  withr::local_envvar(
    HOME = home, AWS_CONFIG_FILE = config_file,
    AWS_ENDPOINT_URL_S3 = "https://from-env-s3.example",
    AWS_ENDPOINT_URL = "https://from-env.example"
  )
  local_real_s3_client_factory()
  client <- .datom_s3_client("AKIDSTORE", "storesecret", region = "us-east-1")
  got <- s3_request_host_path(client)
  expect_equal(got$host, "my-bucket.s3.us-east-1.amazonaws.com")
})


# --- .datom_s3_write_json() ----------------------------------------------------

test_that("serializes data and calls put_object with correct args", {
  mock_put <- mockery::mock(list(ETag = "\"abc123\""))
  mock_client <- list(put_object = mock_put)
  conn <- mock_datom_conn(mock_client, root = "my-bucket", prefix = "proj")

  data <- list(name = "customers", version = 1L)

  result <- .datom_s3_write_json(conn, ".metadata/test.json", data)

  expect_true(result)
  mockery::expect_called(mock_put, 1)

  call_args <- mockery::mock_args(mock_put)[[1]]
  expect_equal(call_args$Bucket, "my-bucket")
  expect_equal(call_args$Key, "proj/datom/.metadata/test.json")
  expect_equal(call_args$ContentType, "application/json")

  # Verify body is valid JSON that round-trips
  body_json <- rawToChar(call_args$Body)
  parsed <- jsonlite::fromJSON(body_json)
  expect_equal(parsed$name, "customers")
  expect_equal(parsed$version, 1L)
})

test_that("auto-unboxes scalar values in JSON", {
  mock_put <- mockery::mock(list())
  mock_client <- list(put_object = mock_put)
  conn <- mock_datom_conn(mock_client)

  .datom_s3_write_json(conn, "k.json", list(scalar = "one"))

  body_json <- rawToChar(mockery::mock_args(mock_put)[[1]]$Body)
  # Should be "one" not ["one"]
  expect_false(grepl("\\[", body_json))
})

test_that("handles nested lists correctly", {
  mock_put <- mockery::mock(list())
  mock_client <- list(put_object = mock_put)
  conn <- mock_datom_conn(mock_client)

  data <- list(
    table = "customers",
    columns = list(
      list(name = "id", type = "integer"),
      list(name = "name", type = "character")
    )
  )

  .datom_s3_write_json(conn, "k.json", data)

  body_json <- rawToChar(mockery::mock_args(mock_put)[[1]]$Body)
  parsed <- jsonlite::fromJSON(body_json, simplifyDataFrame = FALSE)
  expect_equal(parsed$table, "customers")
  expect_length(parsed$columns, 2)
})

test_that("wraps S3 errors with context", {
  mock_put <- mockery::mock(stop("AccessDenied: 403"))
  mock_client <- list(put_object = mock_put)
  conn <- mock_datom_conn(mock_client, root = "my-bucket")

  expect_error(
    .datom_s3_write_json(conn, "some/key.json", list(a = 1)),
    "Failed to write JSON"
  )
})

test_that("error message includes bucket and key", {
  mock_put <- mockery::mock(stop("timeout"))
  mock_client <- list(put_object = mock_put)
  conn <- mock_datom_conn(mock_client, root = "test-bucket")

  tryCatch(
    .datom_s3_write_json(conn, "path/file.json", list()),
    error = function(e) {
      msg <- conditionMessage(e)
      expect_true(grepl("test-bucket", msg))
      expect_true(grepl("path/file.json", msg))
    }
  )
})


# --- .datom_s3_upload() --------------------------------------------------------

test_that("uploads file with correct put_object args", {
  withr::with_tempdir({
    path <- "test_data.parquet"
    writeBin(charToRaw("fake parquet content"), path)

    mock_put <- mockery::mock(list(ETag = "\"abc\""))
    mock_client <- list(put_object = mock_put)
    conn <- mock_datom_conn(mock_client, root = "my-bucket", prefix = "proj")

    result <- .datom_s3_upload(conn, path, "customers/abc.parquet")

    expect_true(result)
    mockery::expect_called(mock_put, 1)

    args <- mockery::mock_args(mock_put)[[1]]
    expect_equal(args$Bucket, "my-bucket")
    expect_equal(args$Key, "proj/datom/customers/abc.parquet")
    expect_equal(args$Body, charToRaw("fake parquet content"))
  })
})

test_that("errors when local file does not exist", {
  conn <- mock_datom_conn(list(put_object = mockery::mock()))

  expect_error(
    .datom_s3_upload(conn, "nonexistent.parquet", "k"),
    "File not found"
  )
})

test_that("wraps S3 upload errors with context", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_put <- mockery::mock(stop("AccessDenied"))
    mock_client <- list(put_object = mock_put)
    conn <- mock_datom_conn(mock_client, root = "my-bucket")

    expect_error(
      .datom_s3_upload(conn, path, "some/key"),
      "Failed to upload"
    )
  })
})

test_that("upload error includes bucket, key, and local path", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_put <- mockery::mock(stop("timeout"))
    mock_client <- list(put_object = mock_put)
    conn <- mock_datom_conn(mock_client, root = "test-bucket", prefix = "proj")

    tryCatch(
      .datom_s3_upload(conn, path, "key.parquet"),
      error = function(e) {
        msg <- conditionMessage(e)
        expect_true(grepl("test-bucket", msg))
        expect_true(grepl("key.parquet", msg))
      }
    )
  })
})


# --- .datom_s3_upload_absent() -------------------------------------------------

# A condition shaped like the one paws raises for an HTTP error
# (`paws.common::aws_error()`): classed by status, then by status family.
paws_http_error <- function(status, code) {
  family <- (status %/% 100) * 100
  structure(
    list(
      message = sprintf("%s (HTTP %d). Raised by a test.", code, status),
      call = NULL,
      status_code = status
    ),
    class = c(
      "paws_error", paste0("http_", unique(c(status, family, "error"))),
      "error", "condition"
    )
  )
}

sha256_hex_of_base64 <- function(b64) {
  paste(as.character(jsonlite::base64_dec(b64)), collapse = "")
}

test_that("uploads an absent key only-if-absent, carrying the file's SHA-256", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("fake parquet content"), path)

    mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
    mock_put <- mockery::mock(list(ETag = "\"abc\""))
    conn <- mock_datom_conn(
      list(head_object = mock_head, put_object = mock_put),
      root = "my-bucket", prefix = "proj"
    )

    result <- .datom_s3_upload_absent(conn, path, "dm/abc.parquet")

    expect_identical(result, "uploaded")
    mockery::expect_called(mock_put, 1)
    args <- mockery::mock_args(mock_put)[[1]]
    expect_equal(args$Bucket, "my-bucket")
    expect_equal(args$Key, "proj/datom/dm/abc.parquet")
    expect_equal(args$Body, charToRaw("fake parquet content"))
    expect_identical(args$IfNoneMatch, "*")
    expect_identical(
      sha256_hex_of_base64(args$ChecksumSHA256),
      digest::digest(file = path, algo = "sha256")
    )
  })
})

test_that("a hash the caller passes is the checksum sent, and the file is not hashed again", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("fake parquet content"), path)
    # Deliberately not the file's hash, so a recomputed hash would show.
    passed <- strrep("ab", 32L)

    mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
    mock_put <- mockery::mock(list())
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    .datom_s3_upload_absent(conn, path, "dm/abc.parquet", sha256 = passed)

    expect_identical(
      sha256_hex_of_base64(mockery::mock_args(mock_put)[[1]]$ChecksumSHA256),
      passed
    )
  })
})

test_that("with no hash passed, the checksum sent is the one a correct passed hash gives", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("fake parquet content"), path)

    sent_checksum <- function(...) {
      mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
      mock_put <- mockery::mock(list())
      conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))
      .datom_s3_upload_absent(conn, path, "dm/abc.parquet", ...)
      mockery::mock_args(mock_put)[[1]]$ChecksumSHA256
    }

    expect_identical(
      sent_checksum(),
      sent_checksum(sha256 = digest::digest(file = path, algo = "sha256"))
    )
  })
})

test_that("a stored key is reported as exists and never uploaded again (P2)", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("different bytes"), path)

    mock_head <- mockery::mock(list(ContentLength = 12))
    mock_put <- mockery::mock(list())
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    expect_identical(.datom_s3_upload_absent(conn, path, "dm/abc.parquet"), "exists")
    mockery::expect_called(mock_put, 0)
  })
})

test_that("a 412 (stored by another writer in between) is reported as exists", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
    mock_put <- mockery::mock(stop(paws_http_error(412, "PreconditionFailed")))
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    expect_identical(.datom_s3_upload_absent(conn, path, "dm/abc.parquet"), "exists")
    mockery::expect_called(mock_put, 1)
  })
})

test_that("a 409 is an ordinary upload failure, neither retried nor re-checked", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
    mock_put <- mockery::mock(
      stop(paws_http_error(409, "ConditionalRequestConflict"))
    )
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    expect_error(
      .datom_s3_upload_absent(conn, path, "dm/abc.parquet"),
      "Failed to upload file to S3"
    )
    mockery::expect_called(mock_put, 1)
    mockery::expect_called(mock_head, 1)
  })
})

test_that("an existence check that cannot look stops before uploading", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_head <- mockery::mock(stop(paws_http_error(403, "AccessDenied")))
    mock_put <- mockery::mock(list())
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    expect_error(
      .datom_s3_upload_absent(conn, path, "dm/abc.parquet"),
      "Failed to check"
    )
    mockery::expect_called(mock_put, 0)
  })
})

test_that(".datom_s3_upload_absent() errors when the local file does not exist", {
  mock_head <- mockery::mock(list())
  conn <- mock_datom_conn(list(head_object = mock_head))

  expect_error(
    .datom_s3_upload_absent(conn, "nonexistent.parquet", "k"),
    "File not found"
  )
  mockery::expect_called(mock_head, 0)
})

test_that(".datom_storage_upload_absent() dispatches to the S3 backend", {
  withr::with_tempdir({
    path <- "data.parquet"
    writeBin(charToRaw("content"), path)

    mock_head <- mockery::mock(stop(paws_http_error(404, "NotFound")))
    mock_put <- mockery::mock(list())
    conn <- mock_datom_conn(list(head_object = mock_head, put_object = mock_put))

    expect_identical(
      .datom_storage_upload_absent(conn, path, "dm/abc.parquet"),
      "uploaded"
    )
    expect_identical(mockery::mock_args(mock_put)[[1]]$IfNoneMatch, "*")
  })
})


# --- .datom_s3_object_sha256() -------------------------------------------------

# A stored body, and an S3 checksum of DIFFERENT bytes. A test that trusts the
# checksum then returns a different answer from one that downloads and hashes,
# so each case can tell the two routes apart.
stored_body <- charToRaw("the stored file's bytes")
other_checksum <- jsonlite::base64_enc(
  digest::digest(charToRaw("something else"), algo = "sha256",
                 serialize = FALSE, raw = TRUE)
)
body_checksum <- jsonlite::base64_enc(
  digest::digest(stored_body, algo = "sha256", serialize = FALSE, raw = TRUE)
)

checksum_conn <- function(checksum, type) {
  mock_head <- mockery::mock(list(ChecksumSHA256 = checksum, ChecksumType = type))
  mock_get <- mockery::mock(list(Body = stored_body))
  list(
    conn = mock_datom_conn(
      list(head_object = mock_head, get_object = mock_get),
      root = "my-bucket", prefix = "proj"
    ),
    head = mock_head,
    get = mock_get
  )
}

test_that("a FULL_OBJECT checksum is used without downloading", {
  m <- checksum_conn(body_checksum, "FULL_OBJECT")

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 0)
  args <- mockery::mock_args(m$head)[[1]]
  expect_equal(args$Key, "proj/datom/dm/abc.parquet")
  expect_identical(args$ChecksumMode, "ENABLED")
})

test_that("a checksum with no type and no part-count suffix is used", {
  m <- checksum_conn(body_checksum, character(0))

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 0)
})

test_that("a COMPOSITE checksum is not trusted: the file is downloaded and hashed", {
  # No suffix on the value, so only the type can refuse it.
  m <- checksum_conn(other_checksum, "COMPOSITE")

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 1)
})

test_that("a checksum with a part-count suffix and no type is not trusted", {
  m <- checksum_conn(paste0(other_checksum, "-3"), character(0))

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 1)
})

test_that("the part-count suffix is refused even by a decoder that ignores it", {
  # jsonlite's decoder errors on a suffixed value, which would also refuse it.
  # A lenient decoder that dropped the suffix would not, so the suffix rule has
  # to refuse on its own: this test isolates it.
  lenient <- function(x) jsonlite::base64_dec(sub("-[0-9]+$", "", x))
  mockery::stub(.datom_s3_whole_file_sha256, "jsonlite::base64_dec", lenient)

  expect_null(.datom_s3_whole_file_sha256(paste0(other_checksum, "-3"), character(0)))
  expect_type(.datom_s3_whole_file_sha256(other_checksum, character(0)), "character")
})

test_that("an absent checksum means download and hash", {
  m <- checksum_conn(character(0), character(0))

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 1)
})

test_that("a FULL_OBJECT checksum that is not a 32-byte digest is not trusted", {
  short <- jsonlite::base64_enc(as.raw(1:16))
  m <- checksum_conn(short, "FULL_OBJECT")

  result <- .datom_s3_object_sha256(m$conn, "dm/abc.parquet")

  expect_identical(result, digest::digest(stored_body, algo = "sha256", serialize = FALSE))
  mockery::expect_called(m$get, 1)
})

test_that(".datom_s3_object_sha256() wraps a failed checksum read with context", {
  mock_head <- mockery::mock(stop(paws_http_error(403, "AccessDenied")))
  conn <- mock_datom_conn(list(head_object = mock_head), root = "my-bucket")

  expect_error(
    .datom_s3_object_sha256(conn, "dm/abc.parquet"),
    "Failed to read a stored file's checksum"
  )
})

test_that(".datom_storage_object_sha256() dispatches to the S3 backend", {
  m <- checksum_conn(body_checksum, "FULL_OBJECT")

  expect_identical(
    .datom_storage_object_sha256(m$conn, "dm/abc.parquet"),
    digest::digest(stored_body, algo = "sha256", serialize = FALSE)
  )
})


# --- .datom_s3_download() ------------------------------------------------------

test_that("downloads file and writes to local path", {
  withr::with_tempdir({
    mock_get <- mockery::mock(list(Body = charToRaw("parquet bytes")))
    mock_client <- list(get_object = mock_get)
    conn <- mock_datom_conn(mock_client, root = "my-bucket", prefix = "proj")

    dest <- fs::path("output", "data.parquet")

    result <- .datom_s3_download(conn, "abc.parquet", dest)

    expect_true(result)
    expect_true(fs::file_exists(dest))
    expect_equal(readBin(dest, what = "raw", n = 100), charToRaw("parquet bytes"))

    args <- mockery::mock_args(mock_get)[[1]]
    expect_equal(args$Bucket, "my-bucket")
    expect_equal(args$Key, "proj/datom/abc.parquet")
  })
})

test_that("creates parent directories automatically", {
  withr::with_tempdir({
    mock_get <- mockery::mock(list(Body = charToRaw("data")))
    mock_client <- list(get_object = mock_get)
    conn <- mock_datom_conn(mock_client)

    dest <- fs::path("deep", "nested", "dir", "file.parquet")

    .datom_s3_download(conn, "k", dest)

    expect_true(fs::dir_exists(fs::path("deep", "nested", "dir")))
    expect_true(fs::file_exists(dest))
  })
})

test_that("wraps S3 download errors with context", {
  withr::with_tempdir({
    mock_get <- mockery::mock(stop("NoSuchKey"))
    mock_client <- list(get_object = mock_get)
    conn <- mock_datom_conn(mock_client, root = "my-bucket")

    expect_error(
      .datom_s3_download(conn, "missing/key", "out.parquet"),
      "Failed to download"
    )
  })
})

test_that("download error includes bucket and key", {
  withr::with_tempdir({
    mock_get <- mockery::mock(stop("AccessDenied"))
    mock_client <- list(get_object = mock_get)
    conn <- mock_datom_conn(mock_client, root = "test-bucket", prefix = "proj")

    tryCatch(
      .datom_s3_download(conn, "path.parquet", "out.parquet"),
      error = function(e) {
        msg <- conditionMessage(e)
        expect_true(grepl("test-bucket", msg))
        expect_true(grepl("path.parquet", msg))
      }
    )
  })
})


# --- .datom_s3_exists() --------------------------------------------------------

test_that("returns TRUE when object exists", {
  mock_head <- mockery::mock(list(ContentLength = 1024))
  mock_client <- list(head_object = mock_head)
  conn <- mock_datom_conn(mock_client, root = "my-bucket", prefix = "proj")

  result <- .datom_s3_exists(conn, "abc.parquet")

  expect_true(result)
  mockery::expect_called(mock_head, 1)

  args <- mockery::mock_args(mock_head)[[1]]
  expect_equal(args$Bucket, "my-bucket")
  expect_equal(args$Key, "proj/datom/abc.parquet")
})

test_that("returns FALSE on 404", {
  mock_head <- mockery::mock(stop("404 Not Found"))
  mock_client <- list(head_object = mock_head)
  conn <- mock_datom_conn(mock_client)

  expect_false(.datom_s3_exists(conn, "missing/key"))
})

test_that("returns FALSE on NoSuchKey", {
  mock_head <- mockery::mock(stop("NoSuchKey"))
  mock_client <- list(head_object = mock_head)
  conn <- mock_datom_conn(mock_client)

  expect_false(.datom_s3_exists(conn, "missing/key"))
})

test_that("re-throws 403 errors", {
  mock_head <- mockery::mock(stop("AccessDenied: 403 Forbidden"))
  mock_client <- list(head_object = mock_head)
  conn <- mock_datom_conn(mock_client)

  expect_error(
    .datom_s3_exists(conn, "forbidden/key"),
    "Failed to check"
  )
})

test_that("re-throws network errors", {
  mock_head <- mockery::mock(stop("Connection timed out"))
  mock_client <- list(head_object = mock_head)
  conn <- mock_datom_conn(mock_client)

  expect_error(
    .datom_s3_exists(conn, "k"),
    "Failed to check"
  )
})


# --- .datom_s3_read_json() -----------------------------------------------------

test_that("reads and parses valid JSON", {
  json <- jsonlite::toJSON(list(name = "customers", version = 1L), auto_unbox = TRUE)
  mock_get <- mockery::mock(list(Body = charToRaw(json)))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client, root = "my-bucket", prefix = "proj")

  result <- .datom_s3_read_json(conn, ".metadata/test.json")

  expect_type(result, "list")
  expect_equal(result$name, "customers")
  expect_equal(result$version, 1L)

  args <- mockery::mock_args(mock_get)[[1]]
  expect_equal(args$Bucket, "my-bucket")
  expect_equal(args$Key, "proj/datom/.metadata/test.json")
})

test_that("handles nested JSON structures", {
  data <- list(
    table = "customers",
    columns = list(
      list(name = "id", type = "integer"),
      list(name = "name", type = "character")
    )
  )
  json <- jsonlite::toJSON(data, auto_unbox = TRUE)
  mock_get <- mockery::mock(list(Body = charToRaw(json)))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client)

  result <- .datom_s3_read_json(conn, "k.json")

  expect_equal(result$table, "customers")
  expect_length(result$columns, 2)
  expect_equal(result$columns[[1]]$name, "id")
})

test_that("handles arrays correctly with simplifyVector = FALSE", {
  json <- '{"tags": ["a", "b", "c"]}'
  mock_get <- mockery::mock(list(Body = charToRaw(json)))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client)

  result <- .datom_s3_read_json(conn, "k.json")

  # simplifyVector = FALSE keeps arrays as lists
  expect_type(result$tags, "list")
  expect_equal(result$tags[[1]], "a")
  expect_length(result$tags, 3)
})

test_that("round-trips with .datom_s3_write_json", {
  original <- list(
    name = "ADSL",
    sha = "abc123",
    metadata = list(rows = 100L, cols = 5L)
  )

  # Capture what write_json would send
  mock_put <- mockery::mock(list())
  write_client <- list(put_object = mock_put)
  write_conn <- mock_datom_conn(write_client)
  .datom_s3_write_json(write_conn, "k.json", original)
  written_raw <- mockery::mock_args(mock_put)[[1]]$Body

  # Feed that to read_json
  mock_get <- mockery::mock(list(Body = written_raw))
  read_client <- list(get_object = mock_get)
  read_conn <- mock_datom_conn(read_client)
  result <- .datom_s3_read_json(read_conn, "k.json")

  expect_equal(result$name, original$name)
  expect_equal(result$sha, original$sha)
  expect_equal(result$metadata$rows, original$metadata$rows)
})

test_that("wraps S3 errors with context", {
  mock_get <- mockery::mock(stop("NoSuchKey: key not found"))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client, root = "my-bucket")

  expect_error(
    .datom_s3_read_json(conn, "missing/key.json"),
    "Failed to read JSON"
  )
})

test_that("wraps JSON parse errors with context", {
  mock_get <- mockery::mock(list(Body = charToRaw("not valid json {{{")))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client, root = "my-bucket")

  expect_error(
    .datom_s3_read_json(conn, "bad.json"),
    "Failed to parse JSON"
  )
})

test_that("error message includes bucket and key on S3 failure", {
  mock_get <- mockery::mock(stop("AccessDenied"))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client, root = "test-bucket")

  tryCatch(
    .datom_s3_read_json(conn, "secret/file.json"),
    error = function(e) {
      msg <- conditionMessage(e)
      expect_true(grepl("test-bucket", msg))
      expect_true(grepl("secret/file.json", msg))
    }
  )
})

test_that("error message includes bucket and key on parse failure", {
  mock_get <- mockery::mock(list(Body = charToRaw("garbage")))
  mock_client <- list(get_object = mock_get)
  conn <- mock_datom_conn(mock_client, root = "test-bucket")

  tryCatch(
    .datom_s3_read_json(conn, "corrupt.json"),
    error = function(e) {
      msg <- conditionMessage(e)
      expect_true(grepl("test-bucket", msg))
      expect_true(grepl("corrupt.json", msg))
    }
  )
})
