# Insert `.datom_pass_credentials(<arg>)` as the first line of every error =
# handler of a tryCatch() whose guarded expression can reach the credential
# function, in the functions the code-reading test flags. Uses R's parser for
# exact positions; edits each file bottom-up so earlier positions stay valid.
suppressMessages(pkgload::load_all(".", quiet = TRUE))
src <- readLines("tests/testthat/test-credential-handlers.R")
eval(parse(text = src[1:(grep("^test_that", src)[1] - 1)]))
`%||%` <- function(a, b) if (is.null(a)) b else a
reaches <- ch_reaching()
skip_fns <- c("datom_sync")  # its per-table handler is done by hand (on_pass)
edits <- list()
for (file in Sys.glob("R/*.R")) {
  exprs <- parse(file, keep.source = TRUE)
  pd <- getParseData(exprs, includeText = TRUE)
  lines <- readLines(file)
  # every top-level assignment of a function: its name and line range
  srcrefs <- attr(exprs, "srcref")
  for (k in seq_along(exprs)) {
    e <- exprs[[k]]
    if (!is.call(e) || !identical(e[[1L]], as.name("<-")) || !is.name(e[[2L]])) next
    owner <- as.character(e[[2L]])
    if (owner %in% skip_fns) next
    rng <- as.integer(srcrefs[[k]])[c(1L, 3L)]
    # tryCatch calls inside this function, from the parse data
    calls <- pd[pd$token == "SYMBOL_FUNCTION_CALL" & pd$text == "tryCatch" &
                  pd$line1 >= rng[1] & pd$line2 <= rng[2], ]
    for (ci in seq_len(nrow(calls))) {
      # the expr node of the whole call: parent of the parent of the symbol
      sym_parent <- pd$parent[pd$id == calls$id[ci]]
      call_id <- pd$parent[pd$id == sym_parent]
      call_row <- pd[pd$id == call_id, ]
      call_expr <- parse(text = call_row$text, keep.source = FALSE)[[1L]]
      args <- as.list(call_expr)[-1L]
      nms <- names(args) %||% rep("", length(args))
      body_at <- which(!nzchar(nms) | nms == "expr")
      if (!length(body_at) || !ch_expr_reaches(args[[body_at[[1L]]]], reaches)) next
      # each error handler: the SYMBOL_SUB `error` child of the call, then its value
      kids <- pd[pd$parent == call_id, ]
      kids <- kids[order(kids$line1, kids$col1), ]
      for (j in which(kids$token == "SYMBOL_SUB" & kids$text %in% c("error", "condition"))) {
        val <- kids[j + 2L, ]   # SYMBOL_SUB, EQ_SUB, expr
        handler <- parse(text = val$text, keep.source = FALSE)[[1L]]
        if (ch_handler_passes(handler)) next
        if (!is.call(handler) || !identical(handler[[1L]], as.name("function"))) {
          cat("NOT A LITERAL:", file, val$line1, owner, "\n"); next
        }
        arg <- names(handler[[2L]])[[1L]]
        # the handler body's expr node: the last expr child of the function node
        fkids <- pd[pd$parent == val$id, ]
        fkids <- fkids[order(fkids$line1, fkids$col1), ]
        b <- utils::tail(fkids[fkids$token == "expr", ], 1L)
        edits[[length(edits) + 1L]] <- list(file = file, owner = owner, arg = arg,
                                             line1 = b$line1, col1 = b$col1,
                                             line2 = b$line2, col2 = b$col2,
                                             braced = startsWith(b$text, "{"),
                                             indent = nchar(sub("^( *).*$", "\\1", lines[val$line1])))
      }
    }
  }
}
cat(length(edits), "handlers to edit\n")
for (file in unique(vapply(edits, `[[`, "", "file"))) {
  lines <- readLines(file)
  mine <- Filter(function(x) x$file == file, edits)
  mine <- mine[order(-vapply(mine, `[[`, 0, "line1"), -vapply(mine, `[[`, 0, "col1"))]
  for (ed in mine) {
    pad <- strrep(" ", ed$indent + 2L)
    pass <- paste0(".datom_pass_credentials(", ed$arg, ")")
    if (ed$braced) {
      # insert a line after the opening brace
      l <- lines[ed$line1]
      after <- substr(l, ed$col1 + 1L, nchar(l))
      if (nzchar(trimws(after))) stop("brace not at end of line: ", file, ":", ed$line1)
      lines <- append(lines, paste0(pad, pass), after = ed$line1)
    } else {
      if (ed$line1 != ed$line2) stop("multi-line unbraced handler: ", file, ":", ed$line1)
      l <- lines[ed$line1]
      before <- substr(l, 1L, ed$col1 - 1L)
      body <- substr(l, ed$col1, ed$col2)
      rest <- substr(l, ed$col2 + 1L, nchar(l))
      inner <- strrep(" ", ed$indent + 2L)
      new <- c(paste0(before, "{"), paste0(inner, pass), paste0(inner, body),
               paste0(strrep(" ", ed$indent), "}", rest))
      lines <- c(lines[seq_len(ed$line1 - 1L)], new, lines[-seq_len(ed$line1)])
    }
    cat(sprintf("%s:%d %s\n", file, ed$line1, ed$owner))
  }
  writeLines(lines, file)
}
