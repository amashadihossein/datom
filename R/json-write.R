# The JSON writer for datom's documents. Custom metadata is the one place a
# user's numbers are stored, and toJSON() rounds them to four decimals, so those
# are written as text that reads back as the same number.


#' Write a Document as JSON, Keeping Custom Numbers Exact
#'
#' `jsonlite::toJSON(auto_unbox = TRUE, pretty = TRUE)`, except that every
#' number under `custom` is written in full. Nothing outside `custom` changes by
#' a byte. Used by the three writers that can hold custom metadata: the clone's
#' `metadata.json` and the two storage JSON writers.
#'
#' @param x A document. Its `custom`, if any, holds single values and lists, the
#'   form `.datom_plain_custom()` gives and a JSON reader gives back.
#' @return A JSON string.
#' @keywords internal
.datom_to_json <- function(x) {
  if (is.list(x) && "custom" %in% names(x)) {
    x[["custom"]] <- .datom_exact_numbers(x[["custom"]])
  }
  jsonlite::toJSON(x, auto_unbox = TRUE, pretty = TRUE, json_verbatim = TRUE)
}


#' Replace Every Number With Its Exact JSON Text
#'
#' The text is the shortest of 15, 16 or 17 significant digits that the JSON
#' parser reads back as the same number, so `0.05` stays `0.05`. The parser is
#' asked, not `as.numeric()`, whose decimal parsing differs between machines.
#' Integers are written exactly already.
#'
#' @param x Custom metadata: single values and lists.
#' @return `x` with each double replaced by its text, marked for `toJSON()` to
#'   write as it is.
#' @keywords internal
.datom_exact_numbers <- function(x) {
  if (is.list(x)) {
    x[] <- lapply(x, .datom_exact_numbers)
    return(x)
  }
  if (!is.double(x) || length(x) != 1L) return(x)

  texts <- sprintf(c("%.15g", "%.16g", "%.17g"), x)
  reads <- vapply(texts, function(t) as.double(jsonlite::parse_json(t)),
                  double(1L), USE.NAMES = FALSE)
  structure(texts[[which(reads == x)[[1L]]]], class = "json")
}
