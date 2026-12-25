# Custom metadata is turned into plain values or refused before anything changes
# (R3), and its numbers are written to the file exactly (R4.1-R4.3). Missing and
# non-finite values are also covered in test-read-write.R.

write_with <- function(fx, metadata) {
  suppressMessages(
    datom_write(fx$conn, data.frame(a = 1), "t", metadata = metadata)
  )
}

clone_metadata_path <- function(fx) file.path(fx$repo, "t", "metadata.json")

clone_metadata <- function(fx) jsonlite::read_json(clone_metadata_path(fx))

stored_metadata <- function(fx) {
  .datom_storage_read_json(fx$conn, .datom_artifact_meta_key("t", "metadata"))
}

stored_text <- function(fx) {
  path <- .datom_local_path(fx$conn, .datom_artifact_meta_key("t", "metadata"))
  paste(readLines(path), collapse = "\n")
}

# The version id the history records is the one both copies of the document give.
expect_one_version_id <- function(fx) {
  version <- datom_history(fx$conn, "t", short_hash = FALSE)$version[[1L]]
  testthat::expect_identical(
    .datom_compute_metadata_sha(clone_metadata(fx)), version
  )
  testthat::expect_identical(
    .datom_compute_metadata_sha(stored_metadata(fx)), version
  )
}

# A refusal's message on one line, so a match does not depend on where it wraps.
one_line <- function(err) {
  gsub("\\s+", " ", cli::ansi_strip(conditionMessage(err)))
}

bits <- function(x) writeBin(as.double(x), raw())

# --- Accepted -----------------------------------------------------------------

test_that("every accepted kind of value is written and read back as it says", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()

  write_with(fx, list(
    text = "a", number = 2.5, whole = 3L, flag = TRUE,
    date = as.Date("2026-01-02"),
    factor = factor("b", levels = c("a", "b")),
    ordered = factor("lo", levels = c("lo", "hi"), ordered = TRUE),
    vector = c(1, 2),
    named = c(low = 1, high = 2),
    named_dates = c(start = as.Date("2026-01-01")),
    named_factor = factor(c(x = "u", y = "v")),
    list = list("safety"),
    nested = list(a = list(b = c("x", "y"))),
    single = c("only"),
    empty_vector = character(), empty_list = list(),
    empty_object = stats::setNames(list(), character()),
    first_day = as.Date("1000-01-01"), last_day = as.Date("9999-12-31")
  ))

  expected <- list(
    text = "a", number = 2.5, whole = 3L, flag = TRUE,
    date = "2026-01-02",
    factor = "b",
    ordered = "lo",
    vector = list(1L, 2L),
    named = list(low = 1L, high = 2L),
    named_dates = list(start = "2026-01-01"),
    named_factor = list(x = "u", y = "v"),
    list = list("safety"),
    nested = list(a = list(b = list("x", "y"))),
    single = "only",
    empty_vector = list(), empty_list = list(),
    empty_object = stats::setNames(list(), character()),
    first_day = "1000-01-01", last_day = "9999-12-31"
  )
  expect_identical(clone_metadata(fx)$custom, expected)
  expect_identical(stored_metadata(fx)$custom, expected)
  expect_one_version_id(fx)
})

test_that("numbers read back bit for bit, from the clone and from storage", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  numbers <- c(0.05, 0.1 + 0.2, 1 / 3, pi, 4e-05, 0.00125, 1e-300,
               123456.789012345, .Machine$double.xmax, 2^-1074, 2^53, -2.5,
               100000, 1e15, 3e9)

  write_with(fx, list(x = numbers, named = c(a = pi), zero = -0))

  for (read in list(clone_metadata(fx), stored_metadata(fx))) {
    expect_identical(bits(unlist(read$custom$x)), bits(numbers))
    expect_identical(bits(read$custom$named$a), bits(pi))
  }
  text <- paste(readLines(clone_metadata_path(fx)), collapse = "\n")
  for (file in list(text, stored_text(fx))) {
    expect_match(file, "\n      0.05,", fixed = TRUE)
    expect_match(file, "\"zero\": 0\n", fixed = TRUE)
  }
  expect_one_version_id(fx)
})

