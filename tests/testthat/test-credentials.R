# One way to get an S3 client (design sections 1 and 5; FM5).
#
# Every storage request gets its client from .datom_s3_get_client(). A
# connection built from a credential function (task 7) holds no client, so a
# direct read of `$client` would find nothing and quietly skip its request or
# check.
# --- the source test -------------------------------------------------------------
# The places allowed to name a connection's stored client.
cr_allowed <- c(".datom_s3_get_client", "new_datom_conn", ".datom_build_init_conn",
                ".datom_conn_for")
# TRUE when `expr` reads `$client` or `$gov_client` (or the `[[` spelling).
cr_reads_client <- function(expr) {
  if (is.function(expr)) {
    return(cr_reads_client(formals(expr)) || cr_reads_client(body(expr)))
  }
  if (is.pairlist(expr) || is.list(expr)) {
    return(any(vapply(as.list(expr), function(e) {
      !missing(e) && cr_reads_client(e)
    }, logical(1))))
  }
  if (!is.call(expr)) return(FALSE)
  fn <- expr[[1L]]
  if (is.symbol(fn) && as.character(fn) %in% c("$", "@") && length(expr) == 3L) {
    field <- expr[[3L]]
    if ((is.symbol(field) || is.character(field)) &&
        as.character(field) %in% c("client", "gov_client")) {
      return(TRUE)
    }
  }
  if (is.symbol(fn) && as.character(fn) == "[[" && length(expr) >= 3L &&
      is.character(expr[[3L]]) && expr[[3L]] %in% c("client", "gov_client")) {
    return(TRUE)
  }
  args <- as.list(expr)
  any(vapply(args, function(e) !missing(e) && cr_reads_client(e), logical(1)))
}
cr_namespace_readers <- function() {
  ns <- asNamespace("datom")
  names <- ls(ns, all.names = TRUE)
  is_fn <- vapply(names, function(n) is.function(get(n, envir = ns)), logical(1))
  readers <- Filter(function(n) cr_reads_client(get(n, envir = ns)), names[is_fn])
  sort(setdiff(readers, cr_allowed))
}
test_that("no function reads a connection's stored client except through .datom_s3_get_client()", {
  # Walks the code of every function in the loaded namespace, not the files
  # under R/, which are absent under R CMD check; comments and roxygen never
  # match.
  expect_identical(cr_namespace_readers(), character())
})
test_that("the source test's walker finds each spelling of a direct read", {
  expect_true(cr_reads_client(function(conn) conn$client$get_object()))
  expect_true(cr_reads_client(function(conn) conn$gov_client))
  expect_true(cr_reads_client(function(conn) conn[["client"]]))
  expect_true(cr_reads_client(function(conn) {
    f <- function() tryCatch(conn$client, error = function(e) NULL)
    f()
  }))
  expect_true(cr_reads_client(function(conn, x = conn$client) x))
  expect_false(cr_reads_client(function(conn) list(client = conn$root)))
  expect_false(cr_reads_client(function(conn) .datom_s3_get_client(conn)))
})
# --- the client is fetched before each handler ----------------------------------
# A failure to get a client must reach the caller as itself, not reworded as a
# failed upload or download, nor turned into an offline warning. `inherit =
# FALSE`: a handler's rewording keeps the original as its parent, and testthat
# would otherwise match the class there.
cr_no_client <- function() {
  local_mocked_bindings(
    .datom_s3_get_client = function(conn) {
      stop(structure(class = c("datom_test_no_client", "error", "condition"),
                     list(message = "no client", call = NULL)))
    },
    .env = parent.frame()
  )
}
cr_file <- function(env = parent.frame()) {
  path <- withr::local_tempfile(fileext = ".txt", .local_envir = env)
  writeLines("x", path)
  path
}
test_that("each S3 wrapper gets its client before its handler", {
  cr_no_client()
  conn <- mock_datom_conn(list())
  f <- cr_file()
  calls <- list(
    upload = function() .datom_s3_upload(conn, f, "a.txt"),
    upload_absent = function() {
      local_mocked_bindings(.datom_s3_exists = function(...) FALSE)
      .datom_s3_upload_absent(conn, f, "a.txt")
    },
    object_sha256 = function() .datom_s3_object_sha256(conn, "a.txt"),
    download = function() .datom_s3_download(conn, "a.txt", tempfile()),
    exists = function() .datom_s3_exists(conn, "a.txt"),
    read_json = function() .datom_s3_read_json(conn, "a.json"),
    write_json = function() .datom_s3_write_json(conn, "a.json", list(a = 1)),
    delete_prefix = function() .datom_s3_delete_prefix(conn, "x"),
    list_objects = function() .datom_s3_list_objects(conn, "x")
  )
  for (nm in names(calls)) {
    expect_error(calls[[nm]](), class = "datom_test_no_client", inherit = FALSE, info = nm)
  }
})
test_that("the storage helpers get their client through the accessor", {
  cr_no_client()
  conn <- mock_datom_conn(list())
  expect_error(.datom_storage_byte_size(conn, "a.txt"), class = "datom_test_no_client", inherit = FALSE)
  expect_error(.datom_storage_content_hash(conn, "a.txt"), class = "datom_test_no_client", inherit = FALSE)
})
test_that("the copy gets each S3 side's client before its handler", {
  cr_no_client()
  s3 <- mock_datom_conn(list())
  local <- mock_datom_conn(list())
  local$backend <- "local"
  local$root <- withr::local_tempdir()
  local$prefix <- NULL
  expect_error(.datom_copy_one(s3, local, "a.txt"), class = "datom_test_no_client", inherit = FALSE)
  expect_error(.datom_copy_one(local, s3, "a.txt"), class = "datom_test_no_client", inherit = FALSE)
})
test_that("the reachability check gets its client before its handler", {
  cr_no_client()
  conn <- mock_datom_conn(list())
  expect_error(.datom_check_data_reachable(conn), class = "datom_test_no_client", inherit = FALSE)
})
test_that("the reachability check still skips a client that is not a paws client", {
  expect_invisible(.datom_check_data_reachable(mock_datom_conn(list())))
  expect_invisible(.datom_check_data_reachable(mock_datom_conn(NULL)))
})
test_that(".datom_s3_get_client() returns the connection's client", {
  client <- list(get_object = function(...) NULL)
  expect_identical(.datom_s3_get_client(mock_datom_conn(client)), client)
  expect_null(.datom_s3_get_client(mock_datom_conn(NULL)))
})
