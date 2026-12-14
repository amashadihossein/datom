# Reading datom's blocks and calls, for the layering test (test-layering.R) and
# the map (dev/map.R, which sources this file). Defines functions only: nothing
# here runs when testthat loads the helpers.

# Read blocks.txt. Returns the block names in order, each file's block, and
# each block's purpose lines.
layering_read_blocks <- function(path) {
  lines <- trimws(readLines(path, warn = FALSE))
  lines <- lines[nzchar(lines) & !startsWith(lines, "#")]
  is_header <- grepl("^\\[.+\\]$", lines)
  if (length(lines) && !is_header[1]) {
    stop("blocks.txt: a line comes before the first [block]: ", lines[1])
  }
  order <- sub("^\\[(.+)\\]$", "\\1", lines[is_header])
  owner <- order[cumsum(is_header)]
  is_purpose <- !is_header & startsWith(lines, ">")
  is_file <- !is_header & !is_purpose
  files <- lines[is_file]
  if (anyDuplicated(files)) {
    stop("blocks.txt: listed twice: ", paste(unique(files[duplicated(files)]), collapse = ", "))
  }
  purpose <- lapply(setNames(order, order), function(b) {
    trimws(sub("^>", "", lines[is_purpose & owner == b]))
  })
  list(order = order, file_block = setNames(owner[is_file], files), purpose = purpose)
}

# Read the allowed wrong-way calls: one "caller -> callee" per line.
layering_read_allowed <- function(path) {
  lines <- trimws(readLines(path, warn = FALSE))
  lines[nzchar(lines) & !startsWith(lines, "#")]
}

# Every datom function, its file (NA when R kept no source reference), and the
# calls between datom functions. `originals` holds the real definition of any
# function swapped out while tests run (setup.R replaces .datom_s3_client with
# a network guard), so the graph reads datom's code, not the stand-in.
layering_graph <- function(ns = asNamespace("datom"), originals = list()) {
  objs <- ls(ns, all.names = TRUE)
  fn <- function(n) if (n %in% names(originals)) originals[[n]] else get(n, envir = ns)
  fns <- objs[vapply(objs, function(n) is.function(fn(n)), logical(1))]
  file_of <- vapply(fns, function(n) {
    f <- utils::getSrcFilename(fn(n))
    if (length(f)) basename(f) else NA_character_
  }, character(1))
  # A function passed by name, as in lapply(x, .datom_f), appears among the
  # variables rather than the functions, so both are read.
  calls <- lapply(fns, function(n) {
    g <- codetools::findGlobals(fn(n), merge = FALSE)
    to <- setdiff(intersect(unique(c(g$functions, g$variables)), fns), n)
    if (!length(to)) return(NULL)
    data.frame(from = n, to = to, stringsAsFactors = FALSE)
  })
  edges <- do.call(rbind, calls)
  if (is.null(edges)) edges <- data.frame(from = character(), to = character())
  list(fns = fns, file_of = file_of, edges = edges)
}

# Calls whose callee sits in a block later than the caller's, as
# "caller -> callee", sorted. Calls involving a file outside blocks.txt are
# left to layering_problems() to report.
layering_wrong_way <- function(graph, blocks) {
  e <- graph$edges
  rank <- setNames(seq_along(blocks$order), blocks$order)
  from_rank <- rank[blocks$file_block[graph$file_of[e$from]]]
  to_rank <- rank[blocks$file_block[graph$file_of[e$to]]]
  wrong <- which(!is.na(from_rank) & !is.na(to_rank) & to_rank > from_rank)
  # paste() of zero-length vectors returns " -> ", not nothing.
  if (!length(wrong)) return(character())
  sort(paste(e$from[wrong], "->", e$to[wrong]))
}

# Each block's notes steering rule (.kiro/steering/notes-<block>.md) must list
# exactly that block's files, so a moved or added file cannot leave its block's
# notes unloaded. A block with a notes file (dev/notes/<block>.md) must have the
# rule. Returns readable problem lines; empty when all is well.
layering_notes_problems <- function(steering_dir, notes_dir, blocks) {
  slug <- function(b) gsub(" ", "-", b)
  unlist(lapply(blocks$order, function(b) {
    rule <- file.path(steering_dir, paste0("notes-", slug(b), ".md"))
    has_notes <- file.exists(file.path(notes_dir, paste0(slug(b), ".md")))
    if (!file.exists(rule)) {
      return(if (has_notes) paste0("dev/notes/", slug(b), ".md has no steering rule notes-", slug(b), ".md") else character())
    }
    line <- grep("^fileMatchPattern:", readLines(rule, warn = FALSE), value = TRUE)
    listed <- regmatches(line, gregexpr("'\\*\\*/R/[^']+'", line))[[1]]
    listed <- sub("^'\\*\\*/R/", "", sub("'$", "", listed))
    want <- names(blocks$file_block)[blocks$file_block == b]
    c(
      if (length(setdiff(want, listed))) sprintf("notes-%s.md does not list %s", slug(b), paste(setdiff(want, listed), collapse = ", ")),
      if (length(setdiff(listed, want))) sprintf("notes-%s.md lists %s, not in [%s]", slug(b), paste(setdiff(listed, want), collapse = ", "), b)
    )
  }))
}

# Everything the layering test refuses, as readable lines; empty when all is well.
layering_problems <- function(graph, blocks, allowed) {
  no_file <- graph$fns[is.na(graph$file_of)]
  if (length(no_file)) {
    return(paste0(
      "no source file for ", length(no_file), " of ", length(graph$fns),
      " functions, so their calls cannot be placed: ", paste(no_file, collapse = ", ")
    ))
  }
  files <- unique(graph$file_of)
  unlisted <- setdiff(files, names(blocks$file_block))
  empty <- setdiff(names(blocks$file_block), files)
  wrong <- layering_wrong_way(graph, blocks)
  block_of <- function(fn) blocks$file_block[[graph$file_of[[fn]]]]
  new_wrong <- vapply(setdiff(wrong, allowed), function(w) {
    ends <- strsplit(w, " -> ", fixed = TRUE)[[1]]
    paste0("wrong-way call ", w, ": [", block_of(ends[1]), "] calls [", block_of(ends[2]),
           "], a later block")
  }, character(1), USE.NAMES = FALSE)
  say <- function(x, fmt) if (length(x)) sprintf(fmt, x) else character()
  c(
    say(unlisted, "%s holds functions but is not in blocks.txt"),
    say(empty, "%s is in blocks.txt but holds no function"),
    new_wrong,
    say(setdiff(allowed, wrong),
        "allowed-calls.txt lists %s, which is no longer a wrong-way call: delete the line")
  )
}
