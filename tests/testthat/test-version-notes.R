# Notes on version-history entries, shown by datom_read() (#165; spec
# publish-branch-and-notes, task 7). A note is data written by anyone who can
# push, so it is cleaned before it is shown and never used as a template.

# --- fixtures -------------------------------------------------------------------

# A table `dm` with three versions: v1 and v2 share one data file (v2 changes
# only custom metadata), v3 has another.
vn_project <- function(env = parent.frame()) {
  fx <- local_interrupt_project(env = env)
  df <- data.frame(id = 1:3, val = c("a", "b", "c"), stringsAsFactors = FALSE)
  w <- function(...) suppressMessages(datom_write(fx$conn, name = "dm", ...))
  fx$v1 <- w(data = df)$metadata_sha
  fx$v2 <- w(data = df, metadata = list(label = "relabelled"))$metadata_sha
  fx$v3 <- w(data = data.frame(id = 1:5, val = letters[1:5], stringsAsFactors = FALSE))$metadata_sha
  fx
}

# Set `notes` on the stored history entry of each named version (a list of
# version = notes value), as a later feature would.
vn_set_notes <- function(fx, by_version) {
  key <- .datom_artifact_meta_key("dm", "version_history")
  history <- .datom_storage_read_json(fx$conn, key)
  for (v in names(by_version)) {
    i <- which(vapply(history, function(e) identical(e$version, v), logical(1)))
    history[[i]]["notes"] <- list(by_version[[v]])
  }
  .datom_storage_write_json(fx$conn, key, history)
}

vn_note <- function(text) list(text = text)

# Read and return the note condition (NULL when none), the data read too.
vn_read <- function(fx, version = NULL) {
  got <- NULL
  data <- withCallingHandlers(
    datom_read(fx$reader, "dm", version = version),
    datom_version_note = function(m) {
      got <<- m
      invokeRestart("muffleMessage")
    }
  )
  list(note = got, data = data)
}

vn_lines <- function(note) strsplit(sub("\n$", "", conditionMessage(note)), "\n", fixed = TRUE)[[1]]

# --- which notes a read shows (#165's tests; AC9) ----------------------------------

test_that("a note on the version read is shown, for the current version and for version = (AC9)", {
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(list(list(vn_note("Rows erased under request 123."))), fx$v3))
  r <- vn_read(fx)
  expect_s3_class(r$note, "datom_version_note")
  expect_identical(vn_lines(r$note),
                   c(sprintf("Notes on dm, version %s:", substr(fx$v3, 1, 8)),
                     "  - Rows erased under request 123."))
  expect_identical(nrow(r$data), 5L)
  expect_identical(vn_lines(vn_read(fx, version = fx$v3)$note)[2], "  - Rows erased under request 123.")
})

test_that("a note on another entry with the same data file is shown; one with a different file is not (AC9)", {
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(list(list(vn_note("on v1"))), fx$v1))
  r <- vn_read(fx, version = fx$v2)
  expect_identical(vn_lines(r$note)[-1], "  - on v1")
  expect_null(vn_read(fx)$note)  # v3 is another data file
})

test_that("the same text on two entries is shown once (R9.5)", {
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(
    list(list(vn_note("same"), vn_note("only on v2")), list(vn_note("same"))),
    c(fx$v2, fx$v1)
  ))
  expect_identical(vn_lines(vn_read(fx, version = fx$v1)$note)[-1],
                   c("  - same", "  - only on v2"))
})

test_that("no notes means no message (AC9)", {
  fx <- vn_project()
  expect_null(vn_read(fx)$note)
  expect_null(vn_read(fx, version = fx$v1)$note)
})

test_that("a malformed notes value never fails or warns a read (AC10, R8.4)", {
  fx <- vn_project()
  for (bad in list("a string", list(k = list(text = "an object, not an array")),
                   list("a bare string"), list(list(txt = "no text")), list(list(text = 1)),
                   list(list(text = list("a", "b"))), list(list(text = "\033\001\t\n")), 7)) {
    vn_set_notes(fx, stats::setNames(list(bad), fx$v3))
    expect_no_warning(r <- vn_read(fx))
    expect_null(r$note)
    expect_identical(nrow(r$data), 5L)
  }
})

test_that("text with braces and escapes prints literally, every control character a space (AC11)", {
  fx <- vn_project()
  esc <- intToUtf8(27)
  text <- paste0("{x} {.val y} ", esc, "[31mred", esc, "[0m ", "\u009b31m end\u202Eback", "\nnext\ttab")
  vn_set_notes(fx, stats::setNames(list(list(vn_note(text))), fx$v3))
  line <- vn_lines(vn_read(fx)$note)[2]
  expect_identical(line, "  - {x} {.val y} [31mred [0m 31m end back next tab")
  expect_false(grepl("[\001-\037\177]", line, perl = TRUE))
})

