# Remove one check at a time, in a temporary copy of the tree, and count what fails.
# From the repo root: python3 .kiro/specs/version-id/research/tools/probes.py [label ...]
# Edit TESTS and the p() list for the task at hand; keep the control. This list is task 4's.
# A test that errors counts as failing: expect_error(class = ) meeting another class is an error.
import pathlib, shutil, subprocess, sys, tempfile

COPY = pathlib.Path(tempfile.gettempdir()) / "datom-probe"
TESTS = ["tests/testthat/test-custom-metadata.R",
         "tests/testthat/test-one-version.R"]
RUNNER = r'''
Sys.setenv(NOT_CRAN = "true"); options(crayon.enabled = FALSE)
suppressMessages(devtools::load_all(quiet = TRUE))
res <- NULL
for (f in commandArgs(TRUE)) res <- rbind(res, as.data.frame(testthat::test_file(f,
  reporter = testthat::ListReporter, stop_on_failure = FALSE))[, c("test", "failed", "error")])
bad <- res[res$failed > 0 | res$error, ]
cat("RED:", nrow(bad), "\n"); for (t in bad$test) cat("  -", t, "\n")
'''
P = []


def p(label, path, old, new, count=1):
    P.append((label, path, old, new, count))


p("control (comment only)", "R/custom-metadata.R", "# Custom metadata (`datom_write", "# The custom metadata (`datom_write")
CM, JW, SHA = "R/custom-metadata.R", "R/json-write.R", "R/utils-sha.R"
p("refuse: NULL", CM, "  if (is.null(x)) {\n", "  if (FALSE) {\n")
p("refuse: matrix or array", CM, '  if (!is.null(attr(x, "dim"))) {\n', "  if (FALSE) {\n")
p("refuse: classed value", CM, "  if (!is.null(reason)) return(", "  if (FALSE) return(")
p("accept: factor", CM, '  if (identical(cls, "factor") || identical(cls, c("ordered", "factor"))) {\n', "  if (FALSE) {\n")
p("accept: factor, exact class only", CM, 'identical(cls, "factor") || identical(cls, c("ordered", "factor"))', 'inherits(x, "factor")')
p("accept: Date, exact class only", CM, 'identical(cls, "Date") && is.numeric(unclass(x))', 'inherits(x, "Date")')
p("way out: date-time", CM, '  if (inherits(x, "POSIXt")) {\n', "  if (FALSE) {\n")
p("way out: integer64", CM, '  if (inherits(x, "integer64")) {\n', "  if (FALSE) {\n")
p("way out: data frame", CM, "  if (is.data.frame(x)) {\n", "  if (FALSE) {\n")
p("date: missing", CM, "  if (!all(is.finite(days))) return(", "  if (FALSE) return(")
p("date: before 1000", CM, "floor(days) < range[[1L]] | floor(days) > range[[2L]]", "floor(days) > range[[2L]]")
p("date: after 9999", CM, "floor(days) < range[[1L]] | floor(days) > range[[2L]]", "floor(days) < range[[1L]]")
p("name: lost text", CM, "  lost <- .datom_text_lost(nms) & !is.na(nms)\n", "  lost <- logical(length(nms))\n")
p("name: blank", CM, "  blank <- is.na(nms) | !nzchar(nms)\n", "  blank <- logical(length(nms))\n")
p("name: repeated", CM, "  repeated <- !blank & duplicated(nms)\n", "  repeated <- logical(length(nms))\n")
p("refuse: function", CM, "  if (is.function(x)) {\n", "  if (FALSE) {\n")
p("refuse: complex and raw", CM, "  if (!is.character(x) && !is.logical(x) && !is.numeric(x)) {\n", "  if (FALSE) {\n")
p("refuse: lost text value", CM, "  if (any(.datom_text_lost(x))) {\n", "  if (FALSE) {\n")
p("refuse: NA and NaN", CM, "any(is.na(x) | (is.double(x) & is.infinite(x)))", "any(is.double(x) & is.infinite(x))")
p("refuse: Inf", CM, "any(is.na(x) | (is.double(x) & is.infinite(x)))", "any(is.na(x))")
p("minus zero", CM, "  if (is.double(x)) x <- x + 0\n", "")
p("places: names as data", CM, '    .datom_cli_literal(cli::format_inline("At {.field {place}}: {reason}"))', '    cli::format_inline("At {.field {place}}: {reason}")')
p("text class", CM, '              if (text) "datom_text_not_utf8")', "              NULL)")
p("exact writer: clone", "R/write-steps.R", "writeLines(.datom_to_json(metadata), metadata_path, useBytes = TRUE)", "jsonlite::write_json(metadata, metadata_path, auto_unbox = TRUE, pretty = TRUE)")
p("exact writer: local store", "R/utils-local.R", "  json_text <- .datom_to_json(data)\n", "  json_text <- jsonlite::toJSON(data, auto_unbox = TRUE, pretty = TRUE)\n")
p("exact writer: S3", "R/utils-s3.R", "  json_raw <- charToRaw(.datom_to_json(data))\n", "  json_raw <- charToRaw(jsonlite::toJSON(data, auto_unbox = TRUE, pretty = TRUE))\n")
p("useBytes in the clone writer", "R/write-steps.R", "writeLines(.datom_to_json(metadata), metadata_path, useBytes = TRUE)", "writeLines(.datom_to_json(metadata), metadata_path)")
p("exact numbers: custom only", JW, '    x[["custom"]] <- .datom_exact_numbers(x[["custom"]])\n', '    x <- .datom_exact_numbers(x)\n')
p("exact numbers: shortest text", JW, 'c("%.15g", "%.16g", "%.17g")', 'c("%.17g", "%.17g", "%.17g")')
p("lineage: unnamed field", SHA, "    if (length(unnamed) > 0L) {\n", "    if (FALSE) {\n")
p("lineage: NA name", SHA, "    unnamed <- which(is.na(nms) | !nzchar(nms))\n", "    unnamed <- which(!nzchar(nms))\n")
p("lineage: repeated name", SHA, "    if (anyDuplicated(nms) > 0L) {\n", "    if (FALSE) {\n")
def main():
    only = sys.argv[1:]
    if COPY.exists():
        shutil.rmtree(COPY)
    shutil.copytree(pathlib.Path.cwd(), COPY, ignore=shutil.ignore_patterns(".git"))
    runner = COPY / "probe-runner.R"
    runner.write_text(RUNNER)
    for label, path, old, new, count in P:
        if only and label not in only:
            continue
        full = COPY / path
        src = full.read_text(encoding="utf-8")
        if src.count(old) != count:
            print("BAD PROBE %s: expected %d, found %d" % (label, count, src.count(old)), flush=True)
            continue
        try:
            full.write_text(src.replace(old, new), encoding="utf-8")
            r = subprocess.run(["Rscript", str(runner), *TESTS], cwd=COPY,
                               capture_output=True, text=True, timeout=900)
            out = [l for l in r.stdout.splitlines() if l.startswith("RED:") or l.startswith("  - ")]
            print("== %s\n%s" % (label, "\n".join(out) if out else "NO RESULT: " + r.stderr[-400:]), flush=True)
        finally:
            full.write_text(src, encoding="utf-8")
    print("DONE", flush=True)


main()
