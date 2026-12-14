# Prove that moving functions between R/ files changed nothing else.
#
#   Rscript dev/move-check.R record <file.rds>    before the move
#   Rscript dev/move-check.R compare <file.rds>   after it
#
# Run from the package folder. `record` saves three records; `compare` rebuilds
# them and reports every difference, exiting with status 1 if there is one.
#
# 1. The loaded package: each function's code (source references removed) and
#    its source text, which identical() would ignore; every other value as it
#    is; datom's own environments by their contents.
# 2. The source: each top-level definition in R/, with the comment lines
#    directly above it (roxygen included), and its file. Roxygen is not part of
#    the loaded package, so only this record shows it moved unchanged.
# 3. Loose comments: comment blocks not directly above a definition, such as
#    section headers, counted with repeats.
#
# A definition or loose comment may change file; nothing may change text. Each
# name must be defined in one file only (R keeps one of two copies silently).
# Written for the modular-cleanup spec (design section 4).

main <- function(args) {
  if (length(args) != 2 || !args[1] %in% c("record", "compare")) {
    stop("usage: Rscript dev/move-check.R record|compare <file.rds>")
  }
  now <- mc_record(".")
  if (args[1] == "record") {
    saveRDS(now, args[2])
    cat("recorded", length(now$ns), "namespace objects,", nrow(now$src), "definitions,",
        nrow(now$loose), "loose comments to", args[2], "\n")
    return(invisible(TRUE))
  }
  before <- readRDS(args[2])
  report <- mc_compare(before, now)
  cat(report$lines, sep = "\n")
  if (!report$ok) quit(status = 1)
  invisible(TRUE)
}

# Objects R and devtools add to every namespace; not datom's.
mc_skip <- c(".__NAMESPACE__.", ".__S3MethodsTable__.", ".__DEVTOOLS__")

mc_record <- function(pkg) {
  suppressMessages(pkgload::load_all(pkg, quiet = TRUE, export_all = FALSE))
  ns <- asNamespace("datom")
  names <- setdiff(ls(ns, all.names = TRUE), mc_skip)
  ns_rec <- lapply(setNames(names, names), function(n) mc_value(get(n, envir = ns)))
  files <- sort(list.files(file.path(pkg, "R"), "[.][Rr]$", full.names = TRUE))
  parsed <- lapply(files, mc_parse_file)
  list(
    ns = ns_rec,
    src = do.call(rbind, lapply(parsed, `[[`, "defs")),
    loose = do.call(rbind, lapply(parsed, `[[`, "loose"))
  )
}

mc_value <- function(x) {
  if (is.function(x)) {
    src <- attr(x, "srcref")
    return(list(
      kind = "function",
      code = deparse(utils::removeSource(x)),
      text = if (is.null(src)) NA_character_ else as.character(src)
    ))
  }
  if (is.environment(x)) {
    contents <- as.list(x, all.names = TRUE, sorted = TRUE)
    return(list(kind = "environment", contents = lapply(contents, mc_value)))
  }
  # A list may hold functions (.datom_manifest_upgrade_steps does), whose
  # enclosing environment differs between R sessions, so look inside it.
  if (is.list(x)) {
    return(list(kind = "list", attrs = attributes(x), items = lapply(unclass(x), mc_value)))
  }
  list(kind = "value", value = x)
}

# Split one file into definitions (with their attached comments) and loose
# comment blocks.
mc_parse_file <- function(path) {
  lines <- readLines(path, warn = FALSE)
  exprs <- parse(path, keep.source = TRUE)
  refs <- attr(exprs, "srcref")
  first <- vapply(refs, function(r) r[1], integer(1))
  last <- vapply(refs, function(r) r[3], integer(1))
  is_comment <- grepl("^\\s*#", lines)
  in_expr <- logical(length(lines))
  in_expr[unlist(Map(seq, first, last))] <- TRUE

  # The comment lines directly above each expression, with no blank line between.
  attached_from <- vapply(first, function(s) {
    i <- s - 1L
    while (i >= 1L && is_comment[i] && !in_expr[i]) i <- i - 1L
    i + 1L
  }, integer(1))
  attached <- logical(length(lines))
  attached[unlist(Map(function(a, s) if (a < s) seq(a, s - 1L) else integer(), attached_from, first))] <- TRUE

  file <- basename(path)
  texts <- vapply(seq_along(exprs), function(i) {
    paste(lines[attached_from[i]:last[i]], collapse = "\n")
  }, character(1))
  keys <- vapply(seq_along(exprs), function(i) {
    x <- exprs[[i]]
    is_assign <- is.call(x) && (identical(x[[1]], as.name("<-")) || identical(x[[1]], as.name("=")))
    if (is_assign && is.name(x[[2]])) as.character(x[[2]]) else paste0("<expr> ", texts[i])
  }, character(1))
  defs <- data.frame(key = keys, file = rep(file, length(keys)), text = texts,
                     stringsAsFactors = FALSE)

  loose_line <- is_comment & !in_expr & !attached
  runs <- rle(loose_line)
  ends <- cumsum(runs$lengths)
  starts <- ends - runs$lengths + 1L
  blocks <- vapply(which(runs$values), function(k) {
    paste(lines[starts[k]:ends[k]], collapse = "\n")
  }, character(1))
  loose <- data.frame(file = rep(file, length(blocks)), text = blocks, stringsAsFactors = FALSE)
  list(defs = defs, loose = loose)
}