test_that("the S3 writer keeps custom numbers exact too", {
  body <- NULL
  conn <- mock_datom_conn(list(put_object = function(...) {
    body <<- list(...)$Body
    list()
  }))

  .datom_s3_write_json(conn, ".metadata/x.json", list(custom = list(x = pi)))

  expect_match(rawToChar(body), "3.141592653589793", fixed = TRUE)
})

test_that("a document with no custom numbers is written as write_json() writes it", {
  documents <- list(
    list(nrow = 3L, colnames = c("a", "b"), size_bytes = 1.23456789),
    list(size_bytes = 1.23456789,
         custom = list(note = "y", flag = TRUE, n = 2L, empty = list(),
                       object = stats::setNames(list(), character())))
  )
  for (document in documents) {
    ours <- withr::local_tempfile()
    theirs <- withr::local_tempfile()
    writeLines(.datom_to_json(document), ours, useBytes = TRUE)
    jsonlite::write_json(document, theirs, auto_unbox = TRUE, pretty = TRUE)
    expect_identical(readLines(ours), readLines(theirs))
  }
})

test_that("accented custom metadata reaches the clone's file as UTF-8 in a C session", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  cafe <- "caf\u00e9"
  withr::local_locale(c(LC_CTYPE = "C"))

  write_with(fx, list(note = cafe))

  content <- readBin(clone_metadata_path(fx), "raw",
                     file.size(clone_metadata_path(fx)))
  expect_length(grepRaw(charToRaw(cafe), content, fixed = TRUE), 1L)
})

# --- Refused ------------------------------------------------------------------

test_that("every other value is refused, naming its place, with nothing written", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  write_with(fx, list(note = "first"))
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))
  after_last_day <- structure(as.numeric(as.Date("9999-12-31")) + 1,
                              class = "Date")

  case <- function(metadata, at, says) list(metadata = metadata, at = at, says = says)
  refused <- list(
    case(list(note = NULL), "metadata$note", "NULL. Leave the field out"),
    case(list(m = matrix(1)), "metadata$m", "matrix or array"),
    case(list(a = array(1:3)), "metadata$a", "matrix or array"),
    case(list(x = list(1, b = 2)), "metadata$x[[1]]", "no name"),
    case(list(x = stats::setNames(list(1, 2), c("a", NA))), "metadata$x[[2]]",
         "no name"),
    case(list(x = c(q = 1, q = 2)), "metadata$x[[2]]", "the name q again"),
    case(list(q = 1, q = 2), "metadata[[2]]", "the name q again"),
    case(list(t = as.POSIXct("2026-01-01", tz = "UTC")), "metadata$t",
         "format(x, \"%Y-%m-%dT%H:%M:%SZ\", tz = \"UTC\")"),
    case(list(t = as.POSIXlt("2026-01-01", tz = "UTC")), "metadata$t",
         "a date-time"),
    case(list(t = strptime("2026-01-01", "%Y-%m-%d", tz = "UTC")), "metadata$t",
         "a date-time"),
    case(list(v = utils::packageVersion("base")), "metadata$v",
         "numeric_version"),
    case(list(v = getRversion()), "metadata$v", "numeric_version"),
    case(list(s = structure("a", class = c("glue", "character"))), "metadata$s",
         "as.character()"),
    case(list(p = structure("x", class = c("fs_path", "character"))),
         "metadata$p", "as.character()"),
    case(list(i = I("a")), "metadata$i", "class AsIs"),
    case(list(i = I(as.Date("2026-01-01"))), "metadata$i", "class AsIs/Date"),
    case(list(i = I(factor("a"))), "metadata$i", "class AsIs/factor"),
    case(list(x = -Inf), "metadata$x", "a missing value"),
    case(list(df = data.frame(x = 1)), "metadata$df", "as.list(x)"),
    case(data.frame(x = 1), "metadata", "as.list(x)"),
    case(list(f = mean), "metadata$f", "a function"),
    case(list(z = 1i), "metadata$z", "type complex"),
    case(list(r = as.raw(1)), "metadata$r", "type raw"),
    case(list(s = quote(x)), "metadata$s", "type symbol"),
    case(list(d = as.Date("0999-12-31")), "metadata$d", "1000 to 9999"),
    case(list(d = after_last_day), "metadata$d", "1000 to 9999"),
    case(list(d = as.Date(NA)), "metadata$d", "a missing value"),
    case(list(d = structure(Inf, class = "Date")), "metadata$d",
         "a missing value"),
    case(list(f = factor(c("a", NA))), "metadata$f", "a missing value")
  )
  for (r in refused) {
    label <- paste(r$at, r$says)
    err <- expect_error(write_with(fx, r$metadata),
                        class = "datom_custom_value_unstorable", label = label)
    expect_match(one_line(err), paste0("At ", r$at, ":"), fixed = TRUE,
                 label = label)
    expect_match(one_line(err), r$says, fixed = TRUE, label = label)
  }
  expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)),
    before
  )
})

