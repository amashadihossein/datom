# Edge inputs for the notes code, run in two locales.
#   for loc in C.UTF-8 C; do LC_ALL=$loc Rscript probe-notes-edges.R R/version-notes.R; done
# (from the datom checkout; the path is to R/version-notes.R at 3481304)
.datom_is_text_scalar <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
source(commandArgs(TRUE)[1])
cat("locale:", Sys.getlocale("LC_CTYPE"), "\n")
show <- function(x) cat(sprintf("  %-34s -> %s\n", encodeString(x), encodeString(.datom_clean_note_text(x))))
show("tab\there\nnewline"); show("esc \033[31mred\033[0m"); show("bidi \u202Eevil\u202C end")
show("c1 \u009b31m"); show("nbsp\u00a0kept  two  spaces "); show("emoji \U0001F600 ok")
# 12 notes, one repeated: ten shown, "... and 1 more".
m <- tryCatch(.datom_show_version_notes("dm", "3f2a9c1e0000", .datom_version_note_lines(
  list(list(data_sha = "d", notes = lapply(1:12, function(i) list(text = paste("note", i %% 11))))), "d")),
  datom_version_note = function(c) c)
cat(conditionMessage(m))
# A 600-code-point multi-byte note and its own first 500: both shown, cut at exactly 500.
long <- strrep("\u00e9\U0001F600", 300)
out <- .datom_version_note_lines(list(list(data_sha = "d", notes = list(list(text = long), list(text = substr(long, 1, 500))))), "d")$notes
cat("  cut:", length(out), "lines,", nchar(out, type = "chars"), "code points\n")
# A latin1-marked text from a hand-built history.
cat("  latin1:", .datom_version_note_lines(list(list(data_sha = "d", notes = list(list(text = iconv("caf\u00e9", "UTF-8", "latin1"))))), "d")$notes, "\n")
