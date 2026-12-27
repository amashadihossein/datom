# Engineering notes: testing

Writing tests, probes and dev scripts: how a test can pass while checking nothing, and how to probe a guard.
Loaded when a file under `tests/testthat/` is open (`.kiro/steering/notes-testing.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`sandbox_store_local()` / `sandbox_store()` accept `attach_gov = TRUE` (default)**: when `attach_gov = FALSE`, the gov component is `NULL` and no gov dir is created. `sandbox_up()` branches on `!is.null(store$governance)`. `sandbox_promote_gov(env, gov_store)` mirrors Article 4's flow for testing the no-gov -> gov transition end-to-end.

- **A test file cannot see `setup.R`'s namespace swaps by calling them directly (under `R CMD check`)**:
  `testthat:::test_env(package)` is literally `env_clone(asNamespace(package))`, and that clone is
  taken **before** setup files are sourced. So `setup.R`'s
  `assignInNamespace(".datom_s3_client", <blocker>, ns = "datom")` replaces the live namespace
  binding, but a bare `.datom_s3_client()` written at test-file scope resolves through the *clone*
  and reaches the **original** function. Under `devtools::load_all()` + `test_dir()` the lookup
  falls through to the live namespace, so the same line passes locally and fails only in
  `R CMD check` -- discovered exactly that way in Task 12.5 (check ERROR: `argument "access_key"
  is missing`, while `getFromNamespace()` in the same run showed the blocker installed). Two
  consequences: (1) the fail-closed network guard is still **effective** where it matters, because
  package internals are closures over the live namespace and do resolve the blocker -- the guard
  protects leaking *package code*, which is its whole purpose; (2) any test that wants to assert on
  a `setup.R`-installed binding must read it with `utils::getFromNamespace(name, ns)` and call
  that, never name it bare. Live example: the Requirement 16.6 test at the end of
  `test-identity-contract.R`. This also explains why nothing else in the suite ever noticed --
  every other test mocks its own bindings and never calls a chokepoint directly.

- **Run new test files under BOTH run modes before declaring them green**: `devtools::load_all()` +
  `testthat::test_dir()` (the fast local loop) and the installed-package path
  (`R CMD check`, i.e. `test_check()` against `<pkg>.Rcheck/<pkg>`) do not resolve bindings
  identically -- see the namespace-clone gotcha above. The cheap way to check the second mode
  without a full re-check is to run, from `<pkg>.Rcheck/tests`:
  `Rscript -e '.libPaths(c(normalizePath("../../<pkg>.Rcheck"), .libPaths())); library(testthat); library(<pkg>); test_check("<pkg>", filter = "<file>")'`
  (write it to a temp `.R` file -- the shell mangles multi-line `Rscript -e`). Two other
  check-only differences to expect: `dev/` is Rbuildignored, so the `dev/datom_cv1_reference.R`
  parity test (Property 11) legitimately reports SKIP 1 there while the local run reports 0; and
  a plain `R CMD check --as-cran` ERRORs with "Package suggested but not available: covr" on a
  box without covr installed -- run it with `_R_CHECK_FORCE_SUGGESTS_=false` (environmental, not
  a package defect).

### testthat sorts as the C locale does, so it hides a sort that follows the session

`test_that()` collates in the C locale, where `"B"` comes before `"a"`; most sessions put `"a"`
first. A sort that lost `method = "radix"` therefore passes every test that does not change the
collation: removing it from each of the seven sorts behind a version id or a set's `data_sha` left
them all green (coverage review of the `version-id` spec). Set
`withr::local_collate("en_US.UTF-8")`, skip if no locale sorts `"a"` first, and compare with what
`withr::with_collate("C", ...)` gives.

### A test that expects unreadable bytes needs a UTF-8 session

In a Latin-1 session the byte `e9` is a perfectly good e-acute, so a test that writes it and
expects a refusal fails there. Such a test starts with
`skip_if_not(isTRUE(l10n_info()[["UTF-8"]]), "needs a UTF-8 session")`. No CI leg has a Latin-1
session; the run that shows it is in `dev/releasing.md`.

### Testing storage side effects without mocking storage

Techniques from the S1-S6 integration suite (`tests/testthat/test-identity-contract.R`). They
matter whenever a test needs to prove something did *not* happen.

- **A real project needs no mocks at all.** Real git repo + real **local bare remote** (so
  `.datom_git_push()` works -- it does `git2r::remotes(repo)[[1L]]`, which subscript-errors
  without a remote, the reason older tests mocked the push) + a real `backend = "local"` store.
  `.datom_check_git_current()` needs no mock either (early-returns with no remote, works
  normally with one), and a conn with `gov_root = NULL` makes the location check
  (`.datom_check_location_agrees()`, called only when `conn$gov_root` is set) skip. See `local_identity_project()`, and `dev/e2e-cv1-identity.R` for the
  same fixture as a runnable walkthrough.
- **Prove "no upload" by counting calls to the data-file upload, not with a backdated mtime.**
  From #155 a table's data file goes through `.datom_storage_upload_absent()`, which never
  touches a stored file, so a backdated modification time survives an attempted upload too and
  proves nothing. Count calls instead: `mock_upload_absent(NULL)` in `helper-mock.R` passes each
  call through to the real upload on a real project and records the keys. Byte comparison cannot
  distinguish "not uploaded" from "uploaded identical bytes" either. Two traps found moving the
  tests over (2026-10-31): a counter left on the old `.datom_storage_upload()` stays at zero
  whatever the write does, so a "nothing was uploaded" test stays green with the guard removed;
  and in `test-identity-contract.R` the revert test is the only guard of the history branch of the
  hash decision, which only a count can see (without the branch the write finds the file stored
  and records the same hash). A set's payload goes through the same upload (since #155 task 3),
  and so does the repair's payload restore, so the set tests count calls the same way; the restore
  checks for the stored payload first and only calls the upload when it is missing.
- **Prove "verified before parsed" with a valid imposter**: swapping in a *different but
  readable* parquet is the only corruption arrow would happily accept, so the abort can only
  come from the `parquet_sha` check. A single flipped byte fails either way and proves less.
- **Locate stored objects through `.datom_local_path()`**, not a hand-written
  `{prefix}/datom/...` path, so a storage-layout change breaks the code rather than silently
  passing a test that looks in the wrong place.

### `conditionMessage()` on a cli error carries terminal escape codes

`cli::cli_abort()` formats its message for the terminal, so the string carries ANSI colour codes
and OSC-8 hyperlinks: `\033[31m` to start red, `\033]8;;file://...` to make a path clickable.
`conditionMessage()` returns that formatted string, escapes included.

- **Printing it is fine.** The terminal consumes the codes, which is the whole point of them, so
  every `cli_abort(..., "i" = "Underlying error: {conditionMessage(e)}")` site reads correctly and
  needs no change.
- **Storing it is not.** Any field datom *returns* holding that text will show the codes as
  literal `\033[31m` noise the moment a caller prints the string itself, writes it to a log, or
  puts it in a report. Wrap those in **`cli::ansi_strip()`**. Three fields needed it (fixed
  2026-08-29): `datom_status()`'s `$tables$error`, `datom_sync()`'s `error` column, and the
  per-table `error` in the metadata sync result. `datom_sync()`'s was the worst, being a data
  frame cell.
- **The distinction to apply to a new field**: is this text going into a message, or into a value
  the caller keeps? Only the second needs stripping. A local copy used for pattern matching --
  `grepl("403|Forbidden", conditionMessage(e))` -- is fine, though be aware the codes surround
  the segments, so a pattern spanning styled and unstyled text will not match.
- **A TEST FOR THIS IS VACUOUS UNLESS IT FORCES COLOUR ON.** `Rscript`, `devtools::test()` and CI
  all run without a colour-capable terminal, so cli emits no escapes at all and the assertion
  passes whatever the code does -- which is exactly why the defect survived to 0.1.1. Use
  `withr::local_options(cli.num_colors = 256, cli.hyperlink = TRUE)`, then assert with
  `expect_false(grepl("\033", x, fixed = TRUE))`. Confirm the test reddens when the fix is
  removed; without forced colour it will not.
- **Reproducing what a user reports**: an interactive console has colour on, so a string that
  looks clean in your test run can look mangled in their paste. To see what they see, force the
  same two options.

### A probe fixture can be small enough to pass by coin flip

Found 2026-09-13 while probing the set write. The rule datom relies on is that breaking the code on
purpose reddens something -- so a probe that reddens **nothing** is either evidence the guard is
missing or evidence the fixture is too small to distinguish the two behaviours. Distinguish them
before concluding either.

The concrete case: the set payload's members are sorted by name in the file and by digest in the hash,
deliberately, and swapping the file to digest order reddened **zero** assertions. The guard existed;
the fixture had **two** members, and two items sorted by digest agree with name order half the time.
With five members it is one chance in 120, and the fixture is now five names pinned at one version
where digest order is the exact **reverse** of name order -- asserted inside the test, so the pinning
is visible rather than incidental.

The generalisation: **a fixture for an ordering, dedup, or selection rule needs enough elements that
the wrong rule cannot coincide with the right one.** Two is almost always too few. Where a fixture can
be chosen so the two rules disagree outright, assert that disagreement in the test body -- otherwise
the next reader cannot tell a pinned fixture from an arbitrary one.

### A probe harness must restore from its own copy, never from `git checkout`

Learned expensively on 2026-09-14, probing the set read. The probe loop is: apply a deliberate
defect, run the affected tests, count what reddens, put the code back. A harness that put the code
back with

```sh
git checkout -- R/set.R R/read_write.R   # NEVER do this in a probe loop
```

deleted the entire task's implementation, because HEAD predates it. **The code under probe is by
definition uncommitted** -- that is what the probe is checking -- so git is the one restore source
that cannot work. Copy the files to a temp directory before the first probe and restore from those
copies:

```python
shutil.copy2(src, backup)   # once, before any probe
...
shutil.copy2(backup, src)   # after each probe
```

Two things made the recovery cheap and are worth arranging in advance: `devtools::document()` had
already been run, so every roxygen block survived in `man/*.Rd`, and the test file was a separate
new file the harness did not touch. Recovery was verified by re-running `document()` (the `man/`
diff came back empty) and by line count against the earlier `git diff --stat`.

If a probe run must touch tracked files, `git stash` is not a fix either -- it is the same class of
tool. Commit the work first, or copy it aside.

**And the copy must be taken once, from a tree known to be good.** Learned the next day, 2026-09-15,
following the rule above and still corrupting the tree. A probe crashed partway through -- the
deliberate defect made the package fail to load, which the harness did not survive -- so the tree was
left mutated. The harness was then re-run, and its first act was to take a **fresh** backup: it copied
the mutated files and recorded them as pristine. The next probe layered its own defect on top, and the
result was a source file carrying two deliberate defects with no clean copy anywhere. Repair was by
hand, from knowledge of what had been written.

Three cheap habits remove it:

* **A fixed backup path, reused.** `file.path(tempdir(), "probe-pristine")` rather than
  `tempfile()`. If the directory already exists, restore from it and do not overwrite it.
* **Refuse to take a backup from a tree that does not parse.** Two lines, and it is the check that
  would have caught this one.
* **Restore inside the error handler, not only on the happy path.** A probe whose defect stops the
  package from loading is a *successful* probe; the harness has to treat that as a result and clean
  up, not propagate it and stop.
* **`on.exit()` at the top level of an `Rscript` file never runs.** It only fires when a function
  returns, so a script-level `on.exit(file.copy(backup, src))` silently restores nothing. Found
  2026-09-28 (set-sync-ergonomics task 3): four probes layered their defects into one file, and
  because each run took its own fresh backup, the per-run copies were of the mutated tree -- the
  hazard above, reached by a different route. A fixed copy taken once beforehand is what recovered
  it. Put the probe body in a function, and `cmp` the tree against the fixed copy after every probe.
* **An interrupted tool wait does not stop the harness.** Found 2026-09-29 (set-sync-ergonomics
  task 6): the agent's wait on a probe run was cancelled partway through, and the Python driver
  and its current `Rscript` child kept running and kept rewriting `R/`. So after any interruption,
  check `ps` for the driver before touching or comparing the tree. Restoring by hand while it runs
  loses to its next probe. Let it finish, or kill it, then `cmp` against the fixed copy.
* **`paste0("file: ", character(0))` is `"file: "`, not `character(0)`.** A harness that reports
  failures as `paste0(f, ": ", failed_tests)` prints one phantom failure per clean file, so the
  control probe looks red and every count is off by one. Found 2026-09-28 (set-sync-ergonomics
  task 5). Guard with `if (length(failed_tests))`, and write the harness output to a file rather
  than reading it off the terminal: cli's progress output carries carriage returns that overwrite
  lines on screen. **It bit package code too**, a day later: the set sync preview built its
  "no current version" warning with `paste0(name, " in ", project)` over empty vectors, so every
  clean preview warned about one blank artifact. No unit test saw it (they checked the warning
  fired when it should); the vignette dry run did. `sprintf()` returns `character(0)` for empty
  input, and a test that a clean call prints only its summary line pins it.

### The restore must run inside a function

A probe script that edits a file and puts it back with `on.exit()` must do so inside a function. At
the top level of `Rscript`, `on.exit()` never fires. The script exits with the edit still in place,
and each later probe stacks its edit on top. On #134 that left five probe edits in two source files,
found only by checking the files against a saved copy. Wrap the edit, load and test in
`main <- function() {...}`, and check with `diff` against the saved copy after the run.

### A guard that only fires on a rare route needs that route's test, not the obvious one

Same task, and it is the concrete case for the guard-test rule. The write path hands the uploader the
commit it just made, and the guard says: do not use it if storage already records one for that
version. Nine tests covered the field and **none** of them reddened when that guard was deleted,
because every ordinary write mints a *new* version, so the guard never runs.

The route that reaches it is **reverting an artifact to earlier content**: the version already exists
so no history entry is appended, but a new commit is made and handed over, and without the guard the
entry is repointed at it. Ask what state makes a guard fire, then build that state -- a guard whose
tests all run through the common path is untested by however many of them there are.

### A test can observe a layer that cannot distinguish the two behaviours

The family behind four separate findings, and the reason the guard-test rule in
`.github/copilot-instructions.md` is not ceremony. **Two shipped and were found by
probing; one was spotted before the bad test was written.** The honest count matters --
"four instances of a defect" and "instances, one of them prevented" are different claims.

| Where | Shape | Caught |
|---|---|---|
| datom-sets Task 13 | a shipped test that could not fail | by probe, after shipping |
| datom-sets Task 14 | a shipped test passing through the wrong guard | by probe, after shipping |
| datom-sets Task 12 / AC16 | the same hazard, spotted before the test was written | at audit; never a defect |
| datom-sets Task 16 / AC2 | a shipped test that could not fail, four ways over | by probe, after shipping |

**AC2 is the canonical case, because the property being tested destroys its own obvious
observable.** The claim: re-writing a set with an identical payload does nothing. Delete
the early return that makes it a no-op and every assertion in its own test stays green.
Four reasons, each sufficient alone:

* the reported action is assigned from the change type, so a write that skipped the
  return and did the entire job still reports `"none"`;
* both hashes are recomputed from the same payload either way;
* appending a version already in the history dedups, so the length is unchanged;
* **an identical payload leaves git nothing to commit, so HEAD does not move either.**

That last one is what makes this the example to remember. The obvious fix is to read the
commit id before and after -- which is what the neighbouring test for the same property
under dirty caller files legitimately does -- and here it cannot fail, because a no-op
and a completed write leave git in the same state. **No amount of careful reading finds
this.** What survives is what the caller is *told*: a skipped write says so and a
completed one announces itself.

The rule, stated so it transfers: **a test that asks a write what it reported cannot tell
a no-op from a completed write.** Generalised: when a property's "nothing happened" state
is indistinguishable from its "everything happened" state at the layer you are observing,
move the observation, and the only way to know you have moved it far enough is to break
the code and watch.

### A criterion that names a mechanism needs an assertion for the mechanism

Discovered 2026-09-19, sweeping the datom-sets acceptance criteria, and it is a distinct
failure from the one above. **The shape: a criterion states a mechanism as well as an
outcome, and only the outcome is asserted.** In a healthy repo the mechanism and its
plausible alternative produce the same result, which is exactly why no test separates
them -- and exactly why the criterion bothered to name the mechanism.

Two live instances, both found by reading the criteria for a "how" clause and then
probing it, and both now fixed:

* **The kind check reads the per-artifact metadata document from storage, never the
  manifest row**, because the manifest can lag behind a write that got partway through.
  Sourcing it from the manifest instead left every test in the file green. The fixture
  that separates them makes the two **disagree** in the direction a half-finished write
  produces: storage knows the artifact, the manifest does not mention it. **Strip the row
  from both manifest copies** -- the clone's and storage's -- or you have ruled out one
  wrong source and not the other. The first draft of that test stripped the clone alone
  and a manifest-reading implementation sailed through it.
* **A set's stored payload is refused before it is parsed.** Moving the hash check to
  after the parse left every assertion green: the abort still happens, same class, same
  message. Only the absence of the parse *call* separates them, and the order is the
  point of the check rather than a detail of it -- those bytes are unverified and may be
  hostile, so a parser is what they must not reach.

**How to find these**: read each criterion for a phrase of the form *reads X rather than
Y*, *from storage not the manifest*, *before parsing*, *through the shared helper*,
*recorded not recomputed*. Most criteria state only an outcome, so the scan is bounded --
ten candidates out of 37 in that sweep, of which eight already had their own assertion.

**The fix pattern is two assertions, not one bigger one.** `commit_sha` is the template:
carry-forward and re-derive are two halves of one claim, and they got a test each, so
neither can be mistaken for the other.

### Probing a guard: the procedure, and the two ways a probe lies

The coverage rule is that a criterion or guard counts as covered only when a named test
**goes red on a deliberate break of the behaviour it claims**. Reading a test and judging
it relevant is not coverage. The procedure below is what makes the resulting red counts
mean something; it came out of 81 probes in datom-sets Task 16.

**Run a control, once per session.** A comment-only edit that changes no behaviour must
redden nothing. Without that result every red count in the sweep could be noise from
reloading the package, and there is no way to tell afterwards.

**A probe that reddens nothing is AMBIGUOUS, not a pass.** It means one of three things,
and they need different responses: the guard is missing; the fixture is too small to tell
the two behaviours apart; or **the probe did not change any behaviour**. That third one is
the common one and it looks exactly like the first two. Real examples, all from one sweep:

* an edit that selected hash fields by the full allowlist instead of the intersection --
  no-op, because the JSON serializer drops null entries;
* an edit that passed old labels into a rebuild while the line two below still restored
  them verbatim -- neutralised by its own neighbour;
* a test fixture edited to strip a manifest row from the clone, while the code under
  probe read storage's copy.

So before recording "nothing reddened, therefore a hole": confirm the edit changes an
observable. Compute both values side by side if that is quicker than reasoning about it.

**Count errors as well as failures when a script reads testthat's results.** An
`expect_error(..., class = )` that meets an error of a different class does not fail: it lets the
error through, and testthat records the test under `error`, not `failed`. A harness summing only
`as.data.frame(devtools::test(...))$failed` therefore reports a removed class as green. Sum
`failed` and `error`. Found 2026-10-16 on #129, when every class probe, and the control, came back
zero; the control alone could not have caught it, since it was rightly zero.

**A crude probe reads like evidence and is not.** An edit that makes the package fail to
load, or reddens 80 tests because the write path no longer works, answers nothing about
the criterion you were asking about. Narrow it until exactly the intended behaviour
differs. The same applies from the other side: a break that reddens its own test *and*
seventy others is not diagnostic -- record it as such rather than as a clean pin, because
a regression there will not point at the criterion.

**And restore from your own copy, never from git** -- see the probe-harness entry above,
which exists because that cost a whole task's work once.

**A guard no caller can reach cannot be probed, so decide its fate once and say so at the
site.** Two cases in set-sync-ergonomics went opposite ways, and both are right. A kind filter
in the set write's provenance check could never fire (every own-project member of a product
repo is a table) and nothing depended on it, so it was left out (task 4). The early return
opening `.datom_refuse_import_on_product()` cannot fire either, since both callers test the
same condition first, but it keeps the helper correct for a future caller that skips that
test, so the owner kept it (2026-09-29). Without a comment at the site, every coverage review
reports it as a gap again.

