# Which elements of a text vector (or labels of a factor) can R not turn into UTF-8?
# Reference for the text rule in README.md. Needs base R only. Try it in both kinds of session:
#   Rscript text_rule.R            LC_ALL=C Rscript text_rule.R
#
# Ask before enc2utf8(). That function never fails: what it cannot convert it replaces, so in a C
# session the bytes c3 a9 become the nine characters "<c3><a9>", which are valid UTF-8.
text_lost <- function(x) {
  if (is.factor(x)) x <- levels(x)                       # every label, used or not
  if (!is.character(x) || length(x) == 0L) return(FALSE)
  attributes(x) <- NULL
  mark <- Encoding(x)
  utf8 <- isTRUE(l10n_info()[["UTF-8"]])
  lost <- mark == "bytes"                                # "latin1" always converts
  own <- mark == "UTF-8" | (utf8 & mark == "unknown")
  lost[own] <- !validUTF8(x[own])
  native <- !utf8 & mark == "unknown"
  lost[native] <- !is.na(x[native]) & is.na(iconv(x[native], "", "UTF-8"))
  lost
}

if (sys.nframe() == 0L) {
  bytes <- function(...) rawToChar(as.raw(c(...)))
  unmarked <- bytes(0x63, 0x61, 0x66, 0xc3, 0xa9)        # "caf" + UTF-8 bytes, no mark: read.csv(), a literal in a script
  latin1 <- bytes(0x63, 0x61, 0x66, 0xe9); marked1 <- latin1; Encoding(marked1) <- "latin1"
  raw_mark <- latin1; Encoding(raw_mark) <- "bytes"
  utf8 <- isTRUE(l10n_info()[["UTF-8"]])
  want <- c("plain text" = FALSE, "missing" = FALSE, "accented, marked UTF-8" = FALSE, "accented, marked Latin-1" = FALSE,
            "accented, no mark" = !utf8, "Latin-1 bytes, no mark" = TRUE, "marked as bytes" = TRUE)
  got <- text_lost(c("a", NA, "caf\u00e9", marked1, unmarked, latin1, raw_mark))
  cat("UTF-8 session:", utf8, "\n"); print(data.frame(refused = got, as_expected = got == want, row.names = names(want)))
  stopifnot(got == want, text_lost(factor("a", levels = c("a", latin1))) == c(FALSE, TRUE), !text_lost(1:3), !text_lost(character()))
}
