# A column named NA is never seen as unchanged. Run from the datom repo root.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE)); library(testthat)
for (h in c("helper-git.R", "helper-interrupt.R", "helper-mock.R")) source(file.path("tests/testthat", h))
q <- function(e) suppressWarnings(suppressMessages(e))
fx <- q(local_interrupt_project())
d <- data.frame(1:2, 3:4); names(d) <- c("x", NA)
cat("first:", q(datom_write(fx$conn, d, "t"))$action, " again:", q(datom_write(fx$conn, d, "t"))$action, " third:", q(datom_write(fx$conn, d, "t"))$action, "\n")
