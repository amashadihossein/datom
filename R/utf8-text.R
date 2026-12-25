# Text datom is given or reads: whether R can turn it into UTF-8, and how text
# datom did not write -- names, paths, column classes, another error's message --
# goes into a message.


#' Which Text R Cannot Turn Into UTF-8
#'
#' Asked before `enc2utf8()`, which never fails: in a session without a UTF-8
#' locale it writes text such as `<c3><a9>`, which is valid UTF-8 and would be
#' stored as if it had been given. Text is lost when it is marked `"bytes"`;
#' marked UTF-8, or unmarked in a UTF-8 session, and not valid UTF-8; or
#' unmarked in any other session and not convertible from that session's
#' encoding. Latin-1-marked text always converts.
#'
#' @param x A character vector, or a factor, whose labels are all checked, used
#'   or not.
#' @return A logical vector over `x` (over the labels, for a factor); `FALSE` for
#'   a value that is not text.
#' @keywords internal
.datom_text_lost <- function(x) {
  if (is.factor(x)) x <- levels(x)
  if (!is.character(x) || length(x) == 0L) return(FALSE)
  attributes(x) <- NULL
  mark <- Encoding(x)
  utf8 <- isTRUE(l10n_info()[["UTF-8"]])
  lost <- mark == "bytes"
  own <- mark == "UTF-8" | (utf8 & mark == "unknown")
  lost[own] <- !validUTF8(x[own])
  native <- !utf8 & mark == "unknown"
  lost[native] <- !is.na(x[native]) & .datom_native_lost(x[native])
  lost
}


#' Which Unmarked Text a Non-UTF-8 Session Cannot Convert
#'
#' The C locale covers ASCII only, and is asked about directly rather than
#' through `iconv()`, which on Windows does not refuse other bytes there.
#'
#' @param x Unmarked strings, in a session without a UTF-8 locale.
#' @return A logical vector over `x`.
#' @keywords internal
.datom_native_lost <- function(x) {
  if (Sys.getlocale("LC_CTYPE") %in% c("C", "POSIX")) {
    return(grepl("[^\\x01-\\x7F]", x, perl = TRUE, useBytes = TRUE))
  }
  is.na(iconv(x, "", "UTF-8"))
}


#' What to Do About Text R Cannot Turn Into UTF-8
#'
#' Plain text, since it also goes into [datom_check_hashable()]'s report.
#'
#' @return One sentence, which depends on the session's locale.
#' @keywords internal
.datom_text_way_out <- function() {
  if (isTRUE(l10n_info()[["UTF-8"]])) {
    paste0(
      "Give the file's encoding when reading it, e.g. ",
      "read.csv(file, fileEncoding = \"latin1\"), or convert with iconv(); ",
      "save a file datom_sync() imports as UTF-8."
    )
  } else {
    paste0(
      "This R session does not use UTF-8: restart R with a UTF-8 locale, ",
      "e.g. LANG=en_US.UTF-8."
    )
  }
}


#' Refuse a Commit Message R Cannot Turn Into UTF-8
#'
#' The message is stored in the version history, so it is checked like any other
#' stored text. Called by the writes before they change anything.
#'
#' @param message The `message` argument, or `NULL`.
#' @return Invisibly `NULL`. Aborts with class `datom_text_not_utf8`.
#' @keywords internal
.datom_check_message_text <- function(message) {
  if (!any(.datom_text_lost(message))) return(invisible(NULL))
  cli::cli_abort(
    c(
      "{.arg message} holds text R cannot turn into UTF-8.",
      "i" = .datom_text_way_out(),
      "i" = "Nothing was written."
    ),
    class = "datom_text_not_utf8"
  )
}


#' Make Text Readable Whatever Bytes It Holds
#'
#' A message function stops on text that is not valid UTF-8, so a name holding
#' such bytes is shown with them spelled out, as `<e9>`. Text marked Latin-1 is
#' converted first: it has a right reading.
#'
#' @param x A character vector, or a value coerced to one (a number read from
#'   a config file).
#' @return `x` as character, valid UTF-8 throughout. `NA` stays `NA`.
#' @keywords internal
.datom_readable <- function(x) {
  x <- as.character(x)
  latin1 <- Encoding(x) == "latin1"
  x[latin1] <- enc2utf8(x[latin1])
  x[!latin1] <- iconv(x[!latin1], "UTF-8", "UTF-8", sub = "byte")
  x
}


#' Text Ready to Go Into a cli Message as Written
#'
#' cli reads `{...}` in message text as R. Text datom did not write goes into a
#' message either as data (`"x" = "{msg}"`) or through this, which doubles the
#' braces so cli prints single ones. For a line holding several values, format
#' it first with the values as data ([cli::format_inline()]) and pass the
#' finished line through. Never use the result inside an inline tag such as
#' `{.field }`: cli stops on it.
#'
#' @param x A character vector.
#' @return `x`, readable, with its braces doubled.
#' @keywords internal
.datom_cli_literal <- function(x) {
  x <- .datom_readable(x)
  gsub("}", "}}", gsub("{", "{{", x, fixed = TRUE), fixed = TRUE)
}
