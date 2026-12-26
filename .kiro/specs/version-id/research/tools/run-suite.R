# Full suite from the repo root, counted as devtools::test() counts.
Sys.setenv(NOT_CRAN = "true")
options(crayon.enabled = FALSE)
suppressMessages(devtools::load_all(quiet = TRUE))
res <- as.data.frame(testthat::test_dir("tests/testthat",
  reporter = testthat::ListReporter, stop_on_failure = FALSE))
cat("PASS:", sum(res$passed), " FAIL:", sum(res$failed), " ERROR:", sum(res$error),
    " WARN:", sum(res$warning), " SKIP:", sum(res$skipped), "\n")
bad <- res[res$failed > 0 | res$error, c("file", "test")]
if (nrow(bad)) print(bad)
