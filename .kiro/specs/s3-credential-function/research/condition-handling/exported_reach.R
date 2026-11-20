# Which exported datom functions can reach a storage request?
#
# The sweep test (design.md, section 5; R5.6) runs every exported function that reaches storage.
# This lists them from datom's call graph, by the method of purrr_loops.R: codetools::findGlobals()
# with merge = TRUE, so a function passed by name counts as called. Two roots are tried and should
# agree: the S3 client uses (`$client$`, `paws.storage::s3(`), and the storage dispatch functions in
# R/utils-storage.R plus the three helpers in R/storage.R that the sweep replaces. Over-reports
# rather than under-reports: a call reached only on some branch counts.
#
# Run from the datom repo root:
#   Rscript .kiro/specs/s3-credential-function/research/condition-handling/exported_reach.R

main <- function() {
  suppressMessages(pkgload::load_all(".", quiet = TRUE, export_all = TRUE))
  ns <- asNamespace("datom")
  fns <- Filter(function(n) is.function(get(n, ns)), ls(ns, all.names = TRUE))
  calls_of <- function(f) {
    g <- tryCatch(codetools::findGlobals(f, merge = TRUE), error = function(e) character())
    intersect(g, fns)
  }
  graph <- lapply(stats::setNames(fns, fns), function(n) calls_of(get(n, ns)))
  close_over <- function(seed) {
    reaches <- seed
    repeat {
      before <- sum(reaches)
      reaches <- vapply(fns, function(n) reaches[[n]] || any(reaches[graph[[n]]]), logical(1))
      if (sum(reaches) == before) break
    }
    reaches
  }

  s3_seed <- vapply(fns, function(n) {
    grepl("\\$client\\$|paws\\.storage::s3\\(", paste(deparse(get(n, ns)), collapse = "\n"))
  }, logical(1))
  dispatch_env <- new.env()
  sys.source("R/utils-storage.R", envir = dispatch_env)
  dispatch <- c(ls(dispatch_env, all.names = TRUE),
                ".datom_copy_one", ".datom_storage_byte_size", ".datom_storage_content_hash")
  dispatch_seed <- stats::setNames(fns %in% dispatch, fns)

  by_s3 <- close_over(s3_seed)
  by_dispatch <- close_over(dispatch_seed)

  exports <- getNamespaceExports("datom")
  exports <- sort(intersect(exports, fns))
  exports <- exports[!grepl("^(print|format|summary)\\.", exports)]
  out <- data.frame(
    export = exports,
    via_s3_client = by_s3[exports],
    via_dispatch = by_dispatch[exports],
    row.names = NULL
  )
  print(out, row.names = FALSE)
  cat("\nReach storage (either root):", sum(out$via_s3_client | out$via_dispatch),
      "of", nrow(out), "exported functions\n")
  cat("Roots disagree on:", paste(out$export[out$via_s3_client != out$via_dispatch], collapse = ", "),
      "\n")
}

main()