### An offline stand-in cannot test the configuration it stands in for

From `sets-release-readiness` Task 2 (2026-09-23), and it cost a real run to find.

`dev/e2e-sets-s3.R` was dry-run offline first by swapping the S3 stores for local
ones -- a cheap, high-value trick that caught a genuine design error in seconds (a
`mode: product` repo refuses `datom_sync()`, so a set's members cannot be onboarded
by the repo that holds the set). Then the first real run died anyway, on
`datom_store_s3()` aborting with *"argument access_key is missing, with no
default"*.

**The offline run could not have caught it.** The local backend takes no
credentials, so the very line that was wrong -- a store constructor called without
keys -- was the line the stand-in replaced. Swapping a backend tests **logic** and
is blind to **configuration**, and the blindness is exactly shaped like the swap.

So: dry-run offline to check the walk, and expect the first credentialed run to
fail on something the dry run structurally could not see. Budget a real run rather
than treating it as a formality. The cheap heuristic for what remains untested
after a stand-in: anything the stand-in itself had to change.

The fix in that case was to stop building a second store and reuse the component
the run already had, dropping only the PAT -- so there is one credential path
rather than two that can drift.

The article runner's offline backend (`dev/e2e-vignettes-s3.R`) swallows whatever extra settings a
chunk passes to its stand-in store. An example chunk with a made-up organisation and server
therefore passed offline and stopped the real run (2026-12-25). When a chunk is added to those two
articles, decide whether the script should skip it.

