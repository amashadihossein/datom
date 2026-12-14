# Check a move order commit by commit: does any move add a wrong-way call that was not there at the
# start? (modular-cleanup, design review of d71942e, point 1)
# Run measure.R first (it saves the call graph), then:
#   Rscript .kiro/specs/modular-cleanup/research/move-order.R 1 2 3 4 5 6 7 8 9 10 11 12
src <- readLines(".kiro/specs/modular-cleanup/research/simulate-moves.R")
eval(parse(text = src[1:(grep("^all_fns <-", src) - 1)]))
x <- readRDS("/tmp/modular-measure.rds")$edges

# The design's numbering of the twelve move commits (design.md, section 5), after the review of
# d71942e. The draft's numbering was, in this order: utils-validate.R, store.R, utils-git.R,
# utils-sha.R, manifest.R, conn-class.R, pull-push.R, heal.R, write-steps.R, conn.R, read_write.R,
# lineage-commands.R; it added a wrong-way call at moves 2, 4 and 7.
design_order <- c("utils-validate.R", "utils-git.R", "manifest.R", "conn-class.R", "heal.R",
                  "write-steps.R", "conn.R", "store.R", "pull-push.R", "read_write.R",
                  "lineage-commands.R", "utils-sha.R")
stopifnot(setequal(design_order, names(moves)))

file_of <- setNames(c(x$from_file, x$to_file), c(x$from, x$to))
file_of <- file_of[!duplicated(names(file_of))]
wrong_now <- function(f) {
  w <- which(file_block[f[x$to]] > file_block[f[x$from]])
  if (!length(w)) return(character())
  paste(x$from[w], "->", x$to[w])
}
start <- wrong_now(file_of)
cat("wrong-way calls at the start:", length(start), "\n")

args <- as.integer(commandArgs(trailingOnly = TRUE))
if (!length(args)) args <- seq_along(design_order)
f <- file_of
ok <- TRUE
cleared <- list()
allowed_file <- "tests/testthat/layering/allowed-calls.txt"
if (file.exists(allowed_file)) {
  allowed <- trimws(readLines(allowed_file))
  allowed <- allowed[nzchar(allowed) & !startsWith(allowed, "#")]
  cat("the allowed list matches the measured wrong-way calls:", setequal(allowed, start), "\n")
}
for (i in args) {
  dest <- design_order[i]
  f[intersect(moves[[dest]], names(f))] <- dest
  prev <- if (exists("now")) now else start
  now <- wrong_now(f)
  added <- setdiff(now, start)
  cleared[[dest]] <- setdiff(prev, now)
  cat(sprintf("move %2d (%s): %d wrong-way calls left%s\n", i, dest, length(now),
              if (length(added)) paste0(", ADDS: ", paste(added, collapse = "; ")) else ""))
  if (length(added)) ok <- FALSE
}
cat(if (ok) "order OK: no move adds a wrong-way call\n" else "order FAILS\n")
cat("\nAllowed lines each move clears:\n")
for (i in args) {
  dest <- design_order[i]
  cat(sprintf("move %d, %s (%d):\n", i, dest, length(cleared[[dest]])))
  if (length(cleared[[dest]])) cat(paste0("  ", cleared[[dest]]), sep = "\n")
}
