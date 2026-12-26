# The values of review point 3, and the integer64 traps.
cat("empties:", jsonlite::toJSON(list(a = character(), b = list(), c = stats::setNames(list(), character())), auto_unbox = TRUE), "\n")
cat("Date Inf:", format(as.Date(Inf), "%Y-%m-%d"), "| year 99:", format(as.Date("0099-05-01"), "%Y-%m-%d"), "| year 12000:", format(structure(3666000, class = "Date"), "%Y-%m-%d"), "\n")
m <- jsonlite::fromJSON("{\"z\":-0}", simplifyVector = FALSE); cat("-0 text reads back bit-identical:", identical(writeBin(m$z + 0.0, raw()), writeBin(-0, raw())), " sprintf:", sprintf("%.15g", -0), " toJSON:", jsonlite::toJSON(-0), "\n")
x <- structure(c(2.47032822920623e-323), class = "integer64")   # the bits of 5
cat("bit64 loaded:", isNamespaceLoaded("bit64"), " as.double(int64 5):", format(as.double(x)), " toJSON:", jsonlite::toJSON(x, auto_unbox = TRUE), "\n")
loadNamespace("bit64"); y <- bit64::as.integer64("9007199254740993")
cat("2^53+1 as double, past 2^53?:", bit64:::as.double.integer64(y) > 2^53, " toJSON:", jsonlite::toJSON(y, auto_unbox = TRUE), "\n")
n <- tools::md5sum(local({f <- tempfile(); writeLines("a", f); f})); cat("md5sum is named:", !is.null(names(n)), "\n")
for (v in list(I("a"), factor("b", levels = "b"), ordered("x"), Sys.Date())) cat(paste(class(v), collapse = "/"), "is.object:", is.object(v), "\n")