### A mocked `requireNamespace()` can hide `cli` from every later test

rlang remembers, from the first error message it formats, whether `cli` is there. A test that mocks
`requireNamespace()` and runs first makes it decide there is none, and later tests that read message
text fail (33 of them, with one file run first). `tests/testthat/setup.R` formats one `cli` error
before any test for that reason.

### Timestamped test resources trade a loud failure for a quiet one

Also from `sets-release-readiness` (2026-09-24), and it applies to every script
under `dev/` that creates real infrastructure.

Both credentialed E2E scripts named their GitHub repo and S3 prefix with a
timestamp, to isolate runs. The cost only shows up later: a run that dies before
teardown leaves an orphan repo and an orphan prefix that **nothing will ever
collect**, and because each has a unique name, nothing collides to tell you. Two
orphan repos and their objects sat in the account until someone thought to look.

Fixed names plus **delete-if-exists at startup** invert that:

* a failed run is self-healing -- the next run clears what it left;
* at most one set of leftovers can exist at any time;
* leftovers have a predictable name, so you can find them by eye rather than by
  pattern-matching a list;
* teardown verification still works, because the run that checks owns the name.

What it gives up is concurrent runs, which a script one person runs by hand does
not need. **Clean both the repo and the storage prefix every time** rather than
trying to detect whether the last run finished: they fail differently (duplicate
repo name versus the namespace-occupied check) and a half-cleaned pair is the state
that confuses.

