# This file is part of the standard setup for testthat.
#
# Learn more about the roles of various files in:
# * https://r-pkgs.org/testing-design.html#sec-tests-files-overview
# * https://testthat.r-lib.org/articles/special-files.html

if (requireNamespace("testthat", quietly = TRUE)) {
  library(testthat)
  library(datom)

  # On CRAN, run the files below only: the whole suite took 25 minutes on CRAN's
  # Windows machine (0.3.0), and a check there should stay under 10. These are
  # the files whose result can differ between systems (hashes, version ids, text,
  # paths, stored files) and one real project from write to read.
  # `R CMD check` with NOT_CRAN=true (our CI) and devtools::test() run everything.
  on_cran <- c(
    "earlier-projects", "example-data", "hashable", "hashable-metadata",
    "hashable-set", "id-round-trip", "identity-contract", "init-interrupted",
    "lineage-union", "manifest-upgrade", "member", "namespace", "parent",
    "reader-cases", "storage", "utils-local", "utils-path", "utils-sha",
    "utils-validate", "version-algo"
  )
  missing <- setdiff(paste0("test-", on_cran, ".R"), list.files("testthat"))
  if (length(missing)) stop("No such test file: ", paste(missing, collapse = ", "))

  if (identical(tolower(Sys.getenv("NOT_CRAN")), "true")) {
    test_check("datom")
  } else {
    test_check("datom", filter = paste0("^(", paste(on_cran, collapse = "|"), ")$"))
  }
}
