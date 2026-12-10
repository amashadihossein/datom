# Measure datom's call graph by file and by block (modular-cleanup, design research).
# Run from the datom folder: Rscript .kiro/specs/modular-cleanup/research/measure.R
suppressMessages(pkgload::load_all(quiet = TRUE))
ns <- asNamespace("datom")

blocks <- list(
  foundation = c("utils-validate.R", "utils-path.R", "hashable.R", "hashable-set.R",
                 "manifest-upgrade.R", "lineage.R", "datom-package.R", "example-data.R"),
  storage = c("utils-local.R", "credentials.R", "utils-s3.R", "utils-storage.R", "store.R",
              "storage.R"),
  git = "utils-git.R",
  documents = c("utils-sha.R", "version-commit.R", "forward-compat.R", "manifest-rebuild.R"),
  governance = c("governance_json.R", "ref.R", "utils-gov.R", "projects.R"),
  write_protocol = "heal.R",
  connection = "conn.R",
  tables = "read_write.R",
  sets = c("set.R", "set-draft.R", "set-edit.R", "set-members.R", "member.R", "sync-set.R"),
  lineage = character(),
  sync = "sync.R",
  inspect = c("validate.R", "query.R", "summary.R"),
  repo_admin = "repo.R"
)
block_of_file <- setNames(rep(seq_along(blocks), lengths(blocks)), unlist(blocks))
block_name <- names(blocks)

objs <- ls(ns, all.names = TRUE)
funs <- objs[vapply(objs, function(n) is.function(get(n, ns)), logical(1))]
file_of <- vapply(funs, function(n) {
  s <- utils::getSrcFilename(get(n, ns))
  if (length(s)) s else NA_character_
}, "")
cat("functions:", length(funs), " without a source file:", sum(is.na(file_of)), "\n")
if (any(is.na(file_of))) print(funs[is.na(file_of)])

# A call is a reference to another namespace function, either called or passed by name
# (lapply(x, .datom_f) shows up as a variable, not a function, in findGlobals()).
edges <- do.call(rbind, lapply(funs[!is.na(file_of)], function(n) {
  g <- codetools::findGlobals(get(n, ns), merge = FALSE)
  callee <- intersect(unique(c(g$functions, g$variables)), funs)
  callee <- setdiff(callee, n)
  if (!length(callee)) return(NULL)
  data.frame(from = n, to = callee, stringsAsFactors = FALSE)
}))
edges <- edges[!is.na(file_of[edges$to]), ]
edges$from_file <- file_of[edges$from]
edges$to_file <- file_of[edges$to]
edges$from_block <- block_of_file[edges$from_file]
edges$to_block <- block_of_file[edges$to_file]
cat("files not in a block:", setdiff(unique(file_of), names(block_of_file)), "\n")
cat("calls between functions:", nrow(edges), "\n")

wrong <- edges[edges$to_block > edges$from_block, ]
cat("wrong-way calls:", nrow(wrong), "\n")
pairs <- sort(table(paste(block_name[wrong$from_block], "->", block_name[wrong$to_block])),
              decreasing = TRUE)
print(pairs)

# Strongly connected components on a graph given as a from/to edge list.
scc <- function(nodes, from, to) {
  reach <- function(start, fwd) {
    seen <- start
    frontier <- start
    while (length(frontier)) {
      nxt <- if (fwd) to[from %in% frontier] else from[to %in% frontier]
      nxt <- setdiff(nxt, seen)
      seen <- c(seen, nxt)
      frontier <- nxt
    }
    seen
  }
  left <- nodes
  comps <- list()
  while (length(left)) {
    v <- left[1]
    comp <- intersect(reach(v, TRUE), reach(v, FALSE))
    comps[[length(comps) + 1]] <- comp
    left <- setdiff(left, comp)
  }
  comps
}

fe <- unique(edges[edges$from_file != edges$to_file, c("from_file", "to_file")])
fcomps <- scc(unique(c(file_of[!is.na(file_of)])), fe$from_file, fe$to_file)
big <- fcomps[[which.max(lengths(fcomps))]]
cat("files:", length(unique(file_of)), " largest file knot:", length(big), "\n")
print(sort(big))
others <- Filter(function(x) length(x) > 1 && !identical(x, big), fcomps)
if (length(others)) { cat("other file knots:\n"); print(others) }

be <- unique(edges[edges$from_block != edges$to_block, c("from_block", "to_block")])
bcomps <- scc(seq_along(blocks), be$from_block, be$to_block)
bbig <- bcomps[[which.max(lengths(bcomps))]]
cat("blocks in the largest loop:", length(bbig), "of", length(blocks), "\n")
print(block_name[sort(bbig)])

# Ripple reach: average share of files that can reach a given file through callers.
files <- unique(file_of[!is.na(file_of)])
reach_back <- function(f) {
  seen <- f
  frontier <- f
  while (length(frontier)) {
    nxt <- setdiff(fe$from_file[fe$to_file %in% frontier], seen)
    seen <- c(seen, nxt)
    frontier <- nxt
  }
  length(seen) / length(files)
}
cat("ripple reach (mean share of files affected):", round(mean(vapply(files, reach_back, 0)), 2),
    "\n")

saveRDS(list(edges = edges, wrong = wrong), "/tmp/modular-measure.rds")
writeLines(sort(paste(wrong$from, "->", wrong$to)), "/tmp/modular-wrong.txt")
