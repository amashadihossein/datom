# Latin-1-marked text at each place a write takes text. Run from the datom repo root, in a
# UTF-8 session and with LC_ALL=C.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
run <- function(e) tryCatch({ x <- q(e); if (is.list(x) && !is.data.frame(x) && !is.null(x[["action"]])) x[["action"]] else "ok" },
  error = function(e) { while (!is.null(e$parent)) e <- e$parent; paste("ERROR", substr(gsub("\\s+", " ", iconv(conditionMessage(e), "UTF-8", "ASCII", sub = "?")), 1, 60)) })
lat <- rawToChar(as.raw(c(0x63, 0x61, 0x66, 0xe9))); Encoding(lat) <- "latin1"
want <- "caf\u00e9"
cat("UTF-8 session:", isTRUE(l10n_info()[["UTF-8"]]), "\n")
for (place in c("table text", "factor label", "column name", "metadata value", "message", "set tag", "set tag name")) {
  set <- startsWith(place, "set"); d <- data.frame(id = 1:2)
  fx <- if (set) q(local_interrupt_project(mode = "product", set = "s")) else q(local_interrupt_project())
  q(datom_write(fx$conn, d, "other"))
  members <- function() list(datom_member(fx$conn, "other", q(datom_history(fx$conn, "other"))$version[1], tags = list(type = "a")))
  write <- function() switch(place,
    "table text"     = datom_write(fx$conn, data.frame(v = lat), "t"),
    "factor label"   = datom_write(fx$conn, data.frame(v = factor(lat)), "t"),
    "column name"    = datom_write(fx$conn, stats::setNames(d, lat), "t"),
    "metadata value" = datom_write(fx$conn, d, "t", metadata = list(k = lat)),
    "message"        = datom_write(fx$conn, d, "t", message = lat),
    "set tag"        = datom_write_set(fx$conn, members(), tags = list(k = lat)),
    "set tag name"   = datom_write_set(fx$conn, members(), tags = stats::setNames(list("v"), lat)))
  w <- run(write())
  ok <- tryCatch(q({
    if (place == "table text") identical(enc2utf8(datom_read(fx$reader, "t")$v), want)
    else if (place == "factor label") identical(levels(datom_read(fx$reader, "t")$v), want)
    else if (place == "column name") identical(names(datom_read(fx$reader, "t")), want)
    else {
      n <- if (set) "s" else "t"
      f <- list.files(file.path(fx$root, "storage"), "json$", recursive = TRUE, all.files = TRUE, full.names = TRUE)
      any(vapply(grep(paste0("/", n, "/"), f, value = TRUE), function(p) length(grepRaw(charToRaw(want), readBin(p, raw(), 1e6))) > 0, TRUE))
    }
  }), error = function(e) paste("ERROR", substr(conditionMessage(e), 1, 60)))
  cat(sprintf("%-15s written: %s | stored as UTF-8: %s | same again: %s\n", place, w, format(ok), run(write())))
}
