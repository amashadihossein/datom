# Find living-doc lines that cite a datom function next to an R/ file it no
# longer lives in (review of eb6a354, point 1). Closed specs are not searched.
# A function and the nearest R/ file that follows it within 80 characters are
# taken as a citation; each hit is then checked by hand.
#   Rscript .kiro/specs/modular-cleanup/research/stale-citations.R
suppressMessages(pkgload::load_all(quiet = TRUE))
ns <- asNamespace("datom")
fns <- Filter(function(n) is.function(get(n, ns)), ls(ns, all.names = TRUE))
file_of <- vapply(fns, function(n) basename(utils::getSrcFilename(get(n, ns))), "")
docs <- c(Sys.glob("dev/*.md"), Sys.glob("dev/notes/*.md"), Sys.glob(".github/*.md"),
          Sys.glob(".kiro/steering/*.md"), "CONTRIBUTING.md")
docs <- setdiff(docs, "dev/map.md")
for (d in docs) {
  lines <- readLines(d, warn = FALSE)
  for (i in seq_along(lines)) {
    x <- lines[i]
    m <- gregexpr("\\.?datom_[A-Za-z0-9_.]+\\(", x)[[1]]
    if (m[1] < 0) next
    for (k in seq_along(m)) {
      name <- sub("\\($", "", substr(x, m[k], m[k] + attr(m, "match.length")[k] - 1))
      if (!name %in% names(file_of)) next
      rest <- substr(x, m[k], m[k] + 80)
      f <- regmatches(rest, regexpr("R/[A-Za-z0-9_.-]+\\.R", rest))
      if (!length(f)) next
      # Stop at the next function name: the file belongs to that one.
      nxt <- regexpr("\\.?datom_[A-Za-z0-9_.]+\\(", substring(rest, attr(m, "match.length")[k] + 1))
      fpos <- regexpr("R/[A-Za-z0-9_.-]+\\.R", rest)
      if (nxt > 0 && nxt + attr(m, "match.length")[k] < fpos) next
      if (basename(f) != file_of[[name]]) {
        cat(sprintf("%s:%d  %s cited with %s, lives in R/%s\n", d, i, name, f, file_of[[name]]))
      }
    }
  }
}
