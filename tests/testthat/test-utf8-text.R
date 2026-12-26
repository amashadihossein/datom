# Text R cannot turn into UTF-8 is refused, naming its place, with nothing
# changed; all other text is stored as given, whatever the session's locale
# (R12). The git identity is never refused (R12.10).
#
# Metadata values and names are refused where their check is written, so only
# their storing is tested here.

# "caf" and an e-acute, spelled four ways. Unmarked bytes are what read.csv()
# and a script typed in a plain session give.
cafe <- "caf\u00e9"
latin1_bytes <- function() rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xe9)))
utf8_bytes <- function() rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xc3, 0xa9)))
latin1_marked <- function() {
  x <- latin1_bytes()
  Encoding(x) <- "latin1"
  x
}

# A session without a UTF-8 locale: a bare container, a cron job.
local_c_locale <- function(env = parent.frame()) {
  withr::local_locale(c(LC_CTYPE = "C"), .local_envir = env)
}

bytes_of <- function(x) paste(as.character(charToRaw(x)), collapse = "")

# Whether a file holds `text` as its UTF-8 bytes.
file_holds <- function(path, text) {
  content <- readBin(path, "raw", file.size(path))
  length(grepRaw(charToRaw(enc2utf8(text)), content, fixed = TRUE)) > 0L
}

stored_file <- function(fx, pattern) {
  files <- list.files(file.path(fx$root, "storage"), recursive = TRUE,
                      all.files = TRUE, full.names = TRUE)
  files[grepl(pattern, files)][[1L]]
}

# `expr` is refused as text, naming `place`, and neither the clone nor storage
# changes.
expect_text_refused <- function(fx, expr, place) {
  before <- list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx))
  err <- testthat::expect_error(expr, class = "datom_text_not_utf8")
  testthat::expect_match(cli::ansi_strip(conditionMessage(err)), place, fixed = TRUE,
                         label = place)
  testthat::expect_identical(
    list(clone = snapshot_clone(fx$repo), storage = snapshot_storage(fx)), before,
    label = paste("state after refusing", place)
  )
}

# --- The test itself ----------------------------------------------------------

test_that("only text R cannot turn into UTF-8 counts as lost", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  marked_bytes <- latin1_bytes()
  Encoding(marked_bytes) <- "bytes"
  wrongly_marked <- latin1_bytes()
  Encoding(wrongly_marked) <- "UTF-8"
  x <- c("a", NA, cafe, latin1_marked(), utf8_bytes(), latin1_bytes(), marked_bytes, wrongly_marked)

  expect_identical(.datom_text_lost(x), c(FALSE, FALSE, FALSE, FALSE, FALSE, TRUE, TRUE, TRUE))
  withr::with_locale(c(LC_CTYPE = "C"), {
    # Unmarked bytes cannot be read as anything here.
    expect_identical(.datom_text_lost(x), c(FALSE, FALSE, FALSE, FALSE, TRUE, TRUE, TRUE, TRUE))
  })
  expect_identical(.datom_text_lost(factor("a", levels = c("a", latin1_bytes()))),
                   c(FALSE, TRUE))
  expect_false(any(.datom_text_lost(1:3)))
  expect_false(any(.datom_text_lost(NULL)))
})

test_that("the way out depends on the session's locale", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  expect_match(.datom_text_way_out(), "fileEncoding", fixed = TRUE)
  withr::with_locale(c(LC_CTYPE = "C"), {
    expect_match(.datom_text_way_out(), "restart R with a UTF-8 locale", fixed = TRUE)
  })
})

# --- Refused before anything changes -------------------------------------------

test_that("a table holding text that is not UTF-8 is refused, naming the place", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  fx <- local_interrupt_project()

  expect_text_refused(
    fx, datom_write(fx$conn, data.frame(v = c("ok", latin1_bytes())), "t"),
    "Column v (<character>): Row 2 holds text"
  )
  # A label no row uses is stored too.
  expect_text_refused(
    fx, datom_write(fx$conn, data.frame(v = factor("a", levels = c("a", latin1_bytes()))), "t"),
    "A label of this factor holds text"
  )
  expect_text_refused(
    fx, datom_write(fx$conn, stats::setNames(data.frame(1), latin1_bytes()), "t"),
    "Column caf<e9> (<double>): Its name holds text"
  )
})

