# datom_sync() on a Latin-1 CSV. Run from the datom repo root.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
fx <- q(local_interrupt_project())
dir <- tempfile("in"); dir.create(dir)
writeBin(c(charToRaw("id,v\n1,caf"), as.raw(0xe9), charToRaw("\n")), file.path(dir, "latin.csv"))
writeLines(c("id,v", "1,plain"), file.path(dir, "plain.csv"))
m <- q(datom_sync_manifest(fx$conn, dir))
res <- q(datom_sync(fx$conn, m))
print(res[, intersect(c("name", "result", "status", "error"), names(res))])
x <- q(datom_read(fx$reader, "latin"))$v
cat("stored bytes:", paste(charToRaw(x), collapse = ""), " Encoding:", Encoding(x), " validUTF8:", validUTF8(x), "\n")
