# Engineering notes: rules

Rules for any R code in datom: R and package traps that apply whatever file you edit.
Loaded when any `.R` file is open (`.kiro/steering/notes-rules.md`). Every note, and where it lives: `dev/engineering-notes.md`.

**R toolchain is available here.** R 4.5.2 with `devtools`, `arrow`, `digest`, `testthat`,
`mockery`, `withr`, `git2r`, `rio`, `tibble`, `bit64`. Spec text that assumes "R is unavailable
in the authoring environment" is stale -- run the gates yourself. Write the runner to a temp
`.R` file and `Rscript` it; the shell mangles multi-line `Rscript -e`:

```r
options(crayon.enabled = FALSE)
suppressMessages(devtools::load_all(quiet = TRUE))
res <- as.data.frame(testthat::test_dir("tests/testthat",
  reporter = testthat::ListReporter, stop_on_failure = FALSE))
cat("PASS:", sum(res$passed), " FAIL:", sum(res$failed),
    " WARN:", sum(res$warning), " SKIP:", sum(res$skipped), "\n")
```

Full suite runs in ~13s. `R CMD check --as-cran` needs `_R_CHECK_FORCE_SUGGESTS_=false` unless
`covr` is installed, or it ERRORs on the missing suggested package. `gh issue view N` needs
`GH_PAGER=cat` or it hangs.

