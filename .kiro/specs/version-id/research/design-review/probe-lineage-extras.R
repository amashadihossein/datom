# Extra fields in a lineage entry, on the old id recipe. Run from the datom repo root.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
fx <- q(local_interrupt_project())
lin <- function(...) list(list(source = "P", table = "p", version = "abc123", data_sha = "d", source_lineage = list(list(project = "P", table = "p", version_sha = "v", ...))))
show <- function(label, ...) {
  w <- function() tryCatch(q(datom_write(fx$conn, data.frame(a = 1), label, parents = lin(...)))$action, error = function(e) paste("ERROR", substr(gsub("\\s+", " ", conditionMessage(e)), 1, 50)))
  first <- w(); second <- w()
  txt <- paste(readLines(fs::path(fx$repo, label, "metadata.json"), warn = FALSE), collapse = " ")
  cat(sprintf("%-8s first %s, again %s | stored: %s\n", label, first, second, regmatches(txt, regexpr("\"version_sha\"[^}]*", gsub("\\s+", " ", txt)))[1]))
  m <- gsub("\\s+", " ", txt); cat("          ", regmatches(m, regexpr("\"version_sha\": \"v\"[^\\]]*", m)), "\n")
}
show("tnum", rows = 0.123456); show("tnull", note = NULL); show("tna", note = NA_character_); show("ttext", note = "ok")
