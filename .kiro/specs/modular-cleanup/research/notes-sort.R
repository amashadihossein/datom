# Task 5's sorting list: where each note in dev/engineering-notes.md goes.
# Each note is named by the line it starts on (at b134cf0..e4aefb9, the file is
# unchanged since dev). Writes research/notes-sorting-list.md.
# Run from the datom folder: Rscript .kiro/specs/modular-cleanup/research/notes-sort.R
lines <- readLines("dev/engineering-notes.md")

# line = destination; "rules" / "testing" / "docs" or a block name. A second
# value after "|" is the other place the index also names.
sort <- c(
  # Workspace and workflow notes
  "35" = "rules", "53" = "background", "61" = "index", "66" = "releasing",
  # Unheaded bullets under "Gotchas"
  "85" = "rules", "95" = "documents", "110" = "rules", "120" = "rules|testing", "124" = "rules",
  "125" = "git", "126" = "git", "127" = "git", "128" = "rules", "129" = "rules",
  "130" = "inspect", "131" = "sync|lineage", "132" = "lineage", "133" = "lineage|tables",
  "134" = "git", "135" = "documents", "136" = "documents", "148" = "documents", "154" = "documents",
  "163" = "write protocol", "164" = "sync|write protocol", "165" = "governance",
  "166" = "documents|repo admin", "167" = "repo admin", "168" = "storage", "169" = "storage",
  "170" = "storage", "171" = "storage", "172" = "storage", "173" = "storage", "174" = "storage",
  "175" = "storage", "176" = "storage", "177" = "governance", "178" = "governance",
  "179" = "connection|governance", "180" = "storage", "181" = "repo admin", "182" = "connection",
  "183" = "governance", "184" = "governance", "185" = "governance", "186" = "repo admin",
  "187" = "repo admin|governance", "188" = "write protocol", "189" = "governance",
  "190" = "repo admin", "191" = "repo admin", "192" = "rules", "193" = "governance",
  "194" = "governance", "195" = "governance", "196" = "write protocol", "197" = "governance",
  "198" = "storage", "199" = "governance", "201" = "write protocol", "202" = "write protocol",
  "203" = "git", "204" = "git", "205" = "git|connection", "206" = "git", "207" = "git",
  "208" = "git", "209" = "rules", "210" = "git", "211" = "storage", "212" = "rules|storage",
  "213" = "documents|storage", "214" = "connection", "215" = "storage",
  "216" = "write protocol|documents", "217" = "storage", "219" = "rules|documents",
  "229" = "rules", "234" = "docs", "235" = "rules|docs", "236" = "docs", "237" = "docs",
  "238" = "governance", "239" = "documents", "240" = "repo admin", "241" = "documents",
  "242" = "testing", "244" = "documents|governance", "246" = "testing", "262" = "testing",
  "275" = "rules", "288" = "rules",
  # Headed notes
  "296" = "identity", "434" = "identity", "486" = "testing", "518" = "testing|rules",
  "547" = "documents|testing", "588" = "rules", "666" = "documents", "696" = "rules|documents",
  "749" = "storage|testing", "759" = "testing", "778" = "rules", "796" = "testing", "864" = "testing",
  "872" = "rules|sets", "891" = "git|testing", "956" = "git", "977" = "documents|write protocol",
  "1001" = "testing", "1013" = "rules", "1053" = "testing", "1091" = "testing", "1125" = "testing",
  "1177" = "testing", "1202" = "testing", "1227" = "testing", "1256" = "docs", "1284" = "testing",
  "1316" = "background", "1331" = "storage|connection", "1364" = "documents|write protocol",
  "1386" = "testing", "1395" = "write protocol", "1472" = "write protocol"
)

title <- function(n) {
  i <- as.integer(n)
  x <- lines[i]
  # A bold title may run onto the next lines; join until it closes.
  if (!startsWith(x, "### ")) {
    k <- i
    while (lengths(regmatches(x, gregexpr("\\*\\*", x))) < 2 && k < i + 3) {
      k <- k + 1
      x <- paste(x, trimws(lines[k]))
    }
  }
  x <- sub("^### ", "", x)
  x <- sub("^- \\*\\*", "", x)
  x <- sub("^\\*\\*", "", x)
  x <- sub("\\*\\*.*$", "", x)
  x <- gsub("`", "", x)
  x <- trimws(sub("[:.]+$", "", x))
  if (nchar(x) > 160) paste0(substr(x, 1, 157), "...") else x
}