### Keychain prompts are per-binary on macOS, so a script that reads one will nag

From `sets-release-readiness` (2026-09-25). A dev script pulled AWS keys with
`keyring::key_get(..., keyring = "remotes")`, which prompted for a password on
almost every run and failed outright under `Rscript`.

Two causes compound, and neither is fixable from inside the script:

1. macOS authorises keychain access **per application binary**. R.app, RStudio's R
   and the `Rscript` binary are different binaries, so each needs its own grant and
   "Always Allow" does not carry across them.
2. A **named** (non-login) keyring is a separate keychain file with its own lock
   timer, on top of that.

Under `Rscript` there is no way to service the prompt at all, so it is not a
"console versus Rscript" problem so much as a which-keychain problem that `Rscript`
exposes.

**Dev scripts should read credentials from the environment only.** Reading the
environment cannot prompt, so it cannot surprise anyone, and it works identically
in every context. Getting secrets *into* the environment is the caller's business:
`~/.Renviron` for a machine you control (same trust level as
`~/.aws/credentials`), or `Sys.setenv()` in your own session if you would rather
pull from a keychain -- then the prompt happens once, where you expect it, rather
than inside a script you run repeatedly.

This is the package's own secret-handling principle applied to tooling: datom
receives secrets explicitly and never discovers them.

