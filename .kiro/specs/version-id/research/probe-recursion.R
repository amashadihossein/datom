# Row 5: .datom_unstorable_paths() on a package_version never returns (its [[1]] is itself).
# Run from the datom repo root and kill it after a few seconds; only the first line prints.
suppressMessages(devtools::load_all(".", quiet = TRUE))
x <- packageVersion("base")
cat("class of x[[1]]:", class(x[[1]]), " identical to x:", identical(x[[1]], x), "\n")
res <- tryCatch(.datom_unstorable_paths(list(v = x), "metadata"), error = function(e) paste("ERROR:", conditionMessage(e)))
cat("result:", substr(paste(res, collapse = " "), 1, 100), "\n")
