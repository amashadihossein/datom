# Does anything in R/ depend on the order files are loaded in? (modular-cleanup R4.7)
# A top-level expression that is not a plain function definition runs at load time; if it reads a
# name defined in another file, moving files could change what it sees.
# Run from the datom folder: Rscript .kiro/specs/modular-cleanup/research/file-order-check.R
fs <- list.files("R", "[.]R$", full.names = TRUE)
defs <- list()
runs <- list()
for (f in fs) {
  for (x in as.list(parse(f, keep.source = FALSE))) {
    is_assign <- is.call(x) && (identical(x[[1]], as.name("<-")) || identical(x[[1]], as.name("=")))
    if (is_assign && is.name(x[[2]])) {
      defs[[as.character(x[[2]])]] <- basename(f)
      rhs <- x[[3]]
      if (!(is.call(rhs) && identical(rhs[[1]], as.name("function")))) {
        runs[[length(runs) + 1]] <- list(file = basename(f), name = as.character(x[[2]]), expr = rhs)
      }
    } else {
      runs[[length(runs) + 1]] <- list(file = basename(f), name = "<not an assignment>", expr = x)
    }
  }
}
cat("top-level expressions that run at load time (other than function definitions):",
    length(runs), "\n")
for (r in runs) {
  used <- intersect(all.names(r$expr), names(defs))
  other <- used[vapply(used, function(u) defs[[u]] != r$file, logical(1))]
  cat(sprintf("  %-22s %-40s reads from other files: %s\n", r$file, r$name,
              if (length(other)) paste(sprintf("%s (%s)", other, unlist(defs[other])), collapse = ", ")
              else "none"))
}
