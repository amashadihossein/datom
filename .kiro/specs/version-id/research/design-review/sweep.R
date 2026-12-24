# Every cli call whose message text is built from a runtime value. Run from the datom repo root. A hit is a place
# to read, not a bug: some are constants or are already escaped.
dir <- "."; verbs <- c("cli_abort","cli_warn","cli_inform","cli_alert","cli_alert_info","cli_alert_success","cli_alert_warning","cli_alert_danger","cli_text","cli_bullets","cli_li","cli_ul","cli_h1","cli_h2","cli_verbatim","cli_progress_step","cli_progress_message","cli_progress_bar","format_inline","format_message","format_error","pluralize","abort_like")
is_const <- function(e, env) { # TRUE when the text cannot hold a runtime value
  if (is.character(e) || is.numeric(e) || is.logical(e) || is.null(e)) return(TRUE)
  if (is.name(e)) { v <- env[[as.character(e)]]; return(!is.null(v) && all(vapply(v, is_const, TRUE, env = env[setdiff(names(env), as.character(e))]))) }
  if (is.call(e)) { f <- paste(deparse(e[[1]]), collapse = ""); if (f %in% c("c", "paste0", "paste", "(", "{", "sprintf", "list")) return(all(vapply(as.list(e)[-1], is_const, TRUE, env = env)))
    if (f == "if") return(all(vapply(as.list(e)[-(1:2)], is_const, TRUE, env = env))) }
  FALSE }
hits <- list(); add <- function(file, line, fn, verb, arg) hits[[length(hits) + 1L]] <<- data.frame(file, line, fn, verb, arg = substr(gsub("\\s+", " ", paste(deparse(arg), collapse = " ")), 1, 150))
walk <- function(e, file, fn, env, line) {
  if (is.call(e)) {
    sr <- attr(e, "srcref"); f <- e[[1]]; nm <- if (is.call(f) && as.character(f[[1]]) %in% c("::", ":::")) as.character(f[[3]]) else if (is.name(f)) as.character(f) else ""
    if (nm %in% verbs) { a <- as.list(e)[-1]; n <- names(a) %||% rep("", length(a)); keep <- !(n %in% c("class", "call", "parent", ".envir", "trace", "footer", ".internal", ".frequency", ".frequency_id", "id", "total", "format", "clear", "auto_close")); for (x in a[keep]) if (!is_const(x, env)) add(file, line, fn, nm, x) }
    for (i in seq_along(e)) { x <- e[[i]]; if (!missing(x)) walk(x, file, fn, env, line) }
  } }
`%||%` <- function(a, b) if (is.null(a)) b else a
collect <- function(body) { env <- list(); rec <- function(e) if (is.call(e)) { if (identical(e[[1]], as.name("<-")) && is.name(e[[2]])) { k <- as.character(e[[2]]); env[[k]] <<- c(env[[k]], list(e[[3]])) }; for (i in seq_along(e)) { x <- e[[i]]; if (!missing(x) && is.call(x)) rec(x) } }; rec(body); env }
for (p in list.files(file.path(dir, "R"), full.names = TRUE)) { ex <- parse(p, keep.source = TRUE); sr <- attr(ex, "srcref")
  for (i in seq_along(ex)) { e <- ex[[i]]; fn <- if (is.call(e) && identical(e[[1]], as.name("<-"))) paste(deparse(e[[2]]), collapse = "") else "(top)"; walk(e, basename(p), fn, collect(e), as.integer(sr[[i]])[1]) } }
h <- unique(do.call(rbind, hits)); cat("calls to look at:", nrow(h), "\n"); for (i in seq_len(nrow(h))) cat(sprintf("%s:%d %s [%s] %s\n", h$file[i], h$line[i], h$fn[i], h$verb[i], h$arg[i]))
