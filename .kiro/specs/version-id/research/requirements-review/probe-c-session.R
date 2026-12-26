# A C session: what writeLines(), local storage and the S3/git reads do with accented text.
# Run from the datom repo root: LC_ALL=C Rscript <this file>
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
cat("UTF-8 session:", isTRUE(l10n_info()[["UTF-8"]]), " R", as.character(getRversion()), "jsonlite", as.character(packageVersion("jsonlite")), "\n")

# 1. writeLines() in this session
f <- tempfile(); writeLines("caf\u00e9", f); cat("writeLines, marked UTF-8 ->", paste(readBin(f, raw(), 20), collapse = " "), "\n")
f2 <- tempfile(); writeLines(jsonlite::toJSON(list(k = "caf\u00e9")), f2); cat("writeLines of toJSON ->", paste(readBin(f2, raw(), 30), collapse = " "), "\n")

# 2. A write with accented metadata and column name, marked UTF-8
fx <- q(local_interrupt_project())
d <- stats::setNames(data.frame(1:2), "caf\u00e9")
r1 <- q(datom_write(fx$conn, d, "t", metadata = list(k = "caf\u00e9"), message = "caf\u00e9"))
show <- function(p) { b <- readChar(p, 1e6, useBytes = TRUE); paste(unique(regmatches(b, gregexpr("caf[^\"]{0,12}", b, useBytes = TRUE))[[1]]), collapse = " | ") }
hex <- function(p) { b <- readBin(p, raw(), 1e6); i <- grepRaw("caf", b, all = TRUE); paste(vapply(i, function(k) paste(b[k:(k + 4)], collapse = ""), ""), collapse = " ") }
cat("clone metadata.json :", hex(fs::path(fx$repo, "t", "metadata.json")), "\n")
stored <- list.files(file.path(fx$root, "storage"), "metadata.json$", recursive = TRUE, all.files = TRUE, full.names = TRUE)
for (p in stored[grep("/t/", stored)]) cat("storage", basename(p), ":", hex(p), "\n")
r2 <- q(datom_write(fx$conn, d, "t", metadata = list(k = "caf\u00e9"), message = "caf\u00e9"))
cat("first:", r1$action, " again:", r2$action, "\n")

# 3. How the S3 and git routes read bytes back: rawToChar() and git2r::content() leave no mark
txt <- "{\"k\": \"caf\u00e9\"}"
s3like <- rawToChar(charToRaw(txt))
cat("unmarked parse (S3 route):", jsonlite::toJSON(jsonlite::fromJSON(s3like, simplifyVector = FALSE)), "\n")
m <- s3like; Encoding(m) <- "UTF-8"
cat("marked parse          :", identical(jsonlite::fromJSON(m)$k, "caf\u00e9"), "\n")
repo <- git2r::repository(fx$repo)
blob <- git2r::revparse_single(repo, "HEAD:t/metadata.json")
g <- paste(git2r::content(blob), collapse = "\n")
cat("git content Encoding:", unique(Encoding(git2r::content(blob))), "\n")
hist <- q(datom_history(fx$conn, "t"))
cat("history author:", paste(charToRaw(hist$author[[1]]), collapse = ""), "\n")
cat("history commit_sha:", hist$commit_sha, "\n")
