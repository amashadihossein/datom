# Remove one check at a time, in a temporary copy of the tree, and count what fails.
# From the repo root: python3 .kiro/specs/version-id/research/tools/probes.py [label ...]
# Edit TESTS and the p() list for the task at hand; keep the control. This list is task 6's.
# A test that errors counts as failing: expect_error(class = ) meeting another class is an error.
import pathlib, shutil, subprocess, sys, tempfile

COPY = pathlib.Path(tempfile.gettempdir()) / "datom-probe"
TESTS = ["tests/testthat/test-id-round-trip.R",
         "tests/testthat/test-earlier-projects.R",
         "tests/testthat/test-custom-metadata.R"]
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


# Task 6 adds tests, not guards: each probe breaks a behaviour those tests claim.
p("control (comment only)", "R/hashable-metadata.R", "# datom-mv1: the version id of", "# datom-mv1: a version id of")
p("commit lookup simplifies", "R/version-commit.R", "jsonlite::fromJSON(text, simplifyVector = FALSE)", "jsonlite::fromJSON(text)")
p("storage writer rounds numbers", "R/utils-local.R", "  json_text <- .datom_to_json(data)\n", "  json_text <- jsonlite::toJSON(data, auto_unbox = TRUE, pretty = TRUE)\n")
p("clone writer rounds numbers", "R/write-steps.R", "writeLines(.datom_to_json(metadata), metadata_path, useBytes = TRUE)", "jsonlite::write_json(metadata, metadata_path, auto_unbox = TRUE, pretty = TRUE)")
p("storage writer converts text", "R/utils-local.R", "writeLines(json_text, dest, useBytes = TRUE)", "writeLines(json_text, dest)")
p("git read not marked UTF-8", "R/version-commit.R", '      Encoding(text) <- "UTF-8"\n', "")
p("no version_algo hashed as mv1", "R/utils-sha.R", "  if (is.null(algo)) return(.datom_metadata_sha_from_fields(fields))\n", "  if (is.null(algo)) return(.datom_mv1_id(fields))\n")
p("heal publishes nothing", "R/read_write.R", "    .datom_heal_publish(conn, artifact = name)\n  }\n\n  # 4. Change detection", "  }\n\n  # 4. Change detection")
p("object keys as given", "R/hashable-metadata.R", 'body <- lapply(order(keys, method = "radix"), function(i) {', "body <- lapply(seq_along(keys), function(i) {")
p("vector names dropped", "R/custom-metadata.R", "    stats::setNames(as.list(x), nms)\n", "    as.list(x)\n")
p("parent values not plain", "R/read_write.R", 'plain(p[c("source", "table", "version", "data_sha")])', 'p[c("source", "table", "version", "data_sha")]')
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
