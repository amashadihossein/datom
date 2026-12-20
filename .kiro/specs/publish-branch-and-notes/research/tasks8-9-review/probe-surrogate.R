# Notes holding an unpaired UTF-16 surrogate escape, as JSON allows them syntactically.
#   Rscript probe-surrogate.R R/version-notes.R      (from the datom checkout, at 46a5808)
# Part 1: how jsonlite decodes them. Part 2: what the notes code does with the result.
.datom_is_text_scalar <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
source(commandArgs(TRUE)[1])
cat("jsonlite", as.character(packageVersion("jsonlite")), "\n")
cases <- c(pair = "a\\ud83d\\ude00b", hi = "a\\ud800b", hi_hi = "a\\ud800\\ud800b", hi_then_A = "a\\ud800\\u0041b",
           lo = "a\\udc00b", reversed = "a\\ude00\\ud83db")
for (n in names(cases)) {
  t <- jsonlite::fromJSON(sprintf('["%s"]', cases[[n]]))
  cat(sprintf("  %-10s %-18s -> bytes %-22s valid UTF-8 %s\n", n, cases[[n]], paste(charToRaw(t), collapse = " "), validUTF8(t)))
}
json <- '[{"data_sha":"d","notes":[{"text":"before"},{"text":"a\\udc00b"},{"text":"after"}]}]'
h <- jsonlite::fromJSON(json, simplifyVector = FALSE)
r <- tryCatch(.datom_version_note_lines(h, "d")$notes, error = function(e) paste("ERROR:", conditionMessage(e)))
cat("notes code on [before, a\\udc00b, after]:", r, "\n")
