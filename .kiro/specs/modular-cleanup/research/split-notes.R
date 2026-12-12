# Task 5: split dev/engineering-notes.md by the approved sorting list
# (research/notes-sort.R, after the review of 1567e8d). Every note is copied
# verbatim from the committed file. Writes:
#   dev/notes/<name>.md, one per destination with notes
#   .kiro/steering/notes-<name>.md, the fileMatch rule that loads it
#   dev/engineering-notes.md, rewritten as the index of every note
#   two sections appended to dev/conventions-background.md, one to dev/releasing.md
# Run from the datom folder on a tree where dev/engineering-notes.md is as
# committed: Rscript .kiro/specs/modular-cleanup/research/split-notes.R
source(".kiro/specs/modular-cleanup/research/notes-sort.R")
committed <- system2("git", c("show", "HEAD:dev/engineering-notes.md"), stdout = TRUE)
stopifnot(identical(committed, lines))
names(also) <- names(sort)
names(dest) <- names(sort)

span <- function(n) {
  s <- as.integer(n)
  e <- bounds[bounds > s][1] - 1L
  x <- lines[s:e]
  while (length(x) && !nzchar(trimws(x[length(x)]))) x <- x[-length(x)]
  x
}
slug <- function(d) gsub(" ", "-", d)
blocks <- layering_read_blocks <- NULL
source("tests/testthat/helper-layering.R")
blocks <- layering_read_blocks("tests/testthat/layering/blocks.txt")

about <- c(
  rules = "Rules for any R code in datom: R and package traps that apply whatever file you edit.",
  testing = "Writing tests, probes and dev scripts: how a test can pass while checking nothing, and how to probe a guard.",
  docs = "Vignettes, pkgdown and the documentation build.",
  identity = "Version identity: how table versions (cv1) and set versions (sv1) are hashed. Read before touching the hashing code.",
  storage = "The storage block: S3 and local backends, credentials, store objects, storage keys.",
  git = "The git block: git2r behaviour, commits, identity, remotes.",
  documents = "The documents block: metadata.json, version history, the manifest, forward compatibility, the connection object's fields.",
  governance = "The governance block: ref.json, governance.json, projects, and what moved to datomanager.",
  "write protocol" = "The write protocol block: heal, pull and push, and the steps every write shares; interrupted commands.",
  connection = "The connection block: opening a connection, the developer and reader paths, the data location.",
  lineage = "The lineage block: parents and source lineage.",
  sync = "The sync block: datom_sync() and datom_pull().",
  inspect = "The inspect block: validate, query, summary.",
  "repo admin" = "The repo admin block: datom_init_repo(), datom_clone() and the datom_repo_* commands."
)
patterns <- function(d) {
  if (d == "rules") return("'**/*.R'")
  if (d == "testing") return("'**/tests/testthat/**'")
  if (d == "docs") return("['**/vignettes/**', '_pkgdown.yml', 'NEWS.md']")
  files <- if (d == "identity") c("hashable.R", "hashable-set.R", "utils-sha.R") else
    names(blocks$file_block)[blocks$file_block == d]
  paste0("[", paste0("'**/R/", files, "'", collapse = ", "), "]")
}

note_files <- setdiff(unique(dest), c("index", "background", "releasing"))
dir.create("dev/notes", showWarnings = FALSE)
written <- character()
for (d in order_dest[order_dest %in% note_files]) {
  ids <- names(sort)[dest == d]
  ids <- ids[order(as.integer(ids))]
  body <- unlist(lapply(ids, function(n) c(span(n), "")))
  path <- file.path("dev/notes", paste0(slug(d), ".md"))
  label <- if (d %in% c("rules", "testing", "docs", "identity")) d else paste(d, "block")
  writeLines(c(
    paste0("# Engineering notes: ", label),
    "",
    about[[d]],
    paste0("Loaded when ", loads(d), " is open (`.kiro/steering/notes-", slug(d), ".md`). Every note, ",
           "and where it lives: `dev/engineering-notes.md`."),
    "",
    body
  ), path)
  writeLines(c(
    "---",
    "inclusion: fileMatch",
    paste0("fileMatchPattern: ", patterns(d)),
    "---",
    "",
    paste0("# datom -- engineering notes: ", label, " (on demand)"),
    "",
    paste0("Loaded when ", loads(d), " is in context. ", about[[d]]),
    "",
    paste0("#[[file:", path, "]]")
  ), file.path(".kiro/steering", paste0("notes-", slug(d), ".md")))
  written <- c(written, path)
}