test_that("a note ends at its first U+0000, as every reader shows it (decision 38)", {
  # R strings cannot hold U+0000, so the escape is written into the stored JSON
  # text itself, the way another tool could write it.
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(list(list(vn_note("Rows erased@NUL@ -- do not use v2"),
                                             vn_note("@NUL@hidden"))), fx$v3))
  path <- .datom_local_path(fx$conn, .datom_artifact_meta_key("dm", "version_history"))
  text <- readLines(path, warn = FALSE)
  writeLines(gsub("@NUL@", "\\u0000", text, fixed = TRUE), path)
  expect_true(any(grepl("\\u0000", readLines(path, warn = FALSE), fixed = TRUE)))
  # The first note shows up to the escape; the second is empty, so skipped.
  expect_identical(vn_lines(vn_read(fx)$note)[-1], "  - Rows erased")
})

test_that("a note that is not valid UTF-8 once read is skipped, and the read goes on (decision 39)", {
  # JSON allows a lone low surrogate escape; jsonlite reads it as bytes that are
  # not UTF-8. Written into the stored JSON text, as for U+0000 above.
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(list(list(vn_note("before"), vn_note("a@LOW@b"),
                                             vn_note("after"))), fx$v3))
  path <- .datom_local_path(fx$conn, .datom_artifact_meta_key("dm", "version_history"))
  text <- readLines(path, warn = FALSE)
  writeLines(gsub("@LOW@", "\\udc00", text, fixed = TRUE), path)
  expect_true(any(grepl("\\udc00", readLines(path, warn = FALSE), fixed = TRUE)))
  expect_no_warning(r <- vn_read(fx))
  expect_identical(vn_lines(r$note)[-1], c("  - before", "  - after"))
  expect_identical(nrow(r$data), 5L)
})

test_that("a latin1 text is still shown once converted (decision 39)", {
  x <- "caf\xe9"
  Encoding(x) <- "latin1"
  h <- list(list(data_sha = "d", notes = list(vn_note(x))))
  expect_identical(.datom_version_note_lines(h, "d")$notes, "caf\u00e9")
})

test_that("the note condition carries its lines and can be silenced (R9.1)", {
  fx <- vn_project()
  vn_set_notes(fx, stats::setNames(list(list(vn_note("a"), vn_note("b"))), fx$v3))
  r <- vn_read(fx)
  expect_identical(r$note$notes, c("a", "b"))
  expect_null(conditionCall(r$note))
  expect_silent(suppressMessages(datom_read(fx$reader, "dm")))
})

# A later write keeping `notes` on older entries (R10.2) is the forward-
# compatibility test "an unplaceable field on a version-history entry survives
# a later write (AC34)" in test-forward-compat.R, which names `notes`. A note
# written into storage's copy of the history alone does not survive the next
# write, which uploads the clone's history: storage's copy is derived from git's.

# --- the steps, one at a time (R9.3-R9.5; decisions 21, 22, 26) ---------------------

vn_hist <- function(...) {
  entries <- list(...)
  lapply(entries, function(n) list(version = "v", data_sha = "d", notes = n))
}

test_that("a plain-ASCII note is cleaned without error (review of the design, point 1)", {
  expect_identical(.datom_clean_note_text("plain ascii note"), "plain ascii note")
  expect_identical(.datom_clean_note_text(c("tab\there", "a\nb")), c("tab here", "a b"))
  expect_identical(.datom_version_note_lines(vn_hist(list(vn_note("plain"))), "d")$notes, "plain")
})

test_that("only U+0020 collapses and trims; a no-break space is kept (decision 26)", {
  nbsp <- "\u00a0"
  expect_identical(.datom_clean_note_text(paste0("  a   b  ")), "a b")
  expect_identical(.datom_clean_note_text(paste0(nbsp, "a", nbsp, nbsp, "b ")),
                   paste0(nbsp, "a", nbsp, nbsp, "b"))
})

test_that("every Cc character and bidi control becomes a space (R9.3)", {
  cc <- c(intToUtf8(1:31, multiple = TRUE), "\177", intToUtf8(0x80:0x9f, multiple = TRUE))
  bidi <- intToUtf8(c(0x202a:0x202e, 0x2066:0x2069), multiple = TRUE)
  for (ch in c(cc, bidi)) {
    expect_identical(.datom_clean_note_text(paste0("a", ch, "b")), "a b", info = utf8ToInt(ch))
  }
})

test_that("a note empty after cleaning is skipped (R9.5)", {
  out <- .datom_version_note_lines(vn_hist(list(vn_note("\t\n "), vn_note("kept"))), "d")
  expect_identical(out$notes, "kept")
})

test_that("a note is cut at 500 code points, and duplicates compare the printed line (decision 26)", {
  exact <- strrep("\u00e9", 500)
  longer <- paste0(exact, "xyz")
  out <- .datom_version_note_lines(vn_hist(list(vn_note(exact), vn_note(longer), vn_note(longer))), "d")
  expect_identical(out$notes, c(exact, paste0(exact, " ... [truncated]")))
  expect_identical(nchar(out$notes[1], type = "chars"), 500L)
  # Two notes that differ only after code point 500 print the same, so show once.
  out <- .datom_version_note_lines(vn_hist(list(vn_note(paste0(exact, "a")), vn_note(paste0(exact, "b")))), "d")
  expect_length(out$notes, 1L)
})

