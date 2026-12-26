# Re-checks the brief's "What happens today" rows 1-4, 6 and 7 on dev at 4932cd9, without a write.
# Run from the datom repo root: Rscript .kiro/specs/version-id/research/probe-today.R
options(crayon.enabled = FALSE)
suppressMessages(devtools::load_all(".", quiet = TRUE))
id <- function(custom) {
  m <- .datom_build_metadata(data.frame(a = 1), "a", custom = custom)
  back <- jsonlite::fromJSON(jsonlite::toJSON(m, auto_unbox = TRUE, pretty = TRUE), simplifyVector = FALSE)
  c(mem = .datom_compute_metadata_sha(m), back = .datom_compute_metadata_sha(back))
}
cat("0.00004 vs 0.00002 same id:", identical(id(list(alpha = 0.00004)), id(list(alpha = 0.00002))), "\n")
cat("0.00125 written as:", jsonlite::toJSON(list(alpha = 0.00125), auto_unbox = TRUE), "\n")
cat("names swapped same id:", identical(id(list(cutoffs = c(low = 0.1, high = 0.9))),
                                        id(list(cutoffs = c(high = 0.1, low = 0.9)))), "\n")
cat("custom field order matters:", !identical(id(list(a = 1, b = 2))[["mem"]], id(list(b = 2, a = 1))[["mem"]]), "\n")
# simplifyVector difference for tags = list("safety")
m <- .datom_build_metadata(data.frame(a = 1), "a", custom = list(tags = list("safety")))
txt <- jsonlite::toJSON(m, auto_unbox = TRUE, pretty = TRUE)
cat("simplify TRUE vs FALSE same id:",
    identical(.datom_compute_metadata_sha(jsonlite::fromJSON(txt)),
              .datom_compute_metadata_sha(jsonlite::fromJSON(txt, simplifyVector = FALSE))), "\n")
cat("POSIXct written as:", jsonlite::toJSON(list(t = as.POSIXct("2026-01-01 10:00:00")), auto_unbox = TRUE), Sys.timezone(), "\n")
cat("integer64 available:", requireNamespace("bit64", quietly = TRUE), "\n")
if (requireNamespace("bit64", quietly = TRUE)) {
  x <- bit64::as.integer64("123456789012")
  cat("integer64 written as:", jsonlite::toJSON(list(n = x), auto_unbox = TRUE), "\n")
  r <- tryCatch({.datom_build_metadata(data.frame(a = 1), "a", custom = list(n = x)); "accepted today"}, error = function(e) conditionMessage(e))
  cat("integer64 today:", r, "\n")
}
cat("colnames one col written as:", jsonlite::toJSON(list(colnames = "id"), auto_unbox = TRUE), "\n")
