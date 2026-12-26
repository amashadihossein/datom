# datom-mv1, the version id: standalone reference (needs only digest, and jsonlite to read the vectors).
#   Rscript mv1_reference.R mv1_vectors.json
#
#   h(x)       = sha256(x)
#   str(s)     = h(0x01 || utf8(s))
#   num(x)     = h(0x02 || x as an IEEE-754 double, 8 bytes, little-endian)     -0 is hashed as 0
#   bool(b)    = h(0x03 || 0x01 for true, 0x00 for false)
#   null       = h(0x04)
#   array(v)   = h(0x05 || concat(value(e) for e in v))                         order counts
#   object(m)  = h(0x06 || concat(str(k) || value(m[k]) for k in sort(keys(m))))  sorted by UTF-8 bytes
#   version id = lowercase hex of h(0x07 || utf8("datom-mv1") || object(identity fields))
#
# The input is the parsed document, never its text. A whole number and the same decimal (1, 1.0) are
# one number. "a" and ["a"] differ, except in `colnames`, where a lone name counts as a list of one.
identity <- c("colnames", "custom", "data_sha", "hash_algo", "kind", "ncol", "nrow",
              "original_file_sha", "parents", "source_lineage", "table_type")
h <- function(...) digest::digest(c(...), algo = "sha256", serialize = FALSE, raw = TRUE)
str_ <- function(s) h(as.raw(1), charToRaw(enc2utf8(s)))
value <- function(x) {
  if (is.null(x)) return(h(as.raw(4)))
  if (is.list(x) && !is.null(names(x))) {
    k <- enc2utf8(names(x))
    return(h(as.raw(6), unlist(lapply(order(k, method = "radix"), function(i) c(str_(k[[i]]), value(x[[i]]))))))
  }
  if (is.list(x)) return(h(as.raw(5), unlist(lapply(x, value))))
  stopifnot(length(x) == 1L, !is.na(x))
  if (is.character(x)) return(str_(x))
  if (is.logical(x)) return(h(as.raw(3), as.raw(x)))
  x <- as.double(x); if (x == 0) x <- 0
  h(as.raw(2), writeBin(x, raw(), size = 8L, endian = "little"))
}
version_id <- function(doc) {
  f <- doc[names(doc) %in% identity]
  if (is.character(f$colnames)) f$colnames <- as.list(f$colnames)
  paste(as.character(h(as.raw(7), charToRaw("datom-mv1"), value(f))), collapse = "")
}
if (!interactive() && length(commandArgs(TRUE))) {
  v <- jsonlite::fromJSON(commandArgs(TRUE)[[1]], simplifyVector = FALSE)
  ok <- vapply(v, function(c) identical(version_id(jsonlite::fromJSON(c$document, simplifyVector = FALSE)), c$version_id), NA)
  cat(sprintf("R: %d of %d vectors match\n", sum(ok), length(ok))); if (!all(ok)) print(vapply(v[!ok], `[[`, "", "name"))
}