test_that("datom_check_hashable() reports text that is not UTF-8", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  d <- data.frame(v = c("ok", latin1_bytes()), w = factor("a", levels = c("a", latin1_bytes())),
                  stringsAsFactors = FALSE)
  d$x <- 1
  names(d)[[3L]] <- latin1_bytes()
  report <- suppressMessages(datom_check_hashable(d))
  expect_match(report$recourse[[1L]], "Row 2 holds text", fixed = TRUE)
  expect_match(report$recourse[[2L]], "A label of this factor", fixed = TRUE)
  expect_match(report$recourse[[3L]], "Its name holds text", fixed = TRUE)
})

test_that("a message that is not UTF-8 is refused", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  expect_text_refused(
    fx, datom_write(fx$conn, data.frame(a = 1), "t", message = latin1_bytes()),
    "`message` holds text"
  )
})

test_that("a parent or lineage field that is not UTF-8 is refused", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  fx <- local_interrupt_project()
  parent <- list(source = "P", table = "p", version = "abc123", data_sha = "d")
  write <- function(parents) datom_write(fx$conn, data.frame(a = 1), "t", parents = parents)

  lost <- parent
  lost$source <- latin1_bytes()
  expect_text_refused(fx, write(list(lost)), "Entry 1 of `parents`: field source")

  entry <- list(project = "P", table = "p", version_sha = "v")
  lost <- parent
  lost$source_lineage <- list(c(entry, list(note = latin1_bytes())))
  expect_text_refused(fx, write(list(lost)), "Entry 1 of `source_lineage`: field note")

  lost$source_lineage <- list(stats::setNames(c(entry, "x"), c(names(entry), latin1_bytes())))
  expect_text_refused(fx, write(list(lost)), "field caf<e9> holds text")
})

test_that("set tags, member records and filters that are not UTF-8 are refused", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  fx <- local_interrupt_project(mode = "product", set = "s")
  suppressMessages(datom_write(fx$conn, data.frame(a = 1), "a"))
  version <- datom_history(fx$conn, "a")$version[[1L]]
  member <- datom_member(fx$conn, "a", version, tags = list(type = "in"))
  write <- function(members = list(member), ...) datom_write_set(fx$conn, members, ...)

  # The unreadable one goes first: R's sort refuses that order with an error of
  # its own, so the tidy step has to leave such values for the check.
  expect_text_refused(fx, write(tags = list(k = c(latin1_bytes(), "a"))), "tags$k holds text")
  expect_text_refused(fx, write(tags = list(k = list(latin1_bytes(), "a"))), "tags$k holds text")
  expect_text_refused(
    fx, write(tags = stats::setNames(list("v", "w"), c(latin1_bytes(), "a"))),
    "The key \"caf<e9>\" in tags holds text"
  )
  expect_text_refused(fx, write(message = latin1_bytes()), "`message` holds text")

  # A record built by hand, not by datom_member().
  by_hand <- list(id = member$id, tags = list(type = latin1_bytes()))
  expect_text_refused(fx, write(list(by_hand)), "members[[1]]$tags$type holds text")
  by_hand <- list(id = utils::modifyList(member$id, list(project = latin1_bytes())))
  expect_text_refused(fx, write(list(by_hand)), "id$project holds text")

  expect_text_refused(
    fx, datom_member(fx$conn, "a", version, tags = list(type = latin1_bytes())),
    "tags$type holds text"
  )
  # A filter goes through the same check: it could match no stored tag.
  suppressMessages(write(tags = list(k = "v")))
  set <- datom_get_set(fx$conn, "s")
  expect_text_refused(fx, datom_find_member(set, "a", tags = list(type = latin1_bytes())),
                      "tags$type holds text")

  # A C session cannot read unmarked text at all. Converted before the check, it
  # would be stored as "caf<c3><a9>".
  local_c_locale()
  expect_text_refused(fx, write(tags = list(k = utf8_bytes())), "tags$k holds text")
  expect_text_refused(fx, write(tags = list(k = list("a", utf8_bytes()))), "tags$k holds text")
})

