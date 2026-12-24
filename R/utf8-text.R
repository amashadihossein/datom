# Text that datom did not write -- names, paths, column classes, another error's
# message -- on its way into a message.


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
