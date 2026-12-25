# Custom metadata (`datom_write(metadata = )`): checked once, at the door, and
# turned into plain values -- single values and lists -- or refused. The version
# id, the clone's file and storage all use that one result, so they cannot
# disagree.


#' Turn Custom Metadata Into Plain Values, or Refuse It
#'
#' Accepted, at any depth: text, numbers, `TRUE`/`FALSE`, dates (stored as
#' `YYYY-MM-DD` text), factors (stored as their labels), and vectors or lists of
#' these, with or without names. A named vector or list becomes a named list (a
#' JSON object); an unnamed list, or an unnamed vector of length other than one,
#' becomes a list (an array); an unnamed vector of length one becomes a single
#' value. `-0` becomes `0`, which is what it reads back as.
#'
#' Everything else is refused, each place named: a missing or non-finite value,
#' `NULL`, a blank, missing or repeated name, text or a name R cannot turn into
#' UTF-8, a date outside the years 1000 to 9999, a date-time, any other classed
#' value, a matrix or array, and complex or raw values. Nothing classed is
#' walked into, so the check returns on every input.
#'
#' @param custom The user's named list.
#' @return The same metadata as single values and lists. Aborts with class
#'   `datom_custom_value_unstorable`, listing every refused place, and with
#'   `datom_text_not_utf8` as well when one of them is text R cannot turn into
#'   UTF-8.
#' @keywords internal
.datom_plain_custom <- function(custom) {
  walked <- .datom_plain_value(custom, "metadata")
  if (length(walked$refused) > 0L) .datom_stop_custom_unstorable(walked$refused)
  walked$value
}


#' One Value of Custom Metadata, Made Plain
#'
#' @param x The value.
#' @param place Where it sits, as `metadata$a$b` (`[[i]]` for an unnamed
#'   element).
#' @return A list of `value`, the plain form, and `refused`, one record per
#'   refused place (empty when there is none).
#' @keywords internal
.datom_plain_value <- function(x, place) {
  # NULL first: from R 4.4 is.atomic(NULL) is FALSE, so a later test would give
  # it the wrong reason.
  if (is.null(x)) {
    return(.datom_custom_refusal(place, "NULL. Leave the field out instead."))
  }
  if (!is.null(attr(x, "dim"))) {
    return(.datom_custom_refusal(
      place, "a matrix or array. Pass a vector or a list instead."
    ))
  }
  reason <- .datom_custom_class_reason(x)
  if (!is.null(reason)) return(.datom_custom_refusal(place, reason))

  # Names are taken before any conversion: as.character() drops a factor's.
  named <- .datom_plain_names(names(x), place)
  if (is.factor(x)) x <- as.character(x)
  if (inherits(x, "Date")) x <- format(x, "%Y-%m-%d")

  walked <- if (is.list(x)) {
    .datom_plain_list(x, named$names, place)
  } else {
    .datom_plain_atomic(x, named$names, place)
  }
  walked$refused <- c(named$refused, walked$refused)
  walked
}


#' Why a Classed Value Cannot Be Stored
#'
#' Factors and dates are the two classes accepted, and only as exactly those: a
#' value that carries another class as well (`I()`, an `integer64`, a `glue`
#' string) is refused.
#'
#' @param x A value from the user's metadata.
#' @return `NULL` when `x` is unclassed, a factor, or a date in range; otherwise
#'   the reason, with the way out.
#' @keywords internal
.datom_custom_class_reason <- function(x) {
  if (!is.object(x)) return(NULL)
  cls <- oldClass(x)
  if (identical(cls, "factor") || identical(cls, c("ordered", "factor"))) {
    return(NULL)
  }
  if (identical(cls, "Date") && is.numeric(unclass(x))) {
    return(.datom_custom_date_reason(unclass(x)))
  }
  if (inherits(x, "POSIXt")) {
    return(paste0(
      "a date-time. Write it as text first: ",
      "format(x, \"%Y-%m-%dT%H:%M:%SZ\", tz = \"UTC\")."
    ))
  }
  # Without bit64 loaded, as.numeric() reads the bytes as a double: 5 comes out
  # as 2.47e-323. So the package is named first.
  if (inherits(x, "integer64")) {
    return(paste0(
      "an integer64 number. Run library(bit64) first, then convert it with ",
      "as.numeric(); without bit64 loaded that gives a wrong number."
    ))
  }
  if (is.data.frame(x)) {
    return("a data frame. Pass its columns as a list: as.list(x).")
  }
  paste0(
    "a value of class ", paste(cls, collapse = "/"),
    ". Convert it to text or numbers first, e.g. with as.character()."
  )
}


#' Why a Date Cannot Be Stored
#'
#' Only four-digit years: R writes an early year with leading zeros on some
#' systems and without on others, so the version id would depend on the machine.
#'
#' @param days A date's days since 1970-01-01.
#' @return `NULL`, or the reason.
#' @keywords internal
.datom_custom_date_reason <- function(days) {
  if (!all(is.finite(days))) return(.datom_custom_missing_reason())
  range <- as.numeric(as.Date(c("1000-01-01", "9999-12-31")))
  if (any(floor(days) < range[[1L]] | floor(days) > range[[2L]])) {
    return("a date outside the years 1000 to 9999. Write it as text instead.")
  }
  NULL
}