test_that("datom_sync() reports a CSV that is not UTF-8, naming the column", {
  skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")
  skip_if_no_git2r()
  skip_if_not_installed("rio")
  fx <- local_interrupt_project()
  input <- file.path(fx$repo, "input_files")
  dir.create(input, showWarnings = FALSE)
  writeBin(c(charToRaw("id,dose{mg}\n1,caf"), as.raw(c(0xe9, 0x0a))),
           file.path(input, "lab.csv"))
  preview <- suppressMessages(datom_sync_manifest(fx$conn))

  err <- expect_error(
    suppressMessages(datom_sync(fx$conn, preview, continue_on_error = FALSE)),
    "Failed to sync"
  )
  expect_match(cli::ansi_strip(conditionMessage(err)),
               "Column dose{mg} (<character>): Row 1", fixed = TRUE)

  result <- suppressMessages(datom_sync(fx$conn, preview))
  expect_match(result$error, "Column dose{mg} (<character>): Row 1", fixed = TRUE)
})

# --- Stored as given, whatever the locale --------------------------------------

test_that("a C session stores accented text as given, with the same ids", {
  skip_if_no_git2r()
  # A different word in each place, so a file is searched for the one it should
  # hold.
  data <- stats::setNames(data.frame(v = "caf\u00e9"), "na\u00efve")
  metadata <- list(k = "r\u00e9sum\u00e9")
  note <- "se\u00f1or"

  write_both <- function(fx) {
    suppressMessages(datom_write(fx$conn, data, "t", metadata = metadata, message = note))
  }
  utf8 <- write_both(local_interrupt_project())

  local_c_locale()
  fx <- local_interrupt_project()
  first <- write_both(fx)
  expect_identical(first$metadata_sha, utf8$metadata_sha)
  expect_identical(first$data_sha, utf8$data_sha)

  clone <- file.path(fx$repo, "t")
  expect_true(file_holds(file.path(clone, "metadata.json"), "r\u00e9sum\u00e9"))
  expect_true(file_holds(file.path(clone, "metadata.json"), "na\u00efve"))
  expect_true(file_holds(file.path(clone, "version_history.json"), note))
  metadata_stored <- stored_file(fx, "/t/\\.metadata/metadata\\.json$")
  expect_true(file_holds(metadata_stored, "r\u00e9sum\u00e9"))
  expect_true(file_holds(metadata_stored, "na\u00efve"))
  expect_true(file_holds(stored_file(fx, "/t/\\.metadata/version_history\\.json$"), note))
  expect_identical(bytes_of(datom_read(fx$reader, "t")[[1L]]), bytes_of("caf\u00e9"))

  # An identical write is seen as unchanged.
  expect_identical(write_both(fx)$action, "none")
  # And the version is found again in git.
  expect_true(first$metadata_sha %in%
                names(.datom_git_commit_shas_by_version(fx$repo, "t")))
})

test_that("a C session stores Latin-1-marked text as UTF-8", {
  skip_if_no_git2r()
  local_c_locale()
  fx <- local_interrupt_project()
  data <- data.frame(v = latin1_marked())
  write <- function() {
    suppressMessages(datom_write(fx$conn, data, "t", metadata = list(k = latin1_marked()),
                                 message = latin1_marked()))
  }
  write()
  for (file in c("metadata.json", "version_history.json")) {
    expect_true(file_holds(file.path(fx$repo, "t", file), cafe), label = file)
  }
  expect_true(file_holds(stored_file(fx, "/t/\\.metadata/metadata\\.json$"), cafe))
  expect_identical(bytes_of(datom_read(fx$reader, "t")$v), bytes_of(cafe))
  expect_identical(write()$action, "none")
})

test_that("a C session stores set tags as given, with the same ids", {
  skip_if_no_git2r()
  write_set <- function(fx) {
    suppressMessages(datom_write(fx$conn, data.frame(a = 1), "a"))
    version <- datom_history(fx$conn, "a")$version[[1L]]
    member <- datom_member(fx$conn, "a", version, tags = list(type = cafe))
    function() {
      suppressMessages(datom_write_set(fx$conn, list(member),
                                       tags = stats::setNames(list(cafe), cafe)))
    }
  }
  utf8 <- write_set(local_interrupt_project(mode = "product", set = "s"))()

  local_c_locale()
  fx <- local_interrupt_project(mode = "product", set = "s")
  write <- write_set(fx)
  first <- write()
  expect_identical(first$metadata_sha, utf8$metadata_sha)
  expect_true(file_holds(file.path(fx$repo, "s", "set.json"), cafe))
  expect_identical(write()$action, "none")
})

