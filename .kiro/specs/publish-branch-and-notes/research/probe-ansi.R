# What each way of cleaning a note leaves behind (review of d8ecf83, point 2; 2026-12-17).
#
# A note holding a colour code, a terminal hyperlink (OSC 8) and the one-byte C1 escape U+009B.
# Result: cli::ansi_strip() leaves U+009B in place; removing control characters (Unicode Cc)
# alone is safe but leaves the rest of each sequence as visible text. Decision 21 takes the
# second, as a space, because Python can reproduce it exactly.
#
# Run: Rscript .kiro/specs/publish-branch-and-notes/research/probe-ansi.R

esc <- "\033"; st <- paste0(esc, "\\")
x <- paste0("a", esc, "[31mred", esc, "[0m ", esc, "]8;;https://x", st, "link", esc, "]8;;", st, " c1:\u009b31m z {b}")
cat("ansi_strip:", encodeString(cli::ansi_strip(x)), "\n")
cat("Cc only:   ", encodeString(gsub("\\p{Cc}", "", x, perl = TRUE)), "\n")
cat("strip+Cc:  ", encodeString(gsub("\\p{Cc}", "", cli::ansi_strip(x), perl = TRUE)), "\n")