- **`return()` inside a `tryCatch` handler returns from the HANDLER, not the enclosing function --
  and the code after the `tryCatch` still runs.** This shipped as a live defect in
  `.datom_check_git_current()` (#104, fixed 2026-08-26): the fetch-failure handler warned and
  `return(invisible(TRUE))`d, which looked like "give up and pass" but only ended the handler, so
  execution continued and compared `HEAD` against **stale cached** upstream refs -- aborting an
  offline developer for being behind a remote they could not reach. It is silent because the warning
  still prints, so the log looks exactly as intended. The shape that works: have the handler
  **return a value**, then branch on it outside the `tryCatch`
  (`fetched <- tryCatch({...; TRUE}, error = function(e) {...; FALSE}); if (!fetched) return(...)`).
  Worth grepping for whenever a handler's body ends in `return()`.

- **`R/` is sourced ALPHABETICALLY, so a namespace-level constant may not be built from values
  defined in a file that sorts later.** DESCRIPTION declares no `Collate`, so the order is filename
  order and nothing else. Hit while adding `R/forward-compat.R`, which needs the union of two
  vectors that live in `R/utils-sha.R`: `f` sorts before `u`, so a constant joining them would be
  evaluated before either existed and the package would fail to **install** -- not at call time,
  where it would be obvious. The fix is to make it a **function**, which looks them up when called;
  it also cannot then fall out of step with either half. `R/manifest-upgrade.R`'s header records the
  same hazard from the other side, where a lookup table holds function objects and so every entry
  must be defined above it in that same file. Two rules, one cause: **anything evaluated while the
  namespace is being built can only see what has already been sourced.**

- **A `cli::cli_alert_warning()` is a MESSAGE, not a condition of class `warning`.** Test it with
  `expect_message()`; `expect_warning()` fails and reads as "the code did not warn at all", sending
  you after a nonexistent bug. Applies to every `cli_alert_*` -- only `cli::cli_warn()` signals a
  real warning.

- **cli pluralization**: `{?s}` requires a quantity reference immediately before it (e.g., `{length(x)} variable{?s}`). Without the quantity, cli throws a confusing error.

- **cli dot-literals**: In cli >= 3.4.0, `{.something}` inside any `cli_*()` call is interpreted as a cli style, not an expression. Wrap **any** function call or variable starting with `.` in parentheses: `{(.datom_build_storage_key(...))}`, `{(.sandbox_storage_label(store$data))}`. This applies to `cli_li`, `cli_alert_*`, `cli_abort`, etc. — not just `cli_abort`.

- **Text datom did not write goes into a cli message as data, never pasted into its text.** cli reads
  `{...}` in message text as R, so a pasted name or error loses its words or worse. Pass it as data
  (`"x" = "{conditionMessage(e)}"`), or through `.datom_cli_literal()` for a list of names, paths or
  finished lines. Doubling braces inside an inline tag does not work (`{.field dose{{mg}` stops):
  format the line first with the values as data (`cli::format_inline()`), then pass the result
  through `.datom_cli_literal()`, as `.datom_column_bullet()` does. `format_inline()` stops on text
  that is not UTF-8, so call `.datom_readable()` on each value first. `test-message-text.R` has one
  test per place.

- **glue + cli markup incompatibility**: `glue::glue()` parses `{...}` itself, so passing a cli-markup string like `"Mismatch for {.val {name}}"` through `glue()` will fail or mangle output. Keep cli markup out of strings passed to `glue()`. For values stored in variables (e.g. a `message` field built in a helper) use `paste0()` to assemble the string; call `cli::cli_alert_*()` separately for display, passing the cli markup directly to the cli function rather than through a variable.

- **NA-safe optional-string guards**: `nzchar(NA)` returns `NA`, which propagates into `if(...)` as "missing value where TRUE/FALSE needed". For optional fields that may round-trip through yaml/json (e.g. `conn$prefix`), guard with `!is.null(x) && !is.na(x) && nzchar(x)` and wrap the `if` predicate in `isTRUE(...)`. Pattern is in `.datom_local_delete_prefix` / `.datom_s3_delete_prefix`.

- **Interpolating two values into one `{.code ...}` span splits it**: `{.code {a} <{b}>}` renders as `` `a` <`b`> `` because cli styles each interpolated value separately, so the literal string never appears and a test for it fails. Build the string first (`x <- paste0(a, " <", b, ">")`) and use `{.code {x}}`.

- **Validate SHA-like inputs before splicing into a storage key**: `.datom_validate_sha(x, arg)` (in `R/utils-validate.R`) enforces 6-64 lowercase hex. Call it wherever a user-supplied `version`/`data_sha` becomes part of a key — `datom_get_lineage()` (version, non-NULL), `datom_parent()` (version), `.datom_read_parquet()` (data_sha). On the local backend an unvalidated `"../../x"` escapes the namespace via `fs::path()`. NB: `datom_read()`'s `.datom_resolve_version()` intentionally accepts short prefixes; the 6-char minimum covers that, so do NOT add the validator there. `datom_get_parents()` inherits the check by delegating to `datom_get_lineage()`. (Test fixtures for these functions must use hex versions/SHAs, not placeholders like `"v_dm_9f3"`.)

- **A compatibility check must sit OUTSIDE any handler that softens read errors.** Three of the
  manifest readers wrap their read in `tryCatch`, and `.datom_check_schema_version()` placed inside
  one produces a different outcome at each site: `datom_list()` / `datom_summary()` reword the
  abort as "Could not read manifest ... Underlying error: <the real message>", demoting the only
  actionable line to a footnote, and `datom_status()` is worse -- its handler turns errors into
  `available = FALSE` and **continues**, so that command alone would stay silent while the others
  stopped. The shape that works: read the document inside the handler, run the check on the
  returned object outside it. `datom_status()` needed restructuring to hold both properties at once
  (an unreachable bucket is still reported, not fatal; a too-new repo is fatal), so if you touch
  that block keep both its tests. Same rule for any future document-level contract check.

- **`{.datom_supported_schema}` is cli markup, not a value** -- a concrete instance of the
  dot-literal gotcha above, and easy to miss because the message still renders (the ceiling just
  vanishes, so "supports up to v" reads as truncated). Splice it as
  `{(.datom_supported_schema)}`. A test asserts the rendered message contains `supports up to v2`
  precisely so this cannot regress into a silently incomplete abort.

- **In a session without a UTF-8 locale, R rewrites good text on the way out, and reads bytes it
  is not told are UTF-8 as something else.** `writeLines()` and `writeBin()` convert marked text to
  the session's encoding (`caf<U+00E9>` on Linux, `caf'e` on macOS, which looks like ordinary
  text), so writes of datom's files use `useBytes = TRUE`. `rawToChar()` and `git2r::content()`
  return unmarked strings, so mark them UTF-8 before parsing. `enc2utf8()` never fails: it writes
  `<c3><a9>` for bytes it cannot convert, which passes `validUTF8()`, so ask
  `.datom_text_lost()` first. `sort(method = "radix")` stops on unmarked text that is not UTF-8,
  and only for some orders of the values, so tidy steps leave such text for the check to refuse.
  Test with `withr::local_locale(c(LC_CTYPE = "C"))` and compare bytes. Windows differs: there,
  `iconv()` in the C locale does not return `NA` for non-ASCII bytes, as macOS and Linux do, so
  `.datom_native_lost()` asks about the C locale directly. Only CI's Windows job shows this.

- **Non-ASCII characters in R source and vignettes**: R CMD check warns on any non-ASCII character in `R/*.R` files (even in comments), and pkgdown/knitr can silently mangle them in `.Rmd` vignettes too. Use only ASCII everywhere -- `--` instead of em-dash, `->` instead of `->`, `...` instead of ellipsis (`\u2026`), straight quotes. Bulk-check with `LC_ALL=C grep -lr '[^[:print:][:space:]]' vignettes/*.Rmd R/*.R`. **Scope note:** the ASCII rule covers `R/*.R` and `vignettes/*.Rmd` *source* only. The generated `README.md` legitimately contains non-ASCII smart-typography (en-dashes, curly quotes) because `output: github_document` applies pandoc smart punctuation to the ASCII `README.Rmd` source. This is normal, pre-existing, present on `main`, and does **not** trip R CMD check -- do NOT "fix" it. Exclude `README.md` from ASCII sweeps.

- **The ASCII-only rule for `R/` is currently aspirational, not enforced -- 22 pre-existing
  non-ASCII characters live in 7 files**: `R/read_write.R` (4), `R/store.R` (4),
  `R/utils-path.R` (9), `R/validate.R` (2), and one each in `R/utils-git.R`,
  `R/utils-storage.R`, `R/utils-validate.R` -- all em dashes (`e2 80 94`) in comments and
  roxygen, all predating the datom-cv1 spec. `R CMD check --as-cran` does **not** flag them
  here (`DESCRIPTION` declares `Encoding: UTF-8`), which is why they survived. Found with
  `LC_ALL=C grep -c '[^[:print:][:space:]]' R/*.R vignettes/*.Rmd | grep -v ":0"`. Keep
  writing new code ASCII-only -- the convention is still right, and a stray non-ASCII char in
  a cli string is a real portability risk -- but do not treat a non-empty result from that
  grep as a regression introduced by your change: check whether your files are in the list
  first. Sweeping the 22 is a one-commit pre-CRAN cleanup, deliberately not folded into spec
  work (`vignettes/*.Rmd` is already clean).

- **In roxygen, a paragraph after the last `@param` belongs to that `@param`.** A blank line does
  not end a tag; only the next tag does. So a description paragraph placed below the argument
  list is rendered inside the last argument's entry, and moves silently when an argument is
  added. Found 2026-09-29 (set-sync-ergonomics task 9): both sync verbs' notes on unsupported
  file formats had sat under `pattern` / `continue_on_error`, then under the new `sources` /
  `x`, through a spec that edited both blocks. Put description paragraphs above the first tag,
  and check the rendered `.Rd` (`grep -n "item{" man/verb.Rd`) when a block ends in prose.

### Two ways a condition's class silently disappears on its way to a handler

Both were found while building the reader-side manifest rebuild (2026-09-10), where the whole
decision is made *by* the class of the condition that came back: a compatibility refusal has to keep
travelling, while a storage failure has to be turned into a return value. Both defects go green in a
suite that only checks that *something* failed.

- **`stop(cnd)` inside one `tryCatch()` handler is caught by that same `tryCatch()`'s `error`
  handler.** The spelling below reads as "re-raise this class, catch everything else", and it does
  the opposite -- the re-raised condition lands in the sibling handler and comes back as a returned
  value:

  ```r
  # WRONG. `stop(cnd)` is caught by the error handler two lines down.
  tryCatch(
    risky(),
    my_class = function(cnd) stop(cnd),
    error    = function(e) list(ok = FALSE, error = e)
  )
  ```

  Catch once, decide afterwards, re-signal from outside every handler:

  ```r
  out <- tryCatch(list(ok = TRUE, value = risky()),
                  error = function(e) list(ok = FALSE, error = e))
  if (!isTRUE(out$ok) && inherits(out$error, "my_class")) stop(out$error)
  ```

- **`purrr::map()` and friends re-signal whatever the mapped function threw as their own error.**
  The result carries `purrr_error_indexed` / `rlang_error` and the original condition is demoted to
  its `parent`, so `inherits(e, "my_class")` is `FALSE` and a class-specific `tryCatch` handler never
  fires. Where a mapped function is expected to raise a condition the caller dispatches on, use
  `lapply()` / `vapply()` and say why in a comment -- otherwise the next tidy-up puts `purrr::map()`
  back. **The test for this needs `expect_error(..., class = , inherit = FALSE)`.** By default
  testthat also matches the class on a chained error's parents, so a plain `class =` check passes on
  purrr's wrapper while a caller's `tryCatch(my_class = )` never fires. Found probing
  `datom_parent(x = )` (2026-09-28): swapping `lapply()` for `purrr::map()` reddened nothing until
  `inherit = FALSE` was added.
- **`purrr::reduce()` does NOT wrap, so the `map()` rule does not extend to it.** Checked on purrr
  1.2.1 (2026-09-29, set-sync-ergonomics task 6): an error thrown inside `reduce()`'s function
  reaches the caller with its own class first, while the same error from `map()` arrives as
  `purrr_error_indexed`. The apply loop of `datom_sync()` was first written with base `Reduce()`
  "to keep the class", and the probe swapping in `purrr::reduce()` reddened nothing, even under
  `inherit = FALSE`. So the choice guarded nothing. The loop now uses `purrr::reduce()`, as the
  conventions ask. Probe the claim before writing a comment that depends on it.

- **A credential failure is the case that cannot be lost** (s3-credential-function, 2026-12-03).
  A store's credential function is called inside storage requests, deep under handlers written for
  ordinary storage errors, and a user whose login expired must see "log in again", not "Could not
  read the stored manifest". So the failure is labelled once, where datom calls the function
  (`.datom_cred_call()`: `datom_credentials_failed` or `datom_credentials_invalid`, both
  `datom_credentials_error`), and every handler around code that can reach the function passes it
  on as its first line:
  ```r
  # WRONG: error = catches what the first handler raises, and rewords it.
  tryCatch(
    .datom_storage_read_json(conn, key),
    datom_credentials_error = function(e) stop(e),
    error = function(e) NULL
  )
  # RIGHT: the pass-on line first, and error = the last handler listed.
  tryCatch(
    .datom_storage_read_json(conn, key),
    error = function(e) {
      .datom_pass_credentials(e)
      NULL
    }
  )
  ```
  Loops over such code use `lapply()` / `vapply()`, not `purrr` (the rule above), and a client is
  got before the handler, not inside it (`.datom_s3_get_client()`). Two tests hold this:
  `test-credential-handlers.R` reads the loaded namespace and fails on any `purrr::` call (except
  `reduce`, `accumulate`, `detect`, `some`), `try()`, or handler of `tryCatch()`,
  `withCallingHandlers()` or `rlang::try_fetch()` for a class a credential failure carries, around
  code that can reach the function, without the pass-on line; `test-credential-sweep.R` forces the
  failure at every storage request of every exported command and checks the caller gets it
  unchanged. A false alarm from the first is fixed by the harmless safe form, not by an exemption.

### A declared-but-unpopulated field has to be spelled `list(x = NULL)`, not a conditional assign

`list(a = 1, b = NULL)` keeps `b` as a name; `meta$b <- NULL` **removes** it. So the two ways of
writing "this field exists but its value is not known yet" are not interchangeable, and datom uses
both deliberately:

- **Declared, because the value arrives later in the same pipeline.** `parquet_sha` in
  `.datom_build_metadata()` and `document_sha` in `.datom_build_set_metadata()` are both declared as
  `NULL` because the byte hash is not knowable until the payload has been serialized. Both fields are
  outside the version identity, which is what makes the deferred assignment safe.
- **Conditionally assigned, because absence is a real state.** `original_file_sha`, `parents`,
  `custom` and friends are added only when non-NULL, so an absent field is spelled by omitting the
  key rather than by a null value.

**`jsonlite` does NOT omit a NULL element -- it writes `{}`.** Verified:
`write_json(list(kind = "set", document_sha = NULL), auto_unbox = TRUE)` produces
`{"kind":"set","document_sha":{}}`, and reading that back gives an empty named list rather than an
absent key. (An earlier version of this note, and design.md section 4 of the datom-sets spec, both
claimed the key is dropped. It is not. The claim was believed because the case never arises today,
for the reason in the next paragraph.)

**So a declared field must be populated -- or explicitly removed -- before the document is written.**
`parquet_sha` gets away with it by accident of two paths: `datom_write()` either assigns a real hash
or assigns `NULL`, and `meta$parquet_sha <- NULL` **removes** the element rather than setting it, so
no `{}` has ever reached a file. Any new declared field inherits that obligation without inheriting
the accident.

**The same fact bites when EMPTYING a field on an object a caller already holds**, which is a third
case the two above do not cover. `datom_update_members()` has to stop an edited set from claiming the
version it was read as, and `x$version <- NULL` would delete the name -- changing `names(x)` on a
documented return shape, and silently, since `x$version` answers `NULL` either way. The spelling that
empties without removing is `x["version"] <- list(NULL)`. A test on `names()` before and after is what
holds it, because every assertion on the field's *value* passes under both spellings.

The consequence for a field-set contract: a `setequal(names(meta), ...)` assertion about the
in-memory object is satisfied by a key whose value is `{}`, so it cannot tell a populated document
from an unpopulated one. That is a reason to assert on the written bytes wherever the count is
load-bearing, not a reason to switch to a conditional assign -- the conditional form drops the key
from the in-memory object too, which breaks the contract outright.

**The same fact decides the OPPOSITE way one level down, in a set member.** A member with no tags
must **omit** the key: a payload is a list of member records, none of which has a fixed field set to
honour, and R2.10 says a writer never emits `"tags": {}`. So `datom_member()` builds the record with
`list(id = ...)` and adds `tags` only when there are any -- the spelling `list(id = ..., tags = tags)`
would keep the name and put an empty object into every untagged member of the stored file.

**Nothing about identity can catch either case, which is what makes them worth a note.** An absent
tag map and an empty one both encode as `h(0x03)` under `datom-sv1`, so no hash moves and no golden
changes; a test that compares hashes passes whichever spelling is used. The guard has to be an
assertion on the emitted JSON. The rule to carry: **decide per field whether absence is a real state,
then assert on the bytes, because the in-memory object and the identity hash are both blind to the
difference.**

### `l[["missing"]]` on a list is a subscript ERROR, not NULL

`list(a = 1)$b` is `NULL`; `list(a = 1)[["b"]]` aborts with "subscript out of bounds". So the
`x[[field]] %||% default` shape -- which reads as the obvious way to take an optional field whose
**name is in a variable** -- fails on exactly the documents it exists for.

Hit while generalising the version-history scan to look up either `parquet_sha` or `document_sha` by
name (`.datom_lookup_history_object_sha()`, `R/write-steps.R`): every history entry written before a
field existed lacks it, which is the normal case rather than the edge case. Test presence first:

```r
if (!is.list(entry) || !(field %in% names(entry))) return("")
value <- entry[[field]]
```

`purrr::pluck(entry, field)` also returns NULL and is fine; `$` is not available when the name is a
variable, which is what makes this shape tempting in the first place.

### A closure leaks a connection only once the connection has been FORCED

Also 2026-09-14, while pinning that `$fetch` on a set member carries no credentials. The hazard is
real: a factory defined *inside* a function that holds `conn` puts that frame on the closure's parent
chain, and `saveRDS()` then writes the PAT into the file. But the first probe of the broken shape
found **no** token in the bytes, which looked like the guard being unnecessary.

The reason is R's lazy arguments. In the probe, the outer function never used `conn`, so it was still
an unevaluated promise whose environment is the **caller's** -- and for `saveRDS()` the global
environment serializes as a reference rather than by value, so nothing came along. Adding one line
that touched `conn` reproduced the leak exactly.

Two consequences. **For the code**: a namespace-level factory is not enough on its own; every
argument gets `force()`d, so nothing is left as a promise pointing back at a frame that holds a
connection. **For the test**: search the serialized bytes for a token **value** the fixture invents,
not for a field name -- a dev-loaded package keeps source references, so the serialized closure
carries the text of its own source file, which mentions `github_pat` in an example. And use
`grepRaw()`: `rawToChar()` refuses the embedded NULs in serialized R objects.

### "Not there" and "could not look" are different answers, and a `tryCatch` erases the difference

Found in review 2026-09-19, on the `commit_sha` merge. The shape is general and this is the third
time the spec has closed it: a silent handler sitting inside the function whose output decides
whether a guarantee holds.

```r
# The defect. An unreachable store and an empty one produce the same answer.
stored <- tryCatch(.datom_storage_read_json(conn, key), error = function(e) NULL)
if (!is.list(stored) || length(stored) == 0L) return(nothing_known)
```

Downstream, "nothing known" meant "work it all out from git, then upload the file whole" -- so a
value only storage had was destroyed, in the one case where it could not be reconstructed.

- **The existence probe is what separates them**, and **its own failure counts as could-not-look**,
  never as absence: an unreachable store cannot report that a file is missing. Without the probe a
  first-ever write reports loss where storage never held anything -- a false loss report is worse
  than noise, because it points at recovering a value that never existed.
- **You cannot tell an unreachable store from a corrupt file.** Both `.datom_s3_read_json()` and
  `.datom_local_read_json()` raise their own `cli_abort()` for a network failure and for unparseable
  bytes alike. So any policy that treats the two differently needs a different mechanism, not a
  different handler.
- **Refuse only if something else can still repair the file.** Refusing here would have deadlocked:
  the repair verb goes through the same helper, so a stored document that will not parse could never
  be replaced. A derived projection is *meant* to be rebuilt -- the rule it must satisfy is "not in
  silence", not "never".
- **Report on the loss, not on the failed read.** If the value could be reconstructed anyway, nothing
  was degraded and a warning is noise. Gate the message on a version actually ending up without a
  value.
- **Audit silent handlers by kind, not in bulk.** In the same file, five give-ups signal *absence*
  (they leave a gap that had no stored value either, so nothing is lost) and one signals *loss*. Say
  which is which at the site, or the next reader tidies them into one handler.

**`cli::cli_warn()` / `cli_abort()` resolve a plural against the most recent quantity in the SAME
message**, so a `{?s}` in a bullet that names no count aborts with "Cannot pluralize without a
quantity" -- from inside the warning, which turns a diagnostic into an error. Bind `n <-
length(x)` and use `{n}` in each bullet that pluralizes, and make sure a test actually triggers the
message: the failure is invisible until it fires.

