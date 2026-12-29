## Submission

This is a feature release, 0.2.0 -> 0.3.0.

A command that stops partway now finishes when run again; a project can be
written without a GitHub token, with a folder as its git remote; and S3 keys can
come from a function, for credentials that expire.

It has breaking changes, listed first in `NEWS.md`. The largest: this version
reads projects made with earlier releases but does not write to them. The package
is marked experimental and has no reverse dependencies.

`git2r` moves from Suggests to Imports. Minimum versions rise:
`arrow (>= 17.0.0)`, `git2r (>= 0.33.0)` and `paws.storage (>= 0.8.0)` in
Imports, `testthat (>= 3.3.0)` in Suggests.

## R CMD check results

Local, `--as-cran` with the incoming checks and the PDF manual: 0 errors,
0 warnings, 1 note.

The note is from "checking CRAN incoming feasibility". Four addresses in
`README.md` return 404:

* `https://amashadihossein.github.io/datom/articles/clinical-data.html`
* `https://amashadihossein.github.io/datom/articles/is-datom-right.html`
* `https://amashadihossein.github.io/datom/articles/serve-set-python.html`
* `https://amashadihossein.github.io/datom/articles/team-on-github.html`

These articles are new in this release and the site is published from the release
branch, so the addresses should resolve once the release is merged (to re-check
before submitting).

Test suite:

CRAN runs a shorter list of test files (those whose results can differ between
systems, and one project from write to read), to keep the check under 10 minutes;
the whole suite runs on GitHub Actions.

* in that check, as CRAN runs it: `[ FAIL 0 | WARN 0 | SKIP 3 | PASS 1639 ]`.
  The 3 skipped tests need files that are not in the tarball.
* in a Latin-1 session (`en_US.ISO8859-15`), from the source tree: 9863 passed,
  0 failed; 49 tests skipped (40 on CRAN, 9 need a UTF-8 session).
* the full suite from the source tree (`NOT_CRAN=true`): 10615 passed, 0 failed,
  0 skipped.
* with no suggested packages (`_R_CHECK_DEPENDS_ONLY_=true`, without vignettes
  or manual): the check is OK, `[ FAIL 0 | WARN 0 | SKIP 35 | PASS 1471 ]`.

## Test environments

* local macOS Tahoe 26.7.3, aarch64-apple-darwin24.4.0, R 4.5.2 (2025-10-31)
* GitHub Actions, all passing on commit `ffd2550`. Since then `datom_history()`
  gained a `current` column (to run again on the release pull request):
  * macos-latest, R release
  * windows-latest, R release
  * ubuntu-latest, R release
  * ubuntu-latest, R oldrel-1
  * ubuntu-latest, R devel
  * ubuntu-latest, R release, without the suggested packages
* win-builder, R-devel: 0 errors, 0 warnings, 1 note (the same four addresses);
  the tests took 89 seconds. Run before the `datom_history()` change (to run
  again before submitting).

## Spelling

The incoming check has previously flagged "filesystem" in the Description as
possibly misspelled. It is spelled as intended -- the closed compound is
standard usage in this domain and is used consistently throughout the package.

## References

There are no published references describing this package's methods, so the
Description field cites none.

## Downstream dependencies

None.
