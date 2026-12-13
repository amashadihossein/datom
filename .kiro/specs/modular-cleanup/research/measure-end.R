# Measure the call graph by file and by block, reading the blocks from
# blocks.txt (R3.5). Run from the datom folder:
#   Rscript .kiro/specs/modular-cleanup/research/measure-end.R
suppressMessages(pkgload::load_all(quiet = TRUE))
source("tests/testthat/helper-layering.R")
b <- layering_read_blocks("tests/testthat/layering/blocks.txt")
g <- layering_graph()
e <- g$edges
ff <- g$file_of[e$from]
ft <- g$file_of[e$to]
fe <- unique(data.frame(a = ff, b = ft)[ff != ft, ])
files <- unique(g$file_of)
reach <- function(s, fwd, edges) {
  seen <- s
  fr <- s
  while (length(fr)) {
    n <- setdiff(if (fwd) edges$b[edges$a %in% fr] else edges$a[edges$b %in% fr], seen)
    seen <- c(seen, n)
    fr <- n
  }
  seen
}
scc <- function(nodes, edges) {
  left <- nodes
  out <- list()
  while (length(left)) {
    v <- left[1]
    cp <- intersect(reach(v, TRUE, edges), reach(v, FALSE, edges))
    out[[length(out) + 1]] <- cp
    left <- setdiff(left, cp)
  }
  out
}
fk <- scc(files, fe)
be <- unique(data.frame(a = b$file_block[ff], b = b$file_block[ft]))
be <- be[be$a != be$b, ]
bk <- scc(b$order, be)
cat("functions:", length(g$fns), " calls:", nrow(e), " files:", length(files), "\n")
cat("wrong-way calls:", length(layering_wrong_way(g, b)), "\n")
cat("blocks in the largest loop:", max(lengths(bk)), "of", length(b$order), "\n")
cat("largest file knot:", max(lengths(fk)), "of", length(files), "\n")
for (k in Filter(function(z) length(z) > 1, fk)) cat("  knot:", paste(sort(k), collapse = " + "), "\n")
cat("ripple reach:", round(mean(vapply(files, function(f) length(reach(f, FALSE, fe)) / length(files), 0)), 2), "\n")
