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
# === the credential function (task 7) ===========================================
# --- fixtures -------------------------------------------------------------------
# A credential function that counts its calls. `expires_in` seconds from the
# call (NULL: keys that never expire).
cr_fn <- function(expires_in = 3600, access_key = "AKIDFUNC", token = "fntoken") {
  count <- new.env(parent = emptyenv())
  count$n <- 0L
  fn <- function() {
    count$n <- count$n + 1L
    list(
      access_key = access_key, secret_key = "fnsecret", session_token = token,
      expiration = if (!is.null(expires_in)) Sys.time() + expires_in
    )
  }
  list(fn = fn, calls = function() count$n)
}
# Replace the client builder with one returning a fake client; records the
# access key of every client built. `client` adds or replaces fake methods.
cr_fake_clients <- function(client = list(), env = parent.frame()) {
  seen <- new.env(parent = emptyenv())
  seen$keys <- character()
  base <- list(
    head_bucket = function(...) list(),
    head_object = function(...) list(ContentLength = 1),
    get_object = function(...) list(Body = charToRaw("{}")),
    put_object = function(...) list(),
    list_objects_v2 = function(...) list(Contents = list(), IsTruncated = FALSE),
    delete_objects = function(...) list()
  )
  base[names(client)] <- client
  local_mocked_bindings(
    .datom_s3_client = function(access_key, secret_key, region = "us-east-1",
                                endpoint = NULL, session_token = NULL) {
      seen$keys <- c(seen$keys, access_key)
      base
    },
    .env = env
  )
  seen
}
cr_conn <- function(data_store, gov_store = NULL) {
  .datom_build_init_conn("p", data_store, path = NULL, role = "reader",
                         gov_store = gov_store)
}
# Make the keys held under `id` due for renewal, as if time had passed.
cr_age_keys <- function(id, left_secs) {
  held <- get(id, envir = .datom_cred_registry)
  held$expiration <- Sys.time() + left_secs
  assign(id, held, envir = .datom_cred_registry)
}
cr_store <- function(fn, validate = FALSE, ...) {
  datom_store_s3(bucket = "b", region = "us-east-1", credentials = fn,
                 validate = validate, ...)
}
# --- the store takes a function or keys, never both, never neither (R1.1, R1.3) --
test_that("datom_store_s3() takes a credential function or keys, not both and not neither (s3cf AC1)", {
  f <- cr_fn()$fn
  expect_error(datom_store_s3("b", credentials = f, access_key = "A", secret_key = "S",
                              validate = FALSE),
               class = "datom_store_credentials_form")
  expect_error(datom_store_s3("b", credentials = f, session_token = "T", validate = FALSE),
               class = "datom_store_credentials_form")
  expect_error(datom_store_s3("b", validate = FALSE), class = "datom_store_credentials_form")
  expect_error(datom_store_s3("b", credentials = "not a function", validate = FALSE),
               class = "datom_store_credentials_form")
  # datom calls it with no arguments: one it needs is refused now, not at the
  # first request as a login failure.
  expect_error(datom_store_s3("b", credentials = function(profile) list(), validate = FALSE),
               class = "datom_store_credentials_form")
  expect_error(datom_store_s3_creds(credentials = function(x, y = 1) list()),
               class = "datom_store_credentials_form")
  expect_no_error(datom_store_s3("b", credentials = function(profile = "x") list(),
                                 validate = FALSE))
  expect_no_error(datom_store_s3("b", credentials = function(...) list(), validate = FALSE))
  store <- datom_store_s3("b", credentials = f, validate = FALSE)
  expect_true(is.character(store$cred_id) && nzchar(store$cred_id))
  expect_identical(store$credentials, f)
  expect_null(store$access_key)
  expect_null(store$secret_key)
})
test_that("datom_store_s3_creds() takes a credential function or keys, and never calls it (s3cf AC1, AC5)", {
  f <- cr_fn()
  expect_error(datom_store_s3_creds(credentials = f$fn, access_key = "A", secret_key = "S"),
               class = "datom_store_credentials_form")
  expect_error(datom_store_s3_creds(), class = "datom_store_credentials_form")
  creds <- datom_store_s3_creds(credentials = f$fn)
  expect_true(nzchar(creds$cred_id))
  expect_null(creds$access_key)
  expect_identical(f$calls(), 0L)
})
test_that("a function-built store and connection print that credentials come from a function", {
  cr_fake_clients()
  store <- cr_store(cr_fn()$fn)
  out <- cli::cli_fmt(print(store))
  expect_true(any(grepl("Credentials: from a function", out, fixed = TRUE)))
  expect_false(any(grepl("Access key", out, fixed = TRUE)))
  out <- cli::cli_fmt(print(datom_store_s3_creds(credentials = cr_fn()$fn)))
  expect_true(any(grepl("Credentials: from a function", out, fixed = TRUE)))
  out <- cli::cli_fmt(print(cr_conn(store)))
  expect_true(any(grepl("Credentials (data): from a function", out, fixed = TRUE)))
  gov <- datom_store_s3(bucket = "g", credentials = cr_fn()$fn, validate = FALSE)
  out <- cli::cli_fmt(print(cr_conn(store, gov_store = gov)))
  expect_true(any(grepl("Credentials (data and governance): from a function", out,
                        fixed = TRUE)))
  keys <- datom_store_s3(bucket = "k", access_key = "A", secret_key = "S", validate = FALSE)
  out <- cli::cli_fmt(print(cr_conn(keys, gov_store = gov)))
  expect_true(any(grepl("Credentials (governance): from a function", out, fixed = TRUE)))
  out <- cli::cli_fmt(print(cr_conn(keys)))
  expect_false(any(grepl("from a function", out, fixed = TRUE)))
})
test_that("each store gets its own id, and ids are unique", {
  f <- cr_fn()$fn
  ids <- vapply(1:50, function(i) cr_store(f)$cred_id, character(1))
  expect_length(unique(ids), 50L)
  expect_match(ids[[1L]], paste0("-", Sys.getpid(), "-"), fixed = TRUE)
})
# --- what the function returns (R2.4, R2.5) ---------------------------------------
cr_ok <- list(access_key = "AKIDOK", secret_key = "sk")
cr_invalid <- function(x) {
  err <- expect_error(.datom_check_cred_result(x), class = "datom_credentials_invalid")
  expect_s3_class(err, "datom_credentials_error")
  cli::ansi_strip(conditionMessage(err))
}
test_that("a result that is not a named list is refused (s3cf AC2)", {
  expect_match(cr_invalid("AKIDOK"), "named list")
  expect_match(cr_invalid(list("AKIDOK", "sk")), "named list")
  expect_match(cr_invalid(NULL), "named list")
})
test_that("a missing or empty key is refused, naming the field and never the value (s3cf AC2)", {
  expect_match(cr_invalid(list(secret_key = "sk-SECRET")), "access_key.{0,3} is missing")
  expect_match(cr_invalid(list(access_key = "AKIDOK")), "secret_key.{0,3} is missing")
  msg <- cr_invalid(list(access_key = "", secret_key = "sk-SECRET"))
  expect_match(msg, "access_key")
  expect_false(grepl("sk-SECRET", msg, fixed = TRUE))
  msg <- cr_invalid(list(access_key = c("A", "B"), secret_key = "sk-SECRET"))
  expect_match(msg, "access_key")
  expect_match(cr_invalid(list(access_key = "AKIDOK", secret_key = NA_character_)), "secret_key")
})
test_that("a session_token that is not a non-empty string is refused (s3cf AC2)", {
  msg <- cr_invalid(c(cr_ok, list(session_token = 98765)))
  expect_match(msg, "session_token")
  expect_false(grepl("98765", msg, fixed = TRUE))
  expect_match(cr_invalid(c(cr_ok, list(session_token = ""))), "session_token")
})
test_that("an expiration that is unreadable, a bare number, or has no time zone is refused (s3cf AC2)", {
  msg <- cr_invalid(c(cr_ok, list(expiration = "tomorrow-SECRET")))
  expect_match(msg, "expiration")
  expect_false(grepl("tomorrow-SECRET", msg, fixed = TRUE))
  expect_match(cr_invalid(c(cr_ok, list(expiration = 1893456000))), "bare number")
  expect_match(cr_invalid(c(cr_ok, list(expiration = "2099-01-01T00:00:00"))), "time zone")
  expect_match(cr_invalid(c(cr_ok, list(expiration = "2099-13-45T00:00:00Z"))), "could not be read")
  expect_match(cr_invalid(c(cr_ok, list(expiration = as.POSIXct(NA)))), "expiration")
  expect_match(cr_invalid(c(cr_ok, list(expiration = TRUE))), "expiration")
})
test_that("credentials that have already expired are refused (s3cf AC2)", {
  expect_match(cr_invalid(c(cr_ok, list(expiration = Sys.time() - 1))), "already expired")
  expect_match(cr_invalid(c(cr_ok, list(expiration = "2001-01-01T00:00:00Z"))), "already expired")
})
test_that("an expiration as POSIXct or an ISO-8601 string with a time zone is read", {
  expect_null(.datom_check_cred_result(cr_ok)$expiration)
  at <- as.POSIXct("2099-06-01 12:00:00", tz = "UTC")
  expect_equal(.datom_check_cred_result(c(cr_ok, list(expiration = at)))$expiration, at)
  read <- function(s) .datom_check_cred_result(c(cr_ok, list(expiration = s)))$expiration
  expect_equal(read("2099-06-01T12:00:00Z"), at)
  expect_equal(read("2099-06-01T14:00:00+02:00"), at)
  expect_equal(read("2099-06-01T14:00:00+0200"), at)
  expect_equal(read("2099-06-01T07:00:00-05:00"), at)
  expect_equal(read("2099-06-01 12:00:00Z"), at)
  expect_equal(read("2099-06-01T12:00Z"), at)
  expect_equal(as.numeric(read("2099-06-01T12:00:00.250Z")), as.numeric(at) + 0.25)
  got <- .datom_check_cred_result(c(cr_ok, list(session_token = "tok")))
  expect_identical(got$session_token, "tok")
})
test_that("a field is read only under its exact name, never a partial match", {
  got <- .datom_check_cred_result(c(cr_ok, list(session_token_v2 = "not-a-token",
                                                expiration_at = "nonsense")))
  expect_null(got$session_token)
  expect_null(got$expiration)
})
test_that("an error from the function becomes datom_credentials_failed, the original as its parent (s3cf AC3)", {
  boom <- function() stop("sso session expired")
  err <- expect_error(.datom_cred_call(boom), class = "datom_credentials_failed")
  expect_s3_class(err, "datom_credentials_error")
  expect_identical(conditionMessage(err$parent), "sso session expired")
  # The message without its cause: R itself appends the parent's text.
  own <- gsub("\\s+", " ", cli::ansi_strip(rlang::cnd_message(err, inherit = FALSE)))
  expect_match(own, "The credential function failed.", fixed = TRUE)
  expect_match(own, "log in again (for example `aws sso login`) and re-run the command",
               fixed = TRUE)
  expect_match(own, "a re-run finishes whatever this one left unfinished", fixed = TRUE)
  expect_false(grepl("sso session expired", own, fixed = TRUE))
  expect_false(grepl("git", own, fixed = TRUE))
  # An unusable result is refused at the same call.
  expect_error(.datom_cred_call(function() list(access_key = "A")),
               class = "datom_credentials_invalid")
})
# --- when the function is called (R2.3, decision 4) -------------------------------
test_that("validate = TRUE calls the function once, and its keys serve the first request", {
  f <- cr_fn()
  seen <- cr_fake_clients()
  store <- cr_store(f$fn, validate = TRUE)
  expect_identical(f$calls(), 1L)
  expect_identical(seen$keys, "AKIDFUNC")
  client <- .datom_s3_get_client(cr_conn(store))
  expect_false(is.null(client))
  expect_identical(f$calls(), 1L)
  expect_identical(seen$keys, c("AKIDFUNC", "AKIDFUNC"))
})
test_that("validate = FALSE calls the function at the first request, not before (s3cf AC5)", {
  f <- cr_fn()
  cr_fake_clients()
  store <- cr_store(f$fn)
  conn <- cr_conn(store)
  expect_identical(f$calls(), 0L)
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 1L)
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 1L)
})
test_that("a credential failure at the bucket check reaches the caller as itself", {
  cr_fake_clients()
  expect_error(cr_store(function() stop("no session"), validate = TRUE),
               class = "datom_credentials_failed", inherit = FALSE)
})
test_that("held keys are renewed with 15 minutes or less left, and not before (R5.4, s3cf AC5)", {
  f <- cr_fn(expires_in = 3600)
  cr_fake_clients()
  conn <- cr_conn(cr_store(f$fn))
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 1L)
  cr_age_keys(conn$cred_id, 15 * 60 + 30)
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 1L)
  cr_age_keys(conn$cred_id, 15 * 60 - 1)
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 2L)
  # Renewed keys carry the function's new expiry: not due again.
  .datom_s3_get_client(conn)
  expect_identical(f$calls(), 2L)
})
test_that("keys with no expiration are fetched once and never renewed", {
  f <- cr_fn(expires_in = NULL)
  cr_fake_clients()
  conn <- cr_conn(cr_store(f$fn))
  for (i in 1:5) .datom_s3_get_client(conn)
  expect_identical(f$calls(), 1L)
})
test_that("keys returned with 15 minutes or less left are fetched before every request (FM14)", {
  f <- cr_fn(expires_in = 10 * 60)
  cr_fake_clients()
  conn <- cr_conn(cr_store(f$fn))
  for (i in 1:3) .datom_s3_get_client(conn)
  expect_identical(f$calls(), 3L)
})
test_that("a listing whose pages span the 15-minute mark calls the function again partway", {
  f <- cr_fn()
  conn <- NULL
  page <- 0L
  cr_fake_clients(list(list_objects_v2 = function(...) {
    page <<- page + 1L
    # Time passes during the first page: the keys are due before the second.
    if (page == 1L) cr_age_keys(conn$cred_id, 60)
    list(Contents = list(list(Key = paste0("k", page))),
         IsTruncated = page < 2L, NextContinuationToken = "next")
  }))
  conn <- cr_conn(cr_store(f$fn))
  keys <- .datom_s3_list_objects(conn, "x")
  expect_length(keys, 2L)
  expect_identical(f$calls(), 2L)
})
test_that("a prefix delete whose batches span the 15-minute mark calls the function again partway", {
  f <- cr_fn()
  conn <- NULL
  batches <- 0L
  cr_fake_clients(list(
    list_objects_v2 = function(...) {
      list(Contents = lapply(seq_len(1500), function(i) list(Key = paste0("k", i))),
           IsTruncated = FALSE)
    },
    delete_objects = function(...) {
      batches <<- batches + 1L
      if (batches == 1L) cr_age_keys(conn$cred_id, 60)
      list()
    }
  ))
  conn <- cr_conn(cr_store(f$fn))
  expect_identical(.datom_s3_delete_prefix(conn, "x"), 1500L)
  expect_identical(batches, 2L)
  expect_identical(f$calls(), 2L)
})
test_that("a data and a governance component built from one function each call it", {
  f <- cr_fn()
  cr_fake_clients()
  data <- cr_store(f$fn)
  gov <- datom_store_s3(bucket = "g", region = "us-east-1", credentials = f$fn,
                        validate = FALSE)
  conn <- cr_conn(data, gov_store = gov)
  expect_identical(conn$gov_cred_id, gov$cred_id)
  .datom_s3_get_client(conn)
  .datom_s3_get_client(.datom_conn_for(conn, "gov"))
  expect_identical(f$calls(), 2L)
})
# --- connections carry the id and function, never a client (R4.1) ----------------
test_that("a function-built connection carries the id and function and no client", {
  f <- cr_fn()
  data <- cr_store(f$fn)
  gov <- datom_store_s3(bucket = "g", region = "eu-west-1", credentials = f$fn,
                        validate = FALSE, endpoint = "https://gov.example.org")
  conn <- cr_conn(data, gov_store = gov)
  expect_null(conn$client)
  expect_null(conn$gov_client)
  expect_identical(conn$cred_id, data$cred_id)
  expect_identical(conn$gov_cred_id, gov$cred_id)
  g <- .datom_conn_for(conn, "gov")
  expect_identical(g$cred_id, gov$cred_id)
  expect_identical(g$credentials, f$fn)
  expect_identical(g$endpoint, "https://gov.example.org")
  expect_identical(f$calls(), 0L)
})
test_that("the governance lookup's connection carries the governance store's id and function", {
  f <- cr_fn()
  gov <- datom_store_s3(bucket = "g", region = "us-east-1", credentials = f$fn,
                        validate = FALSE)
  rc <- .datom_build_gov_resolve_conn(list(governance = gov))
  expect_null(rc$client)
  expect_identical(rc$cred_id, gov$cred_id)
  expect_identical(rc$credentials, f$fn)
})
test_that("a store rebuilt at ref.json's location keeps the store's id and function (DD1)", {
  f <- cr_fn()
  ref_location <- list(type = "s3", root = "moved", prefix = "p/", region = "eu-west-1",
                       endpoint = NULL)
  for (store_data in list(cr_store(f$fn), datom_store_s3_creds(credentials = f$fn))) {
    rebuilt <- .datom_data_component_for(store_data, ref_location)
    expect_identical(rebuilt$bucket, "moved")
    expect_identical(rebuilt$region, "eu-west-1")
    expect_identical(rebuilt$cred_id, store_data$cred_id)
    expect_identical(rebuilt$credentials, f$fn)
    expect_null(rebuilt$access_key)
  }
  expect_identical(f$calls(), 0L)
})
test_that("a function-form connection rebuilt at ref.json's location builds its client there (DD1)", {
  f <- cr_fn()
  built <- list()
  cr_fake_clients()
  local_mocked_bindings(
    .datom_s3_client = function(access_key, secret_key, region = "us-east-1",
                                endpoint = NULL, session_token = NULL) {
      built[[length(built) + 1L]] <<- list(region = region, endpoint = endpoint)
      list(head_object = function(...) list())
    }
  )
  ref_location <- list(type = "s3", root = "moved", prefix = "p/", region = "eu-north-1",
                       endpoint = "https://moved.example.org")
  store <- cr_store(f$fn)
  conn <- cr_conn(.datom_data_component_for(store, ref_location))
  .datom_s3_get_client(conn)
  expect_identical(built, list(list(region = "eu-north-1",
                                    endpoint = "https://moved.example.org")))
  expect_identical(f$calls(), 1L)
})
test_that("the README snippet shows credentials = my_credentials for a function-built store", {
  s3 <- .datom_store_constructor_snippet(cr_store(cr_fn()$fn, endpoint = "https://m.example.org"))
  expect_identical(
    s3,
    'datom_store_s3("b", NULL, "us-east-1", credentials = my_credentials, endpoint = "https://m.example.org")'
  )
  creds <- .datom_store_constructor_snippet(datom_store_s3_creds(credentials = cr_fn()$fn))
  expect_identical(creds, "datom_store_s3_creds(credentials = my_credentials)")
  # The README shows code a teammate can paste: it must parse.
  expect_no_error(parse(text = s3))
  expect_no_error(parse(text = creds))
})
# --- nothing ambient signs a request (R3.1-R3.3, R5.2) ----------------------------
# Wrong credentials in every source paws reads: the environment and stand-in
# ~/.aws files. Requests are caught at paws's HTTP step, signed and not sent.
cr_plant_ambient <- function(env = parent.frame()) {
  home <- withr::local_tempdir(.local_envir = env)
  aws <- fs::path(home, ".aws")
  fs::dir_create(aws)
  writeLines(c("[default]", "aws_access_key_id = AKIDFILE",
               "aws_secret_access_key = filesecret"), fs::path(aws, "credentials"))
  writeLines(c("[default]", "region = us-east-1",
               "[profile other]", "aws_access_key_id = AKIDPROFILE",
               "aws_secret_access_key = profilesecret"), fs::path(aws, "config"))
  withr::local_envvar(
    HOME = home,
    AWS_SHARED_CREDENTIALS_FILE = fs::path(aws, "credentials"),
    AWS_CONFIG_FILE = fs::path(aws, "config"),
    AWS_ACCESS_KEY_ID = "AKIDENV", AWS_SECRET_ACCESS_KEY = "envsecret",
    AWS_SESSION_TOKEN = "envtoken", AWS_PROFILE = "other",
    .local_envir = env
  )
}
cr_signed_by <- function(cap) {
  vapply(cap$requests, function(r) {
    auth <- r$header[["Authorization"]] %||% ""
    sub("^.*Credential=([^/]+)/.*$", "\\1", auth)
  }, character(1))
}
cr_tokens <- function(cap) {
  vapply(cap$requests, function(r) r$header[["X-Amz-Security-Token"]] %||% "", character(1))
}
test_that("only the function's keys sign requests, from every client datom builds (R5.2, s3cf AC4)", {
  cr_plant_ambient()
  local_real_s3_client_factory()
  cap <- local_capture_s3_requests()
  f <- cr_fn(expires_in = 3600, access_key = "AKIDFUNC", token = "fntoken")
  # The bucket check at construction.
  try(cr_store(f$fn, validate = TRUE), silent = TRUE)
  data <- cr_store(f$fn)
  gov <- datom_store_s3(bucket = "g", region = "us-east-1", credentials = f$fn,
                        validate = FALSE)
  conn <- cr_conn(data, gov_store = gov)
  # The data client, the governance client, the governance lookup.
  try(.datom_s3_exists(conn, "a.json"), silent = TRUE)
  try(.datom_s3_exists(.datom_conn_for(conn, "gov"), "a.json"), silent = TRUE)
  try(.datom_s3_exists(.datom_build_gov_resolve_conn(list(governance = gov)), "a.json"),
      silent = TRUE)
  # Each request reached paws's HTTP step, so none was stopped earlier.
  expect_length(cap$requests, 4L)
  expect_identical(cr_signed_by(cap), rep("AKIDFUNC", 4L))
  expect_identical(cr_tokens(cap), rep("fntoken", 4L))
})
test_that("only the store's keys sign requests when keys are passed directly (R5.2, s3cf AC4)", {
  cr_plant_ambient()
  local_real_s3_client_factory()
  cap <- local_capture_s3_requests()
  keys <- function(bucket) {
    datom_store_s3(bucket = bucket, region = "us-east-1", access_key = "AKIDSTORE",
                   secret_key = "storesecret", validate = FALSE)
  }
  try(datom_store_s3(bucket = "b", access_key = "AKIDSTORE", secret_key = "storesecret"),
      silent = TRUE)
  conn <- cr_conn(keys("b"), gov_store = keys("g"))
  try(.datom_s3_exists(conn, "a.json"), silent = TRUE)
  try(.datom_s3_exists(.datom_conn_for(conn, "gov"), "a.json"), silent = TRUE)
  try(.datom_s3_exists(.datom_build_gov_resolve_conn(list(governance = keys("g"))), "a.json"),
      silent = TRUE)
  expect_length(cap$requests, 4L)
  expect_identical(cr_signed_by(cap), rep("AKIDSTORE", 4L))
  expect_identical(cr_tokens(cap), rep("", 4L))
})
# --- no key where a saved session can write it (R4.2) -----------------------------
test_that("serialised and saved stores and connections hold no key, after requests (s3cf AC6)", {
  # Keys built at run time, read by the function from the environment, so that
  # neither the function nor this file holds them.
  marker <- paste0("AKID", format(as.numeric(Sys.time()) * 1e6, scientific = FALSE))
  token <- paste0("TOKEN", rev(strsplit(marker, "")[[1]]), collapse = "")
  withr::local_envvar(DATOM_TEST_AK = marker, DATOM_TEST_TOKEN = token)
  fn <- function() {
    list(access_key = Sys.getenv("DATOM_TEST_AK"), secret_key = "s",
         session_token = Sys.getenv("DATOM_TEST_TOKEN"),
         expiration = Sys.time() + 3600)
  }
  environment(fn) <- globalenv()
  seen <- cr_fake_clients()
  store <- datom_store(
    data = cr_store(fn, validate = TRUE),
    governance = datom_store_s3(bucket = "g", credentials = fn, validate = FALSE),
    validate = FALSE
  )
  conn <- cr_conn(store$data, gov_store = store$governance)
  .datom_s3_get_client(conn)
  .datom_s3_get_client(.datom_conn_for(conn, "gov"))
  expect_true(marker %in% seen$keys)
  holds <- function(bytes, s) length(grepRaw(s, bytes, fixed = TRUE)) > 0L
  for (obj in list(store, conn)) {
    bytes <- serialize(obj, NULL)
    expect_false(holds(bytes, marker))
    expect_false(holds(bytes, token))
  }
  rdata <- withr::local_tempfile(fileext = ".RData")
  save(store, conn, file = rdata, compress = FALSE)
  bytes <- readBin(rdata, "raw", n = file.size(rdata))
  expect_false(holds(bytes, marker))
  expect_false(holds(bytes, token))
})
# --- a fresh R process calls the function once (R4.1, R4.3) -----------------------
test_that("a connection loaded in a fresh R process calls the function once there (s3cf AC6)", {
  skip_on_cran()
  skip_if_not_installed("callr")
  skip_if_not_installed("pkgload")
  calls_file <- withr::local_tempfile(fileext = ".txt")
  conn_file <- withr::local_tempfile(fileext = ".rds")
  withr::local_envvar(DATOM_TEST_CALLS = calls_file)
  fn <- function() {
    cat("call\n", file = Sys.getenv("DATOM_TEST_CALLS"), append = TRUE)
    list(access_key = "AKIDWORKER", secret_key = "s", expiration = Sys.time() + 3600)
  }
  environment(fn) <- globalenv()
  cr_fake_clients()
  conn <- cr_conn(cr_store(fn))
  .datom_s3_get_client(conn)
  expect_length(readLines(calls_file), 1L)
  saveRDS(conn, conn_file)
  dev_root <- if (pkgload::is_dev_package("datom")) {
    normalizePath(pkgload::pkg_path(testthat::test_path()))
  }
  out <- callr::r(
    function(dev_root, conn_file) {
      if (is.null(dev_root)) {
        loadNamespace("datom")
      } else {
        pkgload::load_all(dev_root, quiet = TRUE, export_all = FALSE)
      }
      ns <- asNamespace("datom")
      stopifnot("credentials" %in% names(formals(ns$datom_store_s3)))
      conn <- readRDS(conn_file)
      a <- ns$.datom_s3_get_client(conn)
      b <- ns$.datom_s3_get_client(conn)
      c(is.function(a$head_object), is.function(b$head_object))
    },
    args = list(dev_root = dev_root, conn_file = conn_file),
    env = c(callr::rcmd_safe_env(), DATOM_TEST_CALLS = calls_file)
  )
  expect_identical(out, c(TRUE, TRUE))
  # One call in this process, one in the fresh one.
  expect_length(readLines(calls_file), 2L)
})
