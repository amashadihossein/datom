# What the commit and the history say for a git name or email that is not UTF-8. Run from the datom repo
# root, twice: once as usual, and once with LC_ALL=C in front.
# Your own git identity would fill the gaps, so the script hides it first, before git2r loads.
home <- tempfile("home"); dir.create(home); Sys.setenv(HOME = home, XDG_CONFIG_HOME = home)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); suppressMessages(library(testthat)); options(crayon.enabled = FALSE, cli.num_colors = 1)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
one_line <- function(m, n = 110) substr(gsub("\\s+", " ", iconv(m, "UTF-8", "ASCII", sub = "?")), 1, n)
b <- function(...) rawToChar(as.raw(c(...))); utf8 <- b(0x4a, 0x6f, 0x73, 0xc3, 0xa9); latin1 <- b(0x4a, 0x6f, 0x73, 0xe9); email1 <- b(0x6a, 0xe9, 0x40, 0x78, 0x2e, 0x6f, 0x72, 0x67)
hex <- function(s) { if (grepl("<c3>|<e9>|<U", s, useBytes = TRUE)) return(paste("DAMAGED", s)); r <- charToRaw(s); paste(ifelse(r < 0x80, rawToChar(r, multiple = TRUE), paste0("[", as.character(r), "]")), collapse = "") }
go <- function(label, name, email) {
  fx <- q(local_interrupt_project()); repo <- git2r::repository(fx$repo); git2r::config(repo, user.name = name, user.email = email)
  rm(list = intersect("git_identity_notice_shown", ls(.datom_session)), envir = .datom_session); note <- FALSE
  w <- tryCatch(withCallingHandlers(suppressWarnings(datom_write(fx$conn, data.frame(a = 1), "t"))$action, message = function(m) { note <<- note || grepl("identity", conditionMessage(m)); invokeRestart("muffleMessage") }), error = function(e) paste("STOPPED:", one_line(conditionMessage(e), 60)))
  if (startsWith(w, "STOPPED")) return(cat(sprintf("%-14s %s, files left changed: %d\n", label, w, length(unlist(git2r::status(repo))))))
  h <- jsonlite::read_json(file.path(fx$repo, "t", "version_history.json"))[[1]]$author; cm <- git2r::commits(repo, n = 1)[[1]]$author
  cat(sprintf("%-14s %s | commit: %s <%s> | history: %s <%s> | note shown: %s\n", label, w, hex(cm$name), hex(cm$email), hex(h$name), hex(h$email), note)) }
cat("UTF-8 session:", isTRUE(l10n_info()[["UTF-8"]]), "\n"); go("UTF-8 name", utf8, "j@example.com"); go("Latin-1 name", latin1, "j@example.com"); go("Latin-1 email", "Jo", email1); go("both Latin-1", latin1, email1); go("plain", "Jo", "j@example.com")