test_that("an integer64 is refused, naming library(bit64) before as.numeric()", {
  # Faked, so the test needs no bit64: the class is what is checked.
  number <- structure(2.5e-323, class = "integer64")
  err <- expect_error(.datom_plain_custom(list(n = number)),
                      class = "datom_custom_value_unstorable")
  expect_match(one_line(err), "library\\(bit64\\).*as\\.numeric\\(\\)")
})

test_that("every refused place is listed in one message", {
  err <- expect_error(
    .datom_plain_custom(list(a = NA, b = list(c = 1i, d = NULL))),
    class = "datom_custom_value_unstorable"
  )
  expect_match(one_line(err), "has 3 places", fixed = TRUE)
  for (place in c("metadata$a:", "metadata$b$c:", "metadata$b$d:")) {
    expect_match(one_line(err), place, fixed = TRUE, label = place)
  }
  expect_match(one_line(err), "Nothing was written.$")
})

test_that("a name holding braces is shown as written", {
  err <- expect_error(
    .datom_plain_custom(list(`a{b}` = list(`x{{y` = NA))),
    class = "datom_custom_value_unstorable"
  )
  expect_match(one_line(err), "At metadata$a{b}$x{{y:", fixed = TRUE)
})

test_that("a value or name that is not UTF-8 is refused, with both classes", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  lost <- rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xe9)))
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))

  cases <- list(
    list(metadata = list(k = lost), at = "At metadata$k:"),
    list(metadata = list(k = c("ok", lost)), at = "At metadata$k:"),
    list(metadata = stats::setNames(list("v"), lost), at = "At metadata[[1]]:")
  )
  for (case in cases) {
    err <- expect_error(write_with(fx, case$metadata),
                        class = "datom_text_not_utf8", label = case$at)
    expect_s3_class(err, "datom_custom_value_unstorable")
    expect_match(one_line(err), case$at, fixed = TRUE, label = case$at)
  }
  expect_match(one_line(err), "caf<e9>", fixed = TRUE)
  expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)),
    before
  )
})

# --- What used to happen, through real writes ---------------------------------
# A date-time, a strptime() value and a version number are in the refusal table
# above, which goes through datom_write().

test_that("a small number is stored as given, and changing it records a version", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()

  write_with(fx, list(alpha = 0.00004))
  expect_identical(clone_metadata(fx)$custom$alpha, 4e-05)
  expect_identical(write_with(fx, list(alpha = 0.00002))$action,
                   "metadata_only")
  write_with(fx, list(alpha = 0.00125))
  expect_identical(clone_metadata(fx)$custom$alpha, 0.00125)
})

test_that("swapping the names on a vector records a version", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()

  write_with(fx, list(cutoffs = c(low = 0.1, high = 0.9)))
  expect_identical(clone_metadata(fx)$custom$cutoffs,
                   list(low = 0.1, high = 0.9))
  expect_identical(
    write_with(fx, list(cutoffs = c(high = 0.1, low = 0.9)))$action,
    "metadata_only"
  )
})

test_that("the same custom fields in another order record nothing", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()

  write_with(fx, list(a = 1, b = list(c = 2, d = "x")))
  expect_identical(write_with(fx, list(b = list(d = "x", c = 2), a = 1))$action,
                   "none")
})

test_that("a one-element list keeps its commit when a broken upload is re-run", {
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  metadata <- list(tags = list("safety"))

  local({
    local_break_at("metadata")
    expect_error(write_with(fx, metadata), class = "datom_test_break")
  })
  write_with(fx, metadata)

  expect_identical(
    datom_history(fx$conn, "t", short_hash = FALSE)$commit_sha,
    as.character(
      git2r::revparse_single(git2r::repository(fx$repo), "HEAD")$sha
    )
  )
})
