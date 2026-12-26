# Engineering notes: docs

Vignettes, pkgdown and the documentation build.
Loaded when a vignette, `_pkgdown.yml` or `NEWS.md` is open (`.kiro/steering/notes-docs.md`). Every note, and where it lives: `dev/engineering-notes.md`.

### Writing NEWS

**`NEWS.md` states what changed, whether it breaks, and what to do — reasoning goes elsewhere.** One or two lines per change, with the upgrade-critical items first, because a reader who stops after two items must have hit the two that can cost them data or discovery. Detail belongs in roxygen (per-verb behaviour, refusals, return shape) or a vignette (cross-cutting narrative), and NEWS points at it: `?verb`, `vignette("name")`. **Never cite `dev/` or `.kiro/` from NEWS, a vignette, or roxygen** — both are `.Rbuildignore`d, so from an installed package those paths do not exist. (Background: "Why NEWS never cites dev/ or .kiro/".) **Do not delete an explanation that has nowhere to go** — verbose beats lost, so move the destination first and cut second. (Background: "The NEWS slimming precedent", which names the record format to reuse.) "Background" is `dev/conventions-background.md`.

### Vignettes and pkgdown

- **`_pkgdown.yml` index must be kept in sync**: Adding a new exported symbol requires a matching entry in `_pkgdown.yml`. `pkgdown::build_site()` errors with "N topics missing from index" otherwise. Check after every phase that adds exports.

- **pkgdown renders every `vignettes/*.Rmd`, regardless of the `_pkgdown.yml` index**: to *exclude* an article from the built site you must physically relocate the `.Rmd` out of `vignettes/` (e.g. into build-ignored `dev/`), not just drop it from the `articles:` index. Conversely, every `.Rmd` left in `vignettes/` MUST appear in exactly one `articles:` group or `pkgdown::build_site()` is noisy/incomplete. Verify the index matches disk: parse `_pkgdown.yml`, `setdiff()` the indexed basenames against `basename(Sys.glob("vignettes/*.Rmd"))` both ways -- both must be empty. (The earlier index gotcha below is the `reference:`/exports analogue of this.)

- **Deferred vignette suite lives in `dev/vignettes-deferred/`**: after the GOV_SEAM lift-out, the 9 gov-interface articles (S3 promotion, handoff, second-engineer, credentials, buckets/prefixes, and the `ref.json`/`governance.json`/`dispatch`/`two-repos` design notes) plus their `resume_article_4-8.R` scripts were parked there verbatim (build-ignored via `^dev$`), blocked on datomanager's gov API. Two pure-gov articles (`governing-a-portfolio`, `auditing-reproducibility`) were handed off entirely and live at `datomanager/dev/vignettes-from-datom/`. `dev/vignettes-deferred/README.md` holds the reassembly map (original `_pkgdown.yml` grouping, journey order, removed-export list). When datomanager's gov surface ships, rework those articles against it rather than rewriting from memory.

### Pictures that follow the light/dark switch

- **An SVG shown through `<img>` cannot see the page.** It does not know about the site's switch
  (`data-bs-theme`), and browsers disagree about the computer's setting: Safari ignored it, Chrome
  followed it even on a light site. So no colour rules for dark mode inside `logo.svg`; it is drawn
  for a light page, and `pkgdown/extra.css` turns it over when the site is dark.
- **The front page picture is two files in a `<picture>`**, because GitHub has no stylesheet of ours.
  `extra.css` corrects it where the site's switch and the computer's setting differ. Both files come
  from `data-raw/how-it-works.py`; change the script, not the files.
- **Look at four combinations** after a change: computer light or dark, site light or dark.

### Vignette output comes from running the vignette's own chunks, not a copy

From `vignettes-sets-arc` (2026-09-26). Vignettes that need credentials are `eval = FALSE`, so
nothing checks their `#>` blocks, and the last hand-edited transcript shipped because of that.
`dev/e2e-vignettes-s3.R` closes the gap: `knitr::purl()` the Rmd, split on the `## ----label`
headers, knit one chunk at a time into a transcript, then replace each chunk body mechanically,
refusing if the recorded code differs from the vignette's. Five things it taught:

- **A change to how version ids are computed leaves every saved `#>` version stale, and nothing
  fails.** Run the script (its offline backend prints the same ids) and compare.
- **Label every chunk.** The runner finds chunks to skip or special-case by label. The
  unlabelled setup chunk purls as `## ----include = FALSE----`; read naively that is a chunk
  called `include`, and running it sets `eval = FALSE` for everything after.
- **Capture with `cli.unicode = FALSE`, `cli.hyperlink = FALSE`, `cli.hyperlink_file = FALSE`.**
  Vignettes are ASCII-only, and RStudio's cli wraps every path and URL in terminal hyperlink
  escapes, which the first real run's transcript carried verbatim.
- **A verb that returns visibly prints in a transcript.** `datom_sync()` returns its manifest
  visibly, so a bare call prints a wide data frame of paths and hashes after its messages.
  Assign it. `datom_history()` prints full hashes and the committer's name and email: select
  columns and use `short_hash = TRUE`.
- **The offline dry run predicts the real run's versions exactly.** Versions are content hashes,
  so a local-backend run with the same example data produced the same version strings as S3.
  A mismatch between the two is itself a finding.
- **Talk to GitHub with the token the code uses, not the `gh` CLI.** `gh` answers for whichever
  account it is logged into, which need not own `GITHUB_PAT`; a pre-clean through `gh` would look
  for leftovers in the wrong account.

Unresolved: under `Rscript` the runner finished, printed its result, and did not exit unless stdin
was closed (`< /dev/null`). Sourcing from a session avoids it.