### Tests without suggested packages: which tests need a guard, and where it goes

CRAN's "noSuggests" check runs the tests with every Suggests package absent, including `rio`.
Issue #92 found 47 failures there in 0.2.0, when `git2r` was suggested too; it has been in Imports
since 0.3.0 and needs no guard. Reproduce from a built tarball (the `noSuggests` job in
`R-CMD-check.yaml` runs the same thing):

```
_R_CHECK_DEPENDS_ONLY_=true _R_CHECK_FORCE_SUGGESTS_=false NOT_CRAN=false \
  R CMD check --no-manual --no-vignettes --no-build-vignettes --ignore-vignettes datom_*.tar.gz
```

**Which tests fail is not the obvious set.** A test that calls a suggested package itself already
skips: on CRAN, testthat (>= 3.3.0, hence the floor in DESCRIPTION) turns a missing-package error
into a skip. A test that reaches the package only **through a datom verb** fails, because datom's own
check (`.datom_check_rio()`) stops with an ordinary error that testthat reports as a failure. So the
guard belongs on tests that call datom, not on tests that call the package -- the opposite of where it
looks needed.

**Where the guard goes.** Put `skip_if_not_installed()` in a fixture only when **every** caller of
that fixture needs the package; otherwise put it at the top of each test that does. A fixture guard
on a shared fixture skips tests that would have passed -- in #92, guarding
`create_test_datom_repo()` or `setup_gov_matrix_env()` would have dropped 6 passing tests. No
file-level skips: `test-conn.R` would lose over a hundred passing tests. Some tests use no fixture at
all (a verb checks for its package before validating its arguments), so a per-test guard is the only
option for them.

