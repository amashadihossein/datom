# The door's error class, and accented git author names. Run from the datom repo root.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
fx <- q(local_interrupt_project())
q(datom_write(fx$conn, data.frame(a = 1), "t"))
# Plant a field this build cannot place, as a newer datom would, and commit it.
p <- fs::path(fx$repo, "t", "metadata.json")
m <- jsonlite::read_json(p); m$a_future_field <- 1
jsonlite::write_json(m, p, auto_unbox = TRUE, pretty = TRUE)
repo <- git2r::repository(fx$repo); git2r::add(repo, "t/metadata.json"); git2r::commit(repo, "plant")
e <- tryCatch(q(datom_write(fx$conn, data.frame(a = 2), "t")), error = function(e) e)
cat("class:", paste(class(e), collapse = ", "), "\n")
cat("caught by datom_vocabulary_unknown handler:", inherits(e, "datom_vocabulary_unknown"), "\n")
cat("message:", substr(gsub("\\s+", " ", conditionMessage(e)), 1, 90), "\n")

# Accented author name (UTF-8 bytes in git config), then Latin-1 bytes
for (label in c("utf8", "latin1")) {
  fx2 <- q(local_interrupt_project())
  r2 <- git2r::repository(fx2$repo)
  nm <- if (label == "utf8") rawToChar(as.raw(c(0x4a, 0x6f, 0x73, 0xc3, 0xa9))) else rawToChar(as.raw(c(0x4a, 0x6f, 0x73, 0xe9)))
  git2r::config(r2, user.name = nm, user.email = "j@example.com")
  w <- tryCatch(q(datom_write(fx2$conn, data.frame(a = 1), "t"))$action, error = function(e) paste("ERROR", substr(gsub("\\s+", " ", iconv(conditionMessage(e), "UTF-8", "ASCII", sub = "?")), 1, 80)))
  cat(label, "author name, write:", w, "\n")
  h <- tryCatch({ x <- q(datom_history(fx2$reader, "t")); paste(charToRaw(x$author[[1]]), collapse = "") }, error = function(e) paste("ERROR", substr(gsub("\\s+", " ", iconv(conditionMessage(e), "UTF-8", "ASCII", sub = "?")), 1, 80)))
  cat(label, "author name, history bytes:", h, "\n")
  r <- tryCatch({ q(datom_read(fx2$reader, "t")); "ok" }, error = function(e) "ERROR")
  cat(label, "author name, read:", r, "\n")
}