# Check every note in the file is sorted once.
starts <- c(
  grep("^\\*\\*", lines[28:82]) + 27L,
  grep("^- \\*\\*", lines[83:295]) + 82L,
  grep("^### ", lines)
)
unsorted <- setdiff(as.character(starts), names(sort))
extra <- setdiff(names(sort), as.character(starts))
if (length(unsorted) || length(extra)) {
  stop("unsorted lines: ", paste(unsorted, collapse = ", "), "; not a note start: ", paste(extra, collapse = ", "))
}

dest <- sub("\\|.*$", "", sort)
also <- ifelse(grepl("\\|", sort), sub("^.*\\|", "", sort), "")
order_dest <- c("index", "background", "releasing", "rules", "testing", "docs", "identity", "foundation", "storage", "git", "documents", "governance",
                "write protocol", "connection", "tables", "sets", "lineage", "sync", "inspect",
                "repo admin")
stopifnot(all(dest %in% order_dest), all(also[nzchar(also)] %in% order_dest))
kind <- ifelse(as.integer(names(sort)) < 83, "workspace",
               ifelse(as.integer(names(sort)) < 296, "bullet", "headed"))

# Size of each destination: a note runs from its start line to the next note's start
# (or the end of its section).
bounds <- sort(unique(c(as.integer(names(sort)), 83L, length(lines) + 1L)))
size <- vapply(names(sort), function(n) {
  s <- as.integer(n)
  e <- bounds[bounds > s][1] - 1L
  sum(nchar(lines[s:e])) + (e - s + 1L)
}, numeric(1))
sz <- tapply(size, factor(dest, levels = order_dest), sum)
when <- c(rules = "any `.R` file", testing = "a file under `tests/testthat/`",
          docs = "a vignette, `_pkgdown.yml` or `NEWS.md`", index = "any `.R` file (the index)", background = "never; read on demand (`dev/conventions-background.md`)", releasing = "never; read on demand (`dev/releasing.md`)", identity = "`hashable.R`, `hashable-set.R` or `utils-sha.R`")
loads <- function(d) if (d %in% names(when)) when[[d]] else "one of the block's `R/` files"
out <- c(
  "# Sorting list: `dev/engineering-notes.md` (task 5, R1.3)",
  "",
  "**Status**: draft, for the owner's review. Nothing has been split.",
  "",
  sprintf("All %d notes in the file at `e4aefb9`: %d headed notes, %d one-paragraph bullets under",
          length(sort), sum(kind == "headed"), sum(kind == "bullet")),
  sprintf("\"Gotchas\", and %d workspace notes. Generated by `research/notes-sort.R`, which checks that",
          sum(kind == "workspace")),
  "every note is sorted exactly once.",
  "",
  "**Rule**: a note about one block's code goes to that block's file (by where the code lives now,",
  "after the moves); a note about tests, probes or dev scripts to `testing.md`; one that applies to",
  "any R code to `rules.md`; one about vignettes, pkgdown or NEWS to `docs.md`. \"Also\" names the",
  "other place a note fits; the index lists the note under both.",
  "",
  "| Destination | Notes | Size (characters) | Loads when |",
  "|---|---|---|---|",
  vapply(order_dest, function(d) sprintf("| %s | %d | %s | %s |", d, sum(dest == d), format(sum(size[dest == d]), big.mark = ","), loads(d)), ""),
  "",
  sprintf("Today all %s characters load whenever any `.R` file is open. After the split, editing `R/heal.R` loads `rules.md`, the write protocol notes and the index; editing a test loads `rules.md`, `testing.md` and the index. The `tables` block has no notes, so it gets no file.", format(sum(nchar(lines)) + length(lines), big.mark = ",")),
  ""
)
for (d in order_dest) {
  idx <- which(dest == d)
  if (!length(idx)) next
  out <- c(out, sprintf("## %s (%d)", d, length(idx)), "", "| Line | Kind | Note | Also |", "|---|---|---|---|")
  out <- c(out, sprintf("| %s | %s | %s | %s |", names(sort)[idx], kind[idx],
                        vapply(names(sort)[idx], title, ""), also[idx]))
  out <- c(out, "")
}
writeLines(out, ".kiro/specs/modular-cleanup/research/notes-sorting-list.md")
print(table(factor(dest, levels = order_dest)))

