# Which section-header comments ("# --- ... ---") would be left over a section whose functions all
# move? (modular-cleanup, design review of d71942e, point 5)
# Run from the datom folder: Rscript .kiro/specs/modular-cleanup/research/orphan-headers.R
src <- readLines(".kiro/specs/modular-cleanup/research/simulate-moves.R")
eval(parse(text = src[grep("^moves <- list", src):(grep("^all_fns <-", src) - 1)]))
moved <- unlist(moves)
for (f in list.files("R", "[.]R$", full.names = TRUE)) {
  lines <- readLines(f)
  hdr <- grep("^# ---", lines)
  if (!length(hdr)) next
  defs <- grep("^[.a-zA-Z_][.a-zA-Z0-9_]* <- ", lines)
  def_names <- sub(" <- .*", "", lines[defs])
  ends <- c(hdr[-1] - 1, length(lines))
  for (i in seq_along(hdr)) {
    inside <- def_names[defs > hdr[i] & defs <= ends[i]]
    if (!length(inside)) next
    n_moved <- sum(inside %in% moved)
    if (n_moved == 0) next
    cat(sprintf("%s:%d %s\n   %d of %d definitions move%s\n", basename(f), hdr[i],
                substr(lines[hdr[i]], 1, 60), n_moved, length(inside),
                if (n_moved == length(inside)) "  <- header left over an empty section" else ""))
  }
}
