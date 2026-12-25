# Remove one check at a time, in a temporary copy of the tree, and count what fails.
# From the repo root: python3 .kiro/specs/version-id/research/tools/probes.py [label ...]
# Edit TESTS and the p() list for the task at hand; keep the control. This list is task 3's.
# A test that errors counts as failing: expect_error(class = ) meeting another class is an error.
import pathlib, shutil, subprocess, sys, tempfile

COPY = pathlib.Path(tempfile.gettempdir()) / "datom-probe"
TESTS = ["tests/testthat/test-one-version.R", "tests/testthat/test-member.R",
         "tests/testthat/test-hashable-set.R", "tests/testthat/test-utf8-text.R"]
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


p("control (comment only)", "R/read_write.R", "# --- Write infrastructure", "# --- Writing infrastructure")
RW, SHA = "R/read_write.R", "R/utils-sha.R"
SORT = ('  parents <- parents[order(sort_key("source"), sort_key("table"),\n'
        '                           sort_key("version"), sort_key("data_sha"),\n'
        '                           method = "radix")]\n')
LINEAGE = "  lineage <- datom_lineage_union(lapply(parents, function(p) p$source_lineage))\n"
LEAN = 'plain(p[c("source", "table", "version", "data_sha")])'
p("sort: none", RW, SORT, "")
p("sort: without source", RW, 'order(sort_key("source"), sort_key("table"),', 'order(sort_key("table"),')
p("sort: without table", RW, 'order(sort_key("source"), sort_key("table"),', 'order(sort_key("source"),')
p("sort: without version", RW, 'sort_key("version"), sort_key("data_sha"),', 'sort_key("data_sha"),')
p("sort: without data_sha", RW, 'sort_key("version"), sort_key("data_sha"),', 'sort_key("version"),')
p("sort: locale order", RW, 'method = "radix")]\n  lineage', 'method = "shell")]\n  lineage')
p("sort: bytes as marked", RW, "function(p) enc2utf8(as.character(p[[field]]))", "function(p) as.character(p[[field]])")
p("sort: after the lineage", RW, SORT + LINEAGE, LINEAGE + SORT)
p("repeats: kept", RW, "parents = unique(lapply(parents,", "parents = c(lapply(parents,")
p("repeats: by three fields", RW, "parents = unique(lapply(parents,",
  "parents = (function(x) x[!duplicated(lapply(x, function(r) r[1:3]))])(lapply(parents,")
p("plain strings: parents", RW, LEAN, 'p[c("source", "table", "version", "data_sha")]')
p("plain strings: lineage", RW, "source_lineage = lapply(lineage, plain)", "source_lineage = lineage")
p("empty: parents", RW, "  if (is.list(parents) && length(parents) == 0L) parents <- NULL\n", "")
p("empty: metadata", RW, "  if (is.list(custom) && length(custom) == 0L) custom <- NULL\n", "")
p("NA: column name", "R/hashable.R", "    if (is.na(nms[[i]])) {", "    if (FALSE) {")
p("NA: parent field", SHA, "is.na(val) || !nzchar(val)) {\n        cli::cli_abort(c(", "!nzchar(val)) {\n        cli::cli_abort(c(")
p("NA: lineage field", SHA, "is.na(val) || !nzchar(val)) {\n        cli::cli_abort(\n", "!nzchar(val)) {\n        cli::cli_abort(\n")
p("extra lineage field", SHA,
  "      if (!is.character(val) || length(val) != 1L || is.na(val) || !nzchar(val)) {\n        cli::cli_abort(\n",
  "      if (name %in% required_fields && (!is.character(val) || length(val) != 1L || is.na(val) || !nzchar(val))) {\n        cli::cli_abort(\n")
HS, SET, REF = "R/hashable-set.R", "R/set.R", "dev/datom_sv1_reference.R"
p("set order: values hashed", HS, "sort(unique(enc2utf8(vals)),", "sort(unique(vals),")
p("set order: keys hashed", HS, "order(enc2utf8(keys),", "order(keys,")
p("set order: values in file", SET, "return(sort(unique(enc2utf8(v)),", "return(sort(unique(v),")
p("set order: array in file", SET, "sort(unique(enc2utf8(unlist(v, use.names = FALSE))),", "sort(unique(unlist(v, use.names = FALSE)),")
p("set order: keys in file", SET, "order(enc2utf8(names(tags)),", "order(names(tags),")
p("set order: reference values", REF, "sort(unique(enc2utf8(vals)),", "sort(unique(vals),")
p("set order: reference keys", REF, "order(enc2utf8(keys),", "order(keys,")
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