**Two settings that hide the problem.** `NOT_CRAN=true` (which `devtools::test()` and
`r-lib/actions/setup-r` both set) disables the auto-skip, so tests that call a suggested package
directly fail on a machine without it; that is accepted and out of scope, and the CI job pins
`NOT_CRAN=false` for that reason. And `withr` cannot be absent when `setup.R` runs, because it is a
hard Import of testthat -- a guard for its absence could never fire, so `setup.R` carries a comment
instead.

### CRAN runs a short list of test files

`tests/testthat.R` holds the list. The first win-builder run of 0.3.0 spent 25 minutes on tests, and
CRAN flags a package whose whole check passes 10. The list keeps what can differ between systems
(hashes, version ids, text, paths, stored files) and one real project from write to read. On Linux it
took a tenth of the suite's time (2026-12-27).

It applies only to `R CMD check` without `NOT_CRAN=true`: CRAN, win-builder and the `noSuggests` CI
job. The other CI jobs and `devtools::test()`, the Latin-1 run included, run every file. A new test
file is not on the list unless you add it, so add one only if its result can differ between systems.

### A probe that trips the writer's vocabulary check is too crude

Probing "a set's metadata carries exactly these fields" (AC42) by adding an **unknown** field to the
set metadata builder reddened eight tests, because every later write of that set now meets a field
the writer cannot classify and refuses (the forward-compatibility vocabulary check). That reddens
the target test, but also everything downstream, so it cannot show the target test is what guards
the property. Add a field the build **does** recognise but a set must not carry (e.g.
`size_bytes`, a table field on the excluded list): only the field-set tests fail.