test_that("a set tagged in two encodings is unchanged when written again", {
  skip_if_no_git2r()
  fx <- local_interrupt_project(mode = "product", set = "s")
  suppressMessages(datom_write(fx$conn, data.frame(a = 1), "a"))
  member <- datom_member(fx$conn, "a", datom_history(fx$conn, "a")$version[[1L]])

  # e-acute marked Latin-1 sorts after a UTF-8 e-circumflex by its one byte,
  # and before it once converted. Each tidy step gets such a pair: the values
  # of one label, the same as a list, and two label names.
  acute <- iconv("\u00e9", "UTF-8", "latin1")
  stopifnot(Encoding(acute) == "latin1")
  tags <- stats::setNames(
    list(c("\u00ea", acute), list("\u00ea", acute), "x", "y"),
    c("values", "array", "\u00ea", acute)
  )
  suppressMessages(datom_write_set(fx$conn, list(member), tags = tags))

  # The file holds them in one order, that of their UTF-8 bytes.
  stored <- jsonlite::read_json(file.path(fx$repo, "s", "set.json"))$tags
  expect_identical(names(stored), c("array", "values", "\u00e9", "\u00ea"))
  expect_identical(unlist(stored$values), c("\u00e9", "\u00ea"))
  expect_identical(unlist(stored$array), c("\u00e9", "\u00ea"))

  read <- suppressMessages(datom_get_set(fx$conn, "s"))
  again <- suppressMessages(datom_write_set(fx$conn, read))
  expect_identical(again$action, "none")
  expect_identical(nrow(datom_history(fx$conn, "s")), 1L)
})

test_that("text read back from S3 is read as UTF-8 in a C session", {
  body <- charToRaw(enc2utf8(paste0("{\"k\": \"", cafe, "\"}")))
  conn <- mock_datom_conn(list(get_object = function(Bucket, Key) list(Body = body)))
  local_c_locale()
  expect_identical(bytes_of(.datom_s3_read_json(conn, ".metadata/x.json")$k), bytes_of(cafe))
})

# --- The git identity -----------------------------------------------------------

test_that("a git name or email that is not UTF-8 counts as a missing one", {
  skip_if_no_git2r()
  local_mock_git_global(global = list())
  latin1_email <- rawToChar(as.raw(c(0x6a, 0xe9, 0x40, 0x78, 0x2e, 0x6f, 0x72, 0x67)))
  cases <- list(
    list(name = utf8_bytes(), email = "j@x.org", want = c(utf8_bytes(), "j@x.org")),
    list(name = latin1_bytes(), email = "j@x.org", want = c("datom", "j@x.org")),
    list(name = "Jo", email = latin1_email, want = c("Jo", "datom@noreply")),
    list(name = latin1_bytes(), email = latin1_email, want = c("datom", "datom@noreply"))
  )

  run <- function(case) {
    fx <- local_interrupt_project()
    repo <- git2r::repository(fx$repo)
    git2r::config(repo, user.name = case$name, user.email = case$email)
    local_identity_notice_state(shown = FALSE)
    said <- testthat::capture_messages(result <- datom_write(fx$conn, data.frame(a = 1), "t"))

    expect_identical(result$action, "full")
    want <- vapply(case$want, bytes_of, "", USE.NAMES = FALSE)
    commit <- git2r::commits(repo, n = 1L)[[1L]]$author
    expect_identical(c(bytes_of(commit$name), bytes_of(commit$email)), want)
    history <- jsonlite::read_json(file.path(fx$repo, "t", "version_history.json"))[[1L]]$author
    expect_identical(c(bytes_of(history$name), bytes_of(history$email)), want)
    expect_identical(any(grepl("so your changes will be recorded as", said, fixed = TRUE)),
                     !identical(case$want, c(case$name, case$email)))
  }

  lapply(cases, run)
  local_c_locale()
  lapply(cases, run)
})

test_that("a readable half git resolved is kept when the other is not", {
  skip_if_no_git2r()
  local_mock_git_global(global = list())
  repo <- git2r::init(withr::local_tempdir())
  # A name from a level only git reads, such as the system's.
  local_mocked_bindings(
    default_signature = function(repo, ...) {
      structure(list(name = "System User", email = latin1_bytes(),
                     when = structure(list(time = 1, offset = 0), class = "git_time")),
                class = "git_signature")
    },
    .package = "git2r"
  )
  local_identity_notice_state(shown = TRUE)
  sig <- .datom_git_signature(repo)
  expect_identical(c(sig$name, sig$email), c("System User", "datom@noreply"))
})