# The notes that go to the always-loaded rules' background, and to releasing.md.
bg <- c(
  "", "## Long commit messages", "",
  "The evidence behind Operational Discipline item 5a (long text in CLI calls goes in a temp file).",
  "Moved from `dev/engineering-notes.md` (modular-cleanup task 5).", "",
  span("53"), "",
  "## Line-number citations in a spec rot", "",
  "The evidence behind \"Cite code by function name\" (Operational Discipline item 0c). Moved from",
  "`dev/engineering-notes.md` (modular-cleanup task 5).", "",
  span("1316")
)
cat(paste0(bg, collapse = "\n"), "\n", file = "dev/conventions-background.md", append = TRUE, sep = "")
rel <- c("", "## In a git worktree, `.git` is a file", "",
         "Moved from `dev/engineering-notes.md` (modular-cleanup task 5).", "", span("66"))
cat(paste0(rel, collapse = "\n"), "\n", file = "dev/releasing.md", append = TRUE, sep = "")

# The index.
where_file <- function(d) switch(d,
  background = "`dev/conventions-background.md`",
  releasing = "`dev/releasing.md`",
  index = "this file",
  paste0("`dev/notes/", slug(d), ".md`"))
entry <- function(n) {
  a <- also[[n]]
  sprintf("- %s%s", title(n),
          if (nzchar(a)) paste0("; also relevant to ", where_file(a)) else "")
}
idx <- c(
  "# datom Engineering Notes: index",
  "",
  "Implementation gotchas and pitfalls, split by kind so a session loads only the notes for what it",
  "is editing (modular-cleanup task 5). This index loads whenever an `.R` file is open, so a session",
  "always sees that a note exists even when its file is not loaded. A citation of the form",
  "`dev/engineering-notes.md`, \"<heading>\" means the note listed here under that heading.",
  "",
  "| File | Holds | Loaded when |",
  "|---|---|---|",
  vapply(order_dest[order_dest %in% note_files], function(d) {
    sprintf("| %s | %s | %s |", where_file(d), about[[d]], loads(d))
  }, ""),
  "| `dev/conventions-background.md` | The reasons behind rules in `.github/copilot-instructions.md` | on demand |",
  "| `dev/releasing.md` | Release and CRAN steps | on demand |",
  "",
  "New notes go in the file for what they are about, with a line here.",
  "",
  span("61"),
  "",
  "## Every note, by file",
  ""
)
for (d in c(order_dest[order_dest %in% note_files], "background", "releasing")) {
  ids <- names(sort)[dest == d]
  if (!length(ids)) next
  ids <- ids[order(as.integer(ids))]
  idx <- c(idx, paste0("### ", where_file(d)), "", vapply(ids, entry, ""), "")
}
idx <- c(idx, "The header this file had before the split is kept in `dev/history.md`.")
writeLines(idx, "dev/engineering-notes.md")
hist <- c("", "## The engineering notes file before the split", "",
          "The header and workspace introduction of `dev/engineering-notes.md` as they stood before",
          "modular-cleanup task 5 split the notes into `dev/notes/`, kept verbatim:", "", lines[1:34])
cat(paste0(hist, collapse = "\n"), "\n", file = "dev/history.md", append = TRUE, sep = "")

cat("wrote", length(written), "notes files and steering rules\n")
sizes <- vapply(c("dev/engineering-notes.md", written), function(p) sum(nchar(readLines(p))) + length(readLines(p)), 0)
print(sizes)