mc_compare <- function(before, after) {
  out <- character()
  bad <- character()

  # 1. The loaded package.
  gone <- setdiff(names(before$ns), names(after$ns))
  added <- setdiff(names(after$ns), names(before$ns))
  both <- intersect(names(before$ns), names(after$ns))
  changed <- both[!vapply(both, function(n) identical(before$ns[[n]], after$ns[[n]]), logical(1))]
  bad <- c(bad,
           sprintf("namespace: %s is gone", gone),
           sprintf("namespace: %s is new", added),
           sprintf("namespace: %s changed (code, source text or value)", changed))

  # 2. The source definitions.
  dup <- unique(after$src$key[duplicated(after$src$key)])
  bad <- c(bad, sprintf("source: %s is defined in more than one file (%s)", dup,
                        vapply(dup, function(k) paste(after$src$file[after$src$key == k], collapse = ", "), "")))
  b <- before$src[!duplicated(before$src$key), ]
  a <- after$src[!duplicated(after$src$key), ]
  bad <- c(bad,
           sprintf("source: %s is gone", setdiff(b$key, a$key)),
           sprintf("source: %s is new", setdiff(a$key, b$key)))
  common <- intersect(b$key, a$key)
  bt <- setNames(b$text, b$key)
  at <- setNames(a$text, a$key)
  bf <- setNames(b$file, b$key)
  af <- setNames(a$file, a$key)
  edited <- common[bt[common] != at[common]]
  bad <- c(bad, sprintf("source: %s changed text (code, comments or roxygen above it)", edited))
  moved <- common[bf[common] != af[common]]
  label <- function(k) sub("\n.*", "", k)
  out <- c(out, sprintf("moved: %s  %s -> %s", vapply(moved, label, ""), bf[moved], af[moved]))

  # 3. Loose comments, counted with repeats.
  count <- function(x) table(factor(x, levels = sort(unique(c(before$loose$text, after$loose$text)))))
  cb <- count(before$loose$text)
  ca <- count(after$loose$text)
  diff_text <- names(cb)[as.integer(cb) != as.integer(ca)]
  bad <- c(bad, sprintf("loose comment: \"%s\" appeared %d time(s), now %d",
                        vapply(diff_text, label, ""), as.integer(cb[diff_text]), as.integer(ca[diff_text])))
  same_count <- setdiff(names(cb), diff_text)
  relocated <- same_count[vapply(same_count, function(t) {
    !identical(sort(before$loose$file[before$loose$text == t]), sort(after$loose$file[after$loose$text == t]))
  }, logical(1))]
  out <- c(out, sprintf("moved loose comment: \"%s\"  %s -> %s", vapply(relocated, label, ""),
                        vapply(relocated, function(t) paste(sort(before$loose$file[before$loose$text == t]), collapse = ","), ""),
                        vapply(relocated, function(t) paste(sort(after$loose$file[after$loose$text == t]), collapse = ","), "")))

  ok <- !length(bad)
  summary <- sprintf("move check: %s. %d definitions moved, %d loose comments moved, %d problems.",
                     if (ok) "PASS" else "FAIL", length(moved), length(relocated), length(bad))
  list(ok = ok, lines = c(out, if (length(bad)) paste("PROBLEM", bad), summary))
}

if (sys.nframe() == 0L) main(commandArgs(trailingOnly = TRUE))