test_that("at most ten notes are shown, counted after duplicates are removed (R9.5)", {
  notes <- c(lapply(1:12, function(i) vn_note(paste("note", i))), list(vn_note("note 1")))
  out <- .datom_version_note_lines(vn_hist(notes), "d")
  expect_identical(out$notes, paste("note", 1:10))
  expect_identical(out$more, 2L)
})

test_that("the message has the header, the notes, and the count of the rest (R9.4)", {
  got <- NULL
  withCallingHandlers(
    .datom_show_version_notes("dm", strrep("a", 64),
                              list(notes = c("one", "two"), more = 3L)),
    datom_version_note = function(m) { got <<- m; invokeRestart("muffleMessage") }
  )
  expect_identical(vn_lines(got),
                   c("Notes on dm, version aaaaaaaa:", "  - one", "  - two", "  ... and 3 more"))
  withCallingHandlers(
    .datom_show_version_notes("dm", NULL, list(notes = "one", more = 0L)),
    datom_version_note = function(m) { got <<- m; invokeRestart("muffleMessage") }
  )
  expect_identical(vn_lines(got), c("Notes on dm:", "  - one"))
  expect_silent(.datom_show_version_notes("dm", "v", list(notes = character(), more = 0L)))
})

test_that("arrays and objects are told apart at both levels (review of the design, point 2)", {
  as_json <- function(s) jsonlite::fromJSON(s, simplifyVector = FALSE)
  entry <- function(notes_json) list(list(data_sha = "d", notes = as_json(notes_json)))
  expect_identical(.datom_version_note_lines(entry('[{"text":"a"}]'), "d")$notes, "a")
  expect_length(.datom_version_note_lines(entry('{"k":{"text":"a"}}'), "d")$notes, 0L)
  expect_length(.datom_version_note_lines(entry('[["a"]]'), "d")$notes, 0L)
  expect_length(.datom_version_note_lines(entry('[]'), "d")$notes, 0L)
  expect_length(.datom_version_note_lines(entry('{}'), "d")$notes, 0L)
  expect_identical(.datom_version_note_lines(entry('[{"text":"a","date":"2027-01-01"}]'), "d")$notes, "a")
})

test_that("a text that is not one string is skipped, whatever made the history (R8.4)", {
  # JSON cannot hold these as a note's text (an array arrives as a list, null as
  # nothing), but a history built in R can, and the rule is the same.
  h <- vn_hist(list(list(text = NA_character_), list(text = c("a", "b")), vn_note("kept")))
  expect_identical(.datom_version_note_lines(h, "d")$notes, "kept")
})

test_that("only entries with the data file read are gathered, in history order (R8.2, R9.6)", {
  h <- list(list(data_sha = "x", notes = list(vn_note("other file"))),
            list(data_sha = "d", notes = list(vn_note("first"), vn_note("second"))),
            list(data_sha = "d", notes = list(vn_note("third"))))
  expect_identical(.datom_version_note_lines(h, "d")$notes, c("first", "second", "third"))
})

test_that("the notes code never errors, whatever the history holds (P7)", {
  set.seed(165)
  atoms <- list(NULL, NA, NA_character_, TRUE, 1L, 2.5, "", "d", "text",
                paste0("\u00e9\u202e", intToUtf8(27)),
                character(0), c("a", "b"), list(), letters,
                # Not valid UTF-8, as jsonlite reads a lone low surrogate escape.
                `Encoding<-`(rawToChar(as.raw(c(0x61, 0xed, 0xb0, 0x80))), "UTF-8"))
  pick <- function() atoms[[sample.int(length(atoms), 1L)]]
  gen <- function(depth) {
    if (depth == 0L || stats::runif(1) < 0.3) return(pick())
    n <- sample(0:3, 1L)
    out <- lapply(seq_len(n), function(i) gen(depth - 1L))
    if (n > 0L && stats::runif(1) < 0.5) {
      names(out) <- sample(c("text", "notes", "data_sha", "k", ""), n, replace = TRUE)
    }
    out
  }
  for (i in seq_len(400)) {
    h <- gen(4L)
    sha <- if (stats::runif(1) < 0.5) "d" else pick()
    expect_no_error(.datom_version_note_lines(h, sha))
    # The random histories above almost never hold a note that is shown, so a
    # well-formed one, with generated texts and a generated version, runs the
    # code that builds the message (review of task 7, nit).
    h <- list(list(data_sha = "d",
                   notes = lapply(seq_len(sample(0:12, 1L)), function(j) list(text = pick()))))
    expect_no_error(lines <- .datom_version_note_lines(h, "d"))
    expect_no_error(suppressMessages(.datom_show_version_notes("dm", pick(), lines)))
    expect_no_error(.datom_clean_note_text(as.character(unlist(pick()))))
  }
})
