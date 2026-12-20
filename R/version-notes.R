# Notes recorded on version-history entries, shown by datom_read() (#165).
#
# A later feature (GDPR support, #164) may change the stored bytes behind a
# version without changing its version id. It will say so in a note: an entry of
# `version_history.json` may carry `notes`, an array of objects, each with a
# `text` string. Readers have no version floor, so a reader shows notes only if
# it already knows how; this is that knowing, added before anything writes one.
#
# Notes belong to a data file, not to one entry: a read shows the notes of every
# history entry whose `data_sha` is the one read, since a metadata-only change
# records a new version on the same file and a writer does not copy notes onto it.
#
# The text is data. Anyone who can push to the repo can write a note, so it is
# never a cli or glue template, and nothing that can act on a terminal reaches
# it: every control character and bidi control becomes a space. The same rule,
# steps and output are pinned for every reader by the shared reader cases
# (tests/testthat/fixtures/reader-cases/, the "Notes" section of their README).
#
# Reads limp: a malformed `notes` value is skipped, never an error or a warning.

# Display caps (decision 6): about five terminal lines per note, and enough
# notes to explain a version without flooding every read. Not a limit on what
# can be stored; the full text stays in version_history.json.
.datom_note_max_chars <- 500L
.datom_note_max_count <- 10L

#' The Lines to Show for the Notes on One Data File
#'
#' Pure: no I/O. Steps, in this order (R9.5): gather the notes of every entry
#' whose `data_sha` matches; keep a note only when it is a JSON object whose
#' `text` is one string; clean the text (a text not valid UTF-8 becomes empty);
#' skip it when empty; cut it to 500 code points; remove duplicate printed lines,
#' keeping the first; show at most 10, then a line saying how many more.
#'
#' In R a JSON array and a JSON object both arrive as lists (datom reads JSON
#' with `simplifyVector = FALSE`); only the names tell them apart. So `notes`
#' must be an unnamed list and each note a named one, which is the split a
#' reader in another language makes between a list and a dict.
#'
#' @param history The version history, as read (a list of entries).
#' @param data_sha The data file being read.
#' @return A list: `notes`, the note lines (without their leading `  - `), and
#'   `more`, the number left out; `notes` is empty when there are none.
#' @keywords internal
.datom_version_note_lines <- function(history, data_sha) {
  none <- list(notes = character(), more = 0L)
  if (!is.list(history) || !.datom_is_text_scalar(data_sha)) return(none)
  is_array <- function(x) is.list(x) && is.null(names(x))
  is_object <- function(x) is.list(x) && !is.null(names(x))
  texts <- unlist(lapply(history, function(entry) {
    if (!is_object(entry) || !identical(entry[["data_sha"]], data_sha)) return(NULL)
    notes <- entry[["notes"]]
    if (!is_array(notes)) return(NULL)
    unlist(lapply(notes, function(note) {
      # An unnamed list has no element `text` (`[["text"]]` is NULL), so the
      # text check below would skip it anyway; kept so the rule reads as the one
      # other readers apply (an array is not a note), and no test can tell.
      if (!is_object(note)) return(NULL)
      text <- note[["text"]]
      if (is.character(text) && length(text) == 1L && !is.na(text)) text else NULL
    }))
  }))
  if (length(texts) == 0L) return(none)
  lines <- .datom_clean_note_text(texts)
  lines <- lines[nzchar(lines)]
  long <- nchar(lines, type = "chars") > .datom_note_max_chars
  lines[long] <- paste0(substr(lines[long], 1L, .datom_note_max_chars), " ... [truncated]")
  lines <- unique(lines)
  more <- max(0L, length(lines) - .datom_note_max_count)
  list(notes = utils::head(lines, .datom_note_max_count), more = more)
}

#' Clean a Note's Text So It Is Safe to Print
#'
#' One rule, the same in every reader (decisions 21, 26): every Unicode `Cc`
#' character (newline, tab, ESC and the C1 range included) and every bidi
#' control (U+202A-U+202E, U+2066-U+2069) becomes a space; then runs of U+0020
#' collapse to one and both ends are trimmed of U+0020 only. A no-break or other
#' Unicode space is kept as it is. There is no separate ANSI step: once ESC and
#' U+009B are gone nothing can act on the terminal, and what is left of an
#' escape sequence shows as text.
#'
#' Before all that, a text ends at its first U+0000 (decision 38). There is no
#' code step for it: an R string cannot hold the character, and jsonlite ends
#' the string when it reads an escaped `\u0000`. Other readers cut there
#' themselves. A test reads a stored history holding the escape, so a jsonlite
#' that kept or replaced the character would fail it.
#'
#' The bidi range is written with R's `\u` escapes, never PCRE's `\x{...}`: when
#' the pattern and the text are both plain ASCII, R compiles the pattern byte by
#' byte and `\x{202A}` above 255 fails to compile (review of the design at
#' `91b8a41`, point 1). With `\u` the pattern is UTF-8 whatever the text is.
#'
#' @param x Character vector.
#' @return `x`, cleaned; `""` for a text that is not valid UTF-8.
#' @keywords internal
.datom_clean_note_text <- function(x) {
  # A text that is not valid UTF-8 once converted becomes empty, so the caller
  # skips it (decision 39): JSON allows an unpaired surrogate escape such as
  # `\udc00`, which jsonlite reads as bytes that are not UTF-8, and the regex
  # below would stop the read on them. Converted first, since validUTF8()
  # checks bytes and a text marked latin1 is fine once converted.
  x <- enc2utf8(x)
  x[!validUTF8(x)] <- ""
  x <- gsub("[\\p{Cc}\u202A-\u202E\u2066-\u2069]", " ", x, perl = TRUE)
  x <- gsub(" +", " ", x)
  trimws(x, whitespace = " ")
}

#' Show the Notes on the Version Read, as One Message
#'
#' One message condition of class `datom_version_note`, built in base R so that
#' no cli or glue formatting ever sees the note text. Its message is the header
#' line, one line per note after `  - `, and `  ... and N more` when some were
#' left out; its `notes` field holds the note lines. Callers silence it with
#' `suppressMessages()` or catch it by class.
#'
#' @param name The table name, as the caller passed it.
#' @param version The version read, or `NULL` when it cannot be worked out;
#'   the header leaves out a version that is not text or not valid UTF-8.
#' @param lines The value of [.datom_version_note_lines()].
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_show_version_notes <- function(name, version, lines) {
  if (length(lines$notes) == 0L) return(invisible(NULL))
  # A version that is not valid UTF-8 cannot be cut to 8 characters, so it
  # gets the header of a version that cannot be worked out. datom_read() never
  # passes one (it passes a resolved version id); P7 does, and the function must
  # not fail on any input (decision 39).
  header <- if (.datom_is_text_scalar(version) && validUTF8(version)) {
    sprintf("Notes on %s, version %s:", name, substr(version, 1L, 8L))
  } else {
    sprintf("Notes on %s:", name)
  }
  more <- if (lines$more > 0L) sprintf("  ... and %d more", lines$more) else character()
  text <- paste(c(header, paste0("  - ", lines$notes), more), collapse = "\n")
  message(structure(
    class = c("datom_version_note", "message", "condition"),
    list(message = paste0(text, "\n"), call = NULL, notes = lines$notes)
  ))
  invisible(NULL)
}
