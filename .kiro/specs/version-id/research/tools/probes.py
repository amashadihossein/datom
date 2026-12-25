# Remove one check at a time, in a temporary copy of the tree, and count what fails.
# From the repo root: python3 .kiro/specs/version-id/research/tools/probes.py [label ...]
# Edit TESTS and the p() list for the task at hand; keep the control. This list is task 2's.
# A test that errors counts as failing: expect_error(class = ) meeting another class is an error.
import pathlib, shutil, subprocess, sys, tempfile

COPY = pathlib.Path(tempfile.gettempdir()) / "datom-probe"
TESTS = ["tests/testthat/test-utf8-text.R"]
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


p("control (comment only)", "R/utf8-text.R", "# Text datom is given or reads", "# Text datom reads or is given")
p("test: bytes-marked", "R/utf8-text.R", 'lost <- mark == "bytes"\n', 'lost <- logical(length(x))\n')
p("test: UTF-8 check", "R/utf8-text.R", "lost[own] <- !validUTF8(x[own])", "lost[own] <- FALSE")
p("test: native check", "R/utf8-text.R", 'lost[native] <- !is.na(x[native]) & is.na(iconv(x[native], "", "UTF-8"))', "lost[native] <- FALSE")
p("test: factor labels", "R/utf8-text.R", "  if (is.factor(x)) x <- levels(x)\n", "  if (is.factor(x)) x <- as.character(x)\n")
p("way out: C branch", "R/utf8-text.R", "  if (isTRUE(l10n_info()[[\"UTF-8\"]])) {\n    paste0(\n      \"Give", "  if (TRUE) {\n    paste0(\n      \"Give")
p("table: values", "R/hashable.R", "    lost <- .datom_text_lost(x)\n", "    lost <- FALSE\n")
p("table: names", "R/hashable.R", "    if (name_lost[[i]]) {", "    if (FALSE) {")
p("table: class on refusal", "R/utils-sha.R", 'class = if (text) "datom_text_not_utf8"', "class = NULL")
p("check_hashable: names", "R/hashable.R", "  recourse <- .datom_table_recourse(data)\n  report$recourse", "  recourse <- lapply(data, .datom_hash_recourse)\n  report$recourse")
p("write refusal: names", "R/utils-sha.R", "  recourse <- .datom_table_recourse(data)\n", "  recourse <- lapply(data, .datom_hash_recourse)\n")
p("message: datom_write", "R/read_write.R", "  .datom_check_message_text(message)\n", "")
p("message: datom_write_set", "R/set.R", "  .datom_check_message_text(message)\n", "")
p("parents field", "R/utils-sha.R", "      if (any(.datom_text_lost(val))) {", "      if (FALSE) {")
p("lineage values", "R/utils-sha.R", "      vapply(entry, function(v) any(.datom_text_lost(v)), logical(1),\n             USE.NAMES = FALSE)\n", "      logical(length(entry))\n")
p("lineage names", "R/utils-sha.R", "    lost <- .datom_text_lost(names(entry)) |\n", "    lost <- logical(length(entry)) |\n")
p("tidy: character value", "R/set.R", "if (anyNA(v) || any(.datom_text_lost(v))) return(v)", "if (anyNA(v)) return(v)")
p("tidy: list value", "R/set.R", "if (all(strings) && !any(.datom_text_lost(unlist(v, use.names = FALSE)))) {", "if (all(strings)) {")
p("tidy: keys", "R/set.R", "if (is.null(names(tags)) || any(.datom_text_lost(names(tags)))) return(tags)", "if (is.null(names(tags))) return(tags)")
p("tags: keys", "R/utils-validate.R", "  if (any(lost_keys)) {", "  if (FALSE) {")
p("tags: values", "R/utils-validate.R", "    if (any(.datom_text_lost(vals))) {", "    if (FALSE) {")
p("member id", "R/member.R", "      if (any(.datom_text_lost(id[[field]]))) {", "      if (FALSE) {")
p("identity: not tested", "R/utils-git.R", 'if (is.null(x) || !validUTF8(x)) return("")', 'if (is.null(x)) return("")')
p("identity: not marked", "R/utils-git.R", '    Encoding(x) <- "UTF-8"\n    x\n', '    x\n')
p("identity: readable half dropped", "R/utils-git.R", '    value <- readable(value)\n    if (nzchar(value)) value else pick(key)', '    pick(key)')
p("local store bytes", "R/utils-local.R", "writeLines(json_text, dest, useBytes = TRUE)", "writeLines(json_text, dest)")
p("S3 read mark", "R/utils-s3.R", '  Encoding(json_text) <- "UTF-8"\n', "")
p("git read mark", "R/version-commit.R", '      Encoding(text) <- "UTF-8"\n', "")
p("data hash bytes", "R/utils-sha.R", "c(mask, writeBin(vals, raw(), useBytes = TRUE))", "c(mask, writeBin(vals, raw()))")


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
