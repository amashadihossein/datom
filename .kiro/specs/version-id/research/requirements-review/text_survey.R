# What happens to accented text at every place datom takes it. Run from the datom repo root:
#   Rscript <this file>              a UTF-8 session: text whose bytes are not UTF-8 (as from a Latin-1 CSV)
#   LC_ALL=C Rscript <this file>     a C session: accented text with no encoding mark (as typed in a script)
#   LC_ALL=C MARKED=1 Rscript ...    a C session: accented text marked UTF-8 (as from arrow or jsonlite)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e)); utf8 <- isTRUE(l10n_info()[["UTF-8"]]); bytes <- function(...) rawToChar(as.raw(c(...)))
text <- if (nzchar(Sys.getenv("MARKED"))) "caf\u00e9" else if (utf8) bytes(0x63, 0x61, 0x66, 0xe9) else bytes(0x63, 0x61, 0x66, 0xc3, 0xa9)
run <- function(e) tryCatch({ x <- q(e); if (is.list(x) && !is.data.frame(x) && !is.null(x[["action"]])) x[["action"]] else "ok" },
  error = function(e) { while (!is.null(e$parent)) e <- e$parent; paste("ERROR", substr(gsub("\\s+", " ", iconv(cli::ansi_strip(conditionMessage(e)), "UTF-8", "ASCII", sub = "?")), 1, 70)) })

survey <- function(place) {
  set <- startsWith(place, "set"); n <- if (set) "s" else "t"; d <- data.frame(id = 1:2)
  fx <- if (set) q(local_interrupt_project(mode = "product", set = "s")) else q(local_interrupt_project())
  repo <- git2r::repository(fx$repo); q(datom_write(fx$conn, d, "other"))
  members <- function(tags) list(datom_member(fx$conn, "other", q(datom_history(fx$conn, "other"))$version[1], tags = tags))
  write <- function() switch(place,
    "table text"     = datom_write(fx$conn, data.frame(v = text), "t"),
    "factor label"   = datom_write(fx$conn, data.frame(v = factor("a", levels = c("a", text))), "t"),
    "column name"    = datom_write(fx$conn, stats::setNames(d, text), "t"),
    "metadata value" = datom_write(fx$conn, d, "t", metadata = list(k = text)),
    "metadata name"  = datom_write(fx$conn, d, "t", metadata = stats::setNames(list(1), text)),
    "message"        = datom_write(fx$conn, d, "t", message = text),
    "set message"    = datom_write_set(fx$conn, members(list(type = "a")), tags = list(k = "v"), message = text),
    "set tag"        = datom_write_set(fx$conn, members(list(type = "a")), tags = list(k = text)),
    "set tag name"   = datom_write_set(fx$conn, members(list(type = "a")), tags = stats::setNames(list("v", "w"), c("a", text))),
    "set member tag" = datom_write_set(fx$conn, members(list(type = text)), tags = list(k = "v")))
  before <- length(unlist(git2r::status(repo))); w <- run(write()); left <- length(unlist(git2r::status(repo))) - before
  if (startsWith(w, "ERROR")) return(sprintf("%-15s %s\n%16s files left changed in the clone: %d", place, w, "", left))
  read <- run(if (set) datom_get_set(fx$reader, "s") else datom_read(fx$reader, "t"))
  stored <- if (place %in% c("table text", "factor label")) {
    if (startsWith(read, "ERROR")) "-" else { v <- q(datom_read(fx$reader, "t"))$v; if (is.factor(v)) levels(v) else v }
  } else {
    f <- list.files(file.path(fx$root, "storage"), "json$", recursive = TRUE, all.files = TRUE, full.names = TRUE)
    unlist(lapply(grep(paste0("/", n, "/"), f, value = TRUE), function(p) { b <- readChar(p, 1e6, useBytes = TRUE); regmatches(b, gregexpr("caf[^\"]*", b, useBytes = TRUE))[[1]] }))
  }
  kept <- if (any(grepl("caf<", stored, fixed = TRUE, useBytes = TRUE))) "DAMAGED" else if (identical(stored, "-")) "-" else "as given"
  sprintf("%-15s written: %s | read: %s | stored text: %s | same write again: %s", place, w, read, kept, run(write()))
}
cat("UTF-8 session:", utf8, "| datom", as.character(utils::packageVersion("datom")), "\n")
for (place in c("table text", "factor label", "column name", "metadata value", "metadata name", "message", "set message", "set tag", "set tag name", "set member tag")) cat(survey(place), "\n")
