# Tools for this spec

Both run from the repo root.

- `Rscript .kiro/specs/version-id/research/tools/run-suite.R` runs the full suite and prints the
  counts the way `devtools::test()` does (`NOT_CRAN=true`). It takes several minutes; run it in
  the background.
- `python3 .kiro/specs/version-id/research/tools/probes.py` removes one check at a time, in a
  temporary copy of the tree, and counts the tests that fail. Edit `TESTS` and `PROBES` for the
  task at hand and keep the control. It holds task 4's list.
