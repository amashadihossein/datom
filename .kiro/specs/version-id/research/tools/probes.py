# Remove one check at a time, in a temporary copy of the tree, and count what fails.
# From the repo root: python3 .kiro/specs/version-id/research/tools/probes.py [label ...]
# Edit TESTS and the p() list for the task at hand; keep the control. This list is task 5's.
# A test that errors counts as failing: expect_error(class = ) meeting another class is an error.
import pathlib, shutil, subprocess, sys, tempfile

COPY = pathlib.Path(tempfile.gettempdir()) / "datom-probe"
TESTS = ["tests/testthat/test-hashable-metadata.R",
         "tests/testthat/test-version-algo.R",
         "tests/testthat/test-version-commit.R",
         "tests/testthat/test-utils-sha.R"]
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


p("control (comment only)", "R/hashable-metadata.R", "# datom-mv1: the version id of", "# datom-mv1: a version id of")
MV, SHA = "R/hashable-metadata.R", "R/utils-sha.R"
OLD = ".datom_metadata_sha_from_fields(fields)"
p("dispatch: no version_algo", SHA, "  if (is.null(algo)) return(" + OLD + ")\n", "")
p("dispatch: datom-mv1", SHA, "return(.datom_mv1_id(fields))", "return(" + OLD + ")")
p("dispatch: unknown refused", SHA, "  .datom_stop_version_algo_unknown(algo)\n}", "  " + OLD + "\n}")
p("builder: table names the method", "R/read_write.R", "    version_algo = .datom_version_algo,\n", "")
p("builder: set names the method", "R/write-steps.R", "    version_algo = .datom_version_algo,\n", "")
p("field classified", SHA, ',\n  "version_algo"\n)', "\n)")
p("door check", "R/write-steps.R", "    .datom_check_version_algo(doc, source)\n", "")
p("fallback", "R/heal.R", "      datom_version_algo_unknown = function(e) NULL\n", "      datom_no_such_class = function(e) NULL\n")
p("commit lookup", "R/version-commit.R", "jsonlite::fromJSON(text, simplifyVector = FALSE)", "jsonlite::fromJSON(text)")
p("lone column name", MV, '    fields[["colnames"]] <- as.list(colnames)\n', "    NULL\n")
p("null marker", MV, "  if (is.null(x)) return(.datom_mv1_h(as.raw(0x04L)))\n", "")
p("minus zero", MV, "as.double(x) + 0, raw()", "as.double(x), raw()")
p("text: values converted", MV, "charToRaw(enc2utf8(s))", "charToRaw(s)")
p("text: keys converted", MV, "  keys <- enc2utf8(names(x))\n", "  keys <- names(x)\n")
p("refuse: class or dim", MV, '  if (is.object(x) || !is.null(attr(x, "dim"))) {\n', "  if (FALSE) {\n")
p("refuse: type", MV, "  if (!is.character(x) && !is.logical(x) && !is.numeric(x)) {\n", "  if (FALSE) {\n")
p("refuse: named vector", MV, '  if (!is.null(names(x))) .datom_stop_mv1("a named vector")\n', "")
p("refuse: missing value", MV, '  if (is.na(x)) .datom_stop_mv1("a missing value")\n', "")
p("refuse: NA name", MV, "anyNA(keys) || ", "")
p("refuse: blank name", MV, "!all(nzchar(keys)) || ", "")
p("refuse: repeated name", MV, " || anyDuplicated(keys) > 0L", "")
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
