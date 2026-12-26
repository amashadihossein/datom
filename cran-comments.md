## Submission

This is a feature release, 0.2.0 -> 0.3.0.

A command that stops partway now finishes when run again; a project can be
written without a GitHub token, with a folder as its git remote; and S3 keys can
come from a function, for credentials that expire.

It has breaking changes, listed first in `NEWS.md`. The largest: this version
reads projects made with earlier releases but does not write to them. The package
is marked experimental and has no reverse dependencies.

Minimum versions rise: `arrow (>= 17.0.0)` and `paws.storage (>= 0.8.0)` in
Imports, `git2r (>= 0.33.0)` and `testthat (>= 3.3.0)` in Suggests.

## R CMD check results

Local, `--as-cran` with the incoming checks and the PDF manual: 0 errors,
0 warnings, 1 note.

The note is from "checking CRAN incoming feasibility". One address in
`README.md`, `https://amashadihossein.github.io/datom/articles/try-offline.html`,
returns 404. The article is new in this release and the site is published from
the release branch, so the address should resolve once the release is merged
(to re-check before submitting).

Test suite:

* in that check, as CRAN runs it: `[ FAIL 0 | WARN 0 | SKIP 44 | PASS 9847 ]`.
  40 tests skip on CRAN; 4 need files that are not in the tarball.
* in a Latin-1 session (`en_US.ISO8859-15`), from the source tree: 9802 passed,
  0 failed; 49 tests skipped (40 on CRAN, 9 need a UTF-8 session).
* the full suite from the source tree (`NOT_CRAN=true`): 10552 passed, 0 failed,
  0 skipped.

## Test environments

* local macOS Tahoe 26.7.3, aarch64-apple-darwin24.4.0, R 4.5.2 (2025-10-31)
* GitHub Actions, all passing on commit `90457c9`. Since then one error message
  and its test changed (to run again on the release pull request):
  * macos-latest, R release
  * windows-latest, R release
  * ubuntu-latest, R release
  * ubuntu-latest, R oldrel-1
  * ubuntu-latest, R devel
  * ubuntu-latest, R release, without the suggested packages
* win-builder, R-devel: to run

## Spelling

The incoming check has previously flagged "filesystem" in the Description as
possibly misspelled. It is spelled as intended -- the closed compound is
standard usage in this domain and is used consistently throughout the package.

## References

There are no published references describing this package's methods, so the
Description field cites none.

## Downstream dependencies

None.
