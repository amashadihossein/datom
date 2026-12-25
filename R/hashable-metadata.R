# datom-mv1: the version id of a metadata document, computed from its values.
# One marker byte per kind of value, a SHA-256 per value, then the SHA-256 of
# their concatenation, as datom-sv1 does. No JSON text is hashed.
#
#   h(x)       = sha256(x)
#   str(s)     = h(0x01 || utf8(s))
#   num(x)     = h(0x02 || x as an IEEE-754 double, 8 bytes, little-endian)
#   bool(b)    = h(0x03 || 0x01 for true, 0x00 for false)
#   null       = h(0x04)
#   array(v)   = h(0x05 || concat(value(e) for e in v))                 order counts
#   object(m)  = h(0x06 || concat(str(k) || value(m[k]) for k in sort(keys(m))))
#   version id = hex of h(0x07 || utf8("datom-mv1") || object(identity fields))
#
# Keys are sorted by their UTF-8 bytes. -0 is hashed as 0. The byte rules are
# frozen: a different id for the same values is a new method with a new name.


#' The datom-mv1 Version Id of a Document's Identity Fields
#'
#' Takes the fields as they are in memory or as a JSON reader gave them back,
#' and gives one id for both.
#'
#' A lone column name is a list of one, however the writer spelled it, so a
#' one-column table gets the same id from a string and from an array.
#'
#' @param fields Named list of the identity fields, already selected.
#' @return 64 hex characters.
#' @keywords internal
.datom_mv1_id <- function(fields) {
  colnames <- fields[["colnames"]]
  if (is.character(colnames) && is.null(names(colnames))) {
    fields[["colnames"]] <- as.list(colnames)
  }
  digest <- .datom_mv1_h(c(
    as.raw(0x07L), charToRaw("datom-mv1"), .datom_mv1_object(fields)
  ))
  paste(as.character(digest), collapse = "")
}


#' SHA-256 of Bytes, as Bytes
#'
#' @param bytes A raw vector.
#' @return A raw vector of 32 bytes.
#' @keywords internal
.datom_mv1_h <- function(bytes) {
  digest::digest(bytes, algo = "sha256", serialize = FALSE, raw = TRUE)
}


#' Encode One Value
#'
#' A named list is an object; an unnamed list, or an unnamed vector of length
#' other than one, an array; an unnamed vector of length one, a single value.
#' A value with no rule is refused rather than hashed some way: no write lets
#' one reach here.
#'
#' @param x A value.
#' @return A raw vector of 32 bytes.
#' @keywords internal
.datom_mv1_value <- function(x) {
  if (is.null(x)) return(.datom_mv1_h(as.raw(0x04L)))
  if (is.object(x) || !is.null(attr(x, "dim"))) {
    .datom_stop_mv1("a value with a class or dimensions")
  }
  if (is.list(x)) {
    if (!is.null(names(x))) return(.datom_mv1_object(x))
    return(.datom_mv1_array(x))
  }
  if (!is.character(x) && !is.logical(x) && !is.numeric(x)) {
    .datom_stop_mv1(paste("a value of type", typeof(x)))
  }
  if (!is.null(names(x))) .datom_stop_mv1("a named vector")
  if (length(x) != 1L) return(.datom_mv1_array(as.list(x)))
  if (is.na(x)) .datom_stop_mv1("a missing value")

  if (is.character(x)) return(.datom_mv1_str(x))
  if (is.logical(x)) return(.datom_mv1_h(c(as.raw(0x03L), as.raw(x))))
  # Adding zero turns -0 into 0.
  .datom_mv1_h(c(
    as.raw(0x02L),
    writeBin(as.double(x) + 0, raw(), size = 8L, endian = "little")
  ))
}


#' Encode a String
#'
#' @param s A length-one character vector.
#' @return A raw vector of 32 bytes.
#' @keywords internal
.datom_mv1_str <- function(s) {
  .datom_mv1_h(c(as.raw(0x01L), charToRaw(enc2utf8(s))))
}


#' Encode an Array
#'
#' @param x A list or vector, whose order counts.
#' @return A raw vector of 32 bytes.
#' @keywords internal
.datom_mv1_array <- function(x) {
  .datom_mv1_h(c(
    as.raw(0x05L), unlist(lapply(x, .datom_mv1_value), use.names = FALSE)
  ))
}


#' Encode an Object
#'
#' @param x A named list, possibly empty.
#' @return A raw vector of 32 bytes.
#' @keywords internal
.datom_mv1_object <- function(x) {
  keys <- enc2utf8(names(x))
  if (anyNA(keys) || !all(nzchar(keys)) || anyDuplicated(keys) > 0L) {
    .datom_stop_mv1("a blank or repeated name")
  }
  # Ordered after the conversion: a radix sort compares a Latin-1 string by its
  # Latin-1 bytes.
  body <- lapply(order(keys, method = "radix"), function(i) {
    c(.datom_mv1_str(keys[[i]]), .datom_mv1_value(x[[i]]))
  })
  .datom_mv1_h(c(as.raw(0x06L), unlist(body, use.names = FALSE)))
}


#' Stop on a Value datom-mv1 Has No Rule For
#'
#' @param what What was met.
#' @return Aborts with class `datom_mv1_unencodable`.
#' @keywords internal
.datom_stop_mv1 <- function(what) {
  cli::cli_abort(
    c(
      "Cannot compute a version id over {what}.",
      "i" = "No write should reach this. Please report it as a bug in datom."
    ),
    class = "datom_mv1_unencodable"
  )
}