#' The Reason Given for a Missing or Non-Finite Value
#'
#' @return One sentence pair.
#' @keywords internal
.datom_custom_missing_reason <- function() {
  "a missing value (NA), NaN or Inf. Leave the field out instead."
}


#' Check the Names at One Level of Custom Metadata
#'
#' @param nms The names, or `NULL`.
#' @param place Where the named value sits.
#' @return A list of `names`, converted to UTF-8, and `refused`.
#' @keywords internal
.datom_plain_names <- function(nms, place) {
  if (is.null(nms)) return(list(names = NULL, refused = list()))

  lost <- .datom_text_lost(nms) & !is.na(nms)
  nms[!lost] <- enc2utf8(nms[!lost])
  blank <- is.na(nms) | !nzchar(nms)
  repeated <- !blank & duplicated(nms)

  refused <- lapply(which(lost | blank | repeated), function(i) {
    reason <- if (blank[[i]]) {
      "a value with no name beside named ones. Give every value a name."
    } else if (repeated[[i]]) {
      paste0("the name ", nms[[i]], " again. Give each value its own name.")
    } else {
      paste0("its name, ", .datom_readable(nms[[i]]),
             ", is text R cannot turn into UTF-8. ", .datom_text_way_out())
    }
    list(place = paste0(place, "[[", i, "]]"), reason = reason,
         text = lost[[i]])
  })

  list(names = nms, refused = refused)
}


#' Where an Element of Custom Metadata Sits
#'
#' @param place Where its parent sits.
#' @param nms The parent's names, or `NULL`.
#' @param i The element's position.
#' @return `place$name`, or `place[[i]]` when it has no name to show.
#' @keywords internal
.datom_custom_place <- function(place, nms, i) {
  name <- if (is.null(nms)) "" else .datom_readable(nms[[i]])
  if (is.na(name) || !nzchar(name)) return(paste0(place, "[[", i, "]]"))
  paste0(place, "$", name)
}


#' A List in Custom Metadata, Made Plain
#'
#' @param x An unclassed list.
#' @param nms Its names, already checked, or `NULL`.
#' @param place Where it sits.
#' @return As `.datom_plain_value()`.
#' @keywords internal
.datom_plain_list <- function(x, nms, place) {
  walked <- lapply(seq_along(x), function(i) {
    .datom_plain_value(x[[i]], .datom_custom_place(place, nms, i))
  })
  value <- lapply(walked, function(w) w$value)
  # An empty named list keeps its (empty) names, so it is written as {}.
  names(value) <- nms
  list(
    value = value,
    refused = unlist(lapply(walked, function(w) w$refused), recursive = FALSE)
  )
}


#' A Vector in Custom Metadata, Made Plain
#'
#' @param x A vector with no class (a factor or date already converted).
#' @param nms Its names, already checked, or `NULL`.
#' @param place Where it sits.
#' @return As `.datom_plain_value()`.
#' @keywords internal
.datom_plain_atomic <- function(x, nms, place) {
  if (is.function(x)) {
    return(.datom_custom_refusal(place, "a function. Leave it out."))
  }
  if (!is.character(x) && !is.logical(x) && !is.numeric(x)) {
    return(.datom_custom_refusal(place, paste0(
      "a value of type ", typeof(x),
      ". Convert it to text or numbers first, e.g. with as.character()."
    )))
  }
  x <- as.vector(x)
  if (any(.datom_text_lost(x))) {
    return(.datom_custom_refusal(place, paste(
      "text R cannot turn into UTF-8.", .datom_text_way_out()
    ), text = TRUE))
  }
  if (any(is.na(x) | (is.double(x) & is.infinite(x)))) {
    return(.datom_custom_refusal(place, .datom_custom_missing_reason()))
  }

  # -0 is written as -0 and reads back as 0.
  if (is.double(x)) x <- x + 0

  value <- if (!is.null(nms)) {
    stats::setNames(as.list(x), nms)
  } else if (length(x) == 1L) {
    x
  } else {
    as.list(x)
  }
  list(value = value, refused = list())
}


#' The Record of One Refused Place
#'
#' @param place Where the value sits.
#' @param reason Why it is refused, with the way out.
#' @param text Whether the reason is text R cannot turn into UTF-8.
#' @return As `.datom_plain_value()`, with no value.
#' @keywords internal
.datom_custom_refusal <- function(place, reason, text = FALSE) {
  list(value = NULL,
       refused = list(list(place = place, reason = reason, text = text)))
}


#' Refuse Custom Metadata, Listing Every Place
#'
#' Places and reasons hold names the user chose, so each line is formatted with
#' them as data and then made literal.
#'
#' @param refused Records of `place`, `reason` and `text`.
#' @return Aborts.
#' @keywords internal
.datom_stop_custom_unstorable <- function(refused) {
  lines <- vapply(refused, function(r) {
    place <- .datom_readable(r$place)
    reason <- .datom_readable(r$reason)
    .datom_cli_literal(cli::format_inline("At {.field {place}}: {reason}"))
  }, character(1L))
  n <- length(lines)
  text <- any(vapply(refused, function(r) r$text, logical(1L)))

  cli::cli_abort(
    c(
      "{.arg metadata} has {n} place{?s} datom cannot store.",
      stats::setNames(lines, rep("x", n)),
      "i" = "Nothing was written."
    ),
    class = c("datom_custom_value_unstorable",
              if (text) "datom_text_not_utf8")
  )
}
