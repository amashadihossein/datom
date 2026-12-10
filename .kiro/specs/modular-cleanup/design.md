# Design -- modular cleanup and lean session context

**Status**: **approved by the owner on 2026-12-08.** Reviewed by Claude Code at `d71942e`; its seven
points were taken with the owner the same day (`reviews.md`): sections 3, 4, 5 and 6.2 changed. The
move check's own probes (M1-M5, section 1) were added at approval, in place of a second review.
**Requirements**: `requirements.md`, approved 2026-12-08.
**Research**: the scripts in `research/` measure today's call graph (`measure.R`), simulate the moves
(`simulate-moves.R`), check the move order commit by commit (`move-order.R`), list section headers
left over emptied sections (`orphan-headers.R`), check load order (`file-order-check.R`) and probe
R's comparison (`identical-probe.R`). Their results below are from `60e1dbd` and `d71942e`.

## 1. Read first

**What this spec may change.** Files under `.github/`, `.kiro/`, `dev/` and `tests/testthat/`; the
placement of functions under `R/`; `DESCRIPTION` only if a test needs a package declared (none is
expected: `codetools` is already in `Suggests`); `.Rbuildignore`; and a new
`.git-blame-ignore-revs`. No line of code inside a function changes.

**Invariants.** Each is checked mechanically, and the check is named.

| | Invariant | Checked by |
|---|---|---|
| I1 | No definition's text changes: code, comments inside it, and the roxygen and comments directly above it | the move check (section 4) |
| I2 | Every top-level name in `R/` is defined in exactly one file | the move check |
| I3 | No wrong-way call exists that is not on the allowed list, and every line on the allowed list is a wrong-way call that exists | the layering test (section 3) |
| I4 | Every file that holds a datom function is in exactly one block, and every file in the block list holds a datom function | the layering test |
| I5 | No rule leaves an always-loaded file, and every line moved out of a doc is found in its new home | the cut list the owner reviews, and the line check (section 6) |
| I6 | The full test suite passes at the same count before and after each move commit | `devtools::test()`, its count in the commit message |

**Correctness properties** (each shown once by a probe, AC4):

| | The layering test fails when ... | Probe |
|---|---|---|
| P1 | a new wrong-way call appears | add a call from a foundation function to a sync function in a scratch copy |
| P2 | an allowed call no longer exists | add a made-up line to the allowed list |
| P3 | a file holding functions is missing from the block list | delete one file's line from the block list |
| P4 | the block list names a file holding no function | add a made-up file name |
| P5 | some functions have no source file while others do | strip the source reference from one function before the check |

The move check (section 4) is the main proof that a move changed nothing (R0.2), so it is shown to
fail too, once each, in task 1, on a scratch copy of the repo (owner, 2026-12-08, in place of a
second review of the design):

| | The move check fails when ... | Probe |
|---|---|---|
| M1 | a comment inside a function's body is edited | R's `identical()` ignores this by default |
| M2 | one line of a function's roxygen is edited | roxygen is not part of the loaded package |
| M3 | a function is copied into a second file instead of moved | R would keep one of the two copies silently |
| M4 | a section header is edited, and separately when one is deleted; the deletion removes one of the two copies of `# --- datom_store_s3: S3 component constructor ---` in `store.R` | loose comments may change file but not text, and are counted with repeats |
| M5 | a constant's value is changed | values other than functions are compared |

## 2. The block list

**File**: `tests/testthat/layering/blocks.txt`. Blocks in order, bottom to top; each block's files
below its name:

```
# datom's blocks, bottom to top. A function may call functions in its own block
# and in blocks listed earlier in this file, never in a block listed later.

[foundation]
utils-validate.R
utils-path.R
...

[storage]
utils-local.R
...
```

- `[name]` starts a block. Blank lines and lines starting with `#` are ignored.
- A block's one- or two-sentence purpose, once the owner has written or approved it (R5.1), goes on
  the lines starting with `>` straight after the block name. Keeping it here gives the map one
  source for the blocks.
- **`datom-package.R` is not listed.** It holds the package's help page and three top-level
  expressions but no function, so it has no calls to place, and P4 would refuse it. Requirement
  R2.1's table lists it under foundation as a description; the block list holds only files with
  functions. The same goes for any later file without functions.

**Before and after.** The block list starts with today's 36 files holding functions. Each move
commit that creates a file adds it, in its block, in the same commit (I4 fails otherwise).

## 3. The layering test

**Files**: `tests/testthat/test-layering.R`, with the code that reads the package in
`tests/testthat/helper-layering.R`, so the map script (section 7) can use the same code.

**What the helper does.**

1. Reads every object in `asNamespace("datom")` and keeps the functions (450 today).
2. Finds each function's file with `utils::getSrcFilename()`. If no function has one, the source
   references were not kept: return a marker the test skips on. If some have one and some do not,
   that is P5: the test fails and names the functions without a file.
3. Finds each function's calls with `codetools::findGlobals(f, merge = FALSE)`, keeping the names in
   both `$functions` and `$variables` that are datom functions. A function passed by name, as in
   `lapply(x, .datom_sync_one)`, appears only under `$variables`, so reading `$functions` alone
   would miss it. A function's call to itself is dropped.
4. Maps both ends of each call to a block through `blocks.txt`.

Calls `codetools` cannot see are not counted: a name built as a string (`do.call("f")`,
`match.fun()`); S3 dispatch through `UseMethod()`; and a call inside a cli or glue message string,
which runs when the message is shown, such as
`"GitHub PAT: {.val {(.datom_mask_secret(x$github_pat))}}"`; and code under a literal
`if (FALSE)`, which `codetools` skips because it can never run (found by task 1's first P1 probe,
which planted its call there and so tested nothing). All are rare in datom (the last: 4 in
`store.R` at `d71942e`, each calling a `store.R` function, so none hides a call between files), and
a call the test cannot see cannot make it fail falsely.

**What the test checks**, in order, each failure naming what it found:

1. Every file holding a function is in `blocks.txt` (P3), and every file in `blocks.txt` holds a
   function (P4).
2. Every wrong-way call (callee's block later than the caller's) is on the allowed list (P1). The
   message names the caller, the callee and both blocks.
3. Every line on the allowed list is a wrong-way call that exists (P2). The message says to delete
   the line.

**Skips.** As `test-credential-handlers.R` does for its code-reading test: `skip_on_cran()`,
`skip_on_covr()`, `skip_if_not_installed("codetools")`, plus a skip when no function has a source
reference. Checked during research: after `R_KEEP_PKG_SOURCE=yes R CMD INSTALL`, all 450 functions
have their file, so the test runs in CI's R CMD check jobs, which set that variable. Whether it can
run under the coverage tool is checked in task 1; if it can, the `skip_on_covr()` goes.

**The allowed list**: `tests/testthat/layering/allowed-calls.txt`, one call per line as
`caller -> callee`, sorted, with `#` comments allowed. It starts with today's 69 wrong-way calls.

**Measured at the start** (`research/measure.R`, at `60e1dbd`). The brief's numbers came from a
rougher scan; these replace them:

| | Today | After the moves (simulated) |
|---|---|---|
| Functions | 450 | 450 |
| Calls between datom functions | 994 | 994 |
| Wrong-way calls | 69 | 0 |
| Blocks in the largest loop | 12 of 13 | none |
| Largest group of files that all reach each other | 28 of 36 | 3 of 41 |
| Average share of files a change can reach through callers | 77% | 34% |

The groups left after the moves are each inside one block: `heal.R` + `pull-push.R` +
`write-steps.R` (write protocol), `set.R` + `set-edit.R` + `set-members.R` (sets),
`manifest.R` + `manifest-rebuild.R` (documents) and `credentials.R` + `utils-s3.R` (storage).

**Adding the test changes the suite's count.** The baseline that every move must keep (I6) is the
count after task 1, not the 7671 recorded in the requirements.

## 4. The move check

**File**: `dev/move-check.R`. Run as `Rscript dev/move-check.R record <file>` before a move and
`Rscript dev/move-check.R compare <file>` after it.

**What it records** (R4.2):

| Record | From | Holds |
|---|---|---|
| Namespace | `pkgload::load_all()` | for each function: its code with source references removed (`utils::removeSource()`, then `deparse()`) and its source text (`as.character(attr(f, "srcref"))`). For each other value: the value. For `.datom_session`, `.datom_cred_registry` and `.datom_cred_state`: their contents. Left out: `.__NAMESPACE__.`, `.__S3MethodsTable__.`, `.__DEVTOOLS__` |
| Source | parsing `R/` | for each top-level expression: its text joined to the comment lines directly above it (no blank line between), and its file. An assignment is keyed by its name; any other expression by its text together with the comment lines above it, so the two top-level `NULL`s that anchor help pages (in `datom-package.R` and `utils-validate.R`) stay distinct. Each block of comment lines not directly above an expression is a loose comment, recorded with its file |

**What compare passes.**

- Namespace records are equal.
- Source records are equal, except that a definition's file may differ. The script prints every
  definition whose file changed: that list is what the commit moved.
- The loose comments across all files are equal as a collection counted with repeats (each text,
  and how many times it appears), each unchanged in text. Counting matters: one loose comment,
  `# --- datom_store_s3: S3 component constructor ---`, appears twice in `store.R`, and a plain set
  would let one copy be deleted unseen. One may change file, and the script lists every one that
  did, as it lists moved definitions. This lets a
  section header move, unchanged, with its section (owner, 2026-12-08); an edited or deleted one
  fails.
- No name is defined in more than one file (I2; 471 names today, none duplicated).

Anything else fails, naming the difference. Blank lines between definitions are not compared, so
where a moved function lands in its new file, and the blank lines around it, can be chosen freely.

**Where moved functions go.** At the end of the destination file, in the order they had in their
old file. No new comment is written; the block's card in the map describes each file.

**Section headers.** Some files divide their functions with headers like
`# --- Shared manifest access ---`. When every function under a header moves, the header moves with
them, unchanged, above them in the new file. At `d71942e` that is four headers
(`research/orphan-headers.R`): `datom_conn S3 class` (`conn.R` to `conn-class.R`), `Parent
constructor` (`lineage.R` to `lineage-commands.R`, in move 11 with `datom_parent()`, the function it
names, although its third function, `.datom_parent_record()`, leaves only in move 12, for
`utils-sha.R`), `Shared manifest access` (`sync.R` to `manifest.R`) and `S3 namespace safety`
(`utils-validate.R` to `utils-sha.R`). A header that keeps some of its functions stays where it is
(ten of them).

## 5. The moves

**57 functions, one commit per destination file** (R4.3). The list below is derived from the
measured graph (R4.8): 45 moves clear a wrong-way call, and 12 more keep related functions together
(owner, 2026-12-08). With all 57, the simulation leaves no wrong-way call; removing the 12
grouping moves together also leaves none.

| # | Destination | From | Functions | Clears calls? |
|---|---|---|---|---|
| 1 | `utils-validate.R` | `member.R`, `utils-git.R` | `.datom_is_text_scalar`, `.datom_validate_tag_map`, `.datom_drop_empty_tags`, `.datom_check_repo_address`, `.datom_git_address_kind` | yes; the two tag helpers group with `.datom_is_text_scalar` |
| 2 | `utils-git.R` | `repo.R` | `.datom_git_ahead` | yes |
| 3 | `manifest.R` (new) | `sync.R`, `member.R`, `heal.R`, `validate.R` | `.datom_read_manifest`, `.datom_manifest_skeleton`, `.datom_manifest_summary`, `.datom_manifest_names_at`, `.datom_clone_artifact_names`, `.datom_notify_manifest_upgraded`, `.datom_declared_project`, `.datom_manifest_rows`, `.datom_artifacts_of_kind`, `.datom_declared_artifact_kind` | yes |
| 4 | `conn-class.R` (new) | `conn.R` | `new_datom_conn`, `.datom_conn_for`, `.datom_require_gov`, `is_datom_conn`, `print.datom_conn` | yes; the last two group with the object |
| 5 | `heal.R` | `read_write.R` | `.datom_push_metadata_s3` | yes |
| 6 | `write-steps.R` (new) | `read_write.R`, `sync.R`, `forward-compat.R` | 20 functions: `.datom_commit_and_publish`, `.datom_store_data_file`, `.datom_read_metadata`, `.datom_write_metadata_local`, `.datom_resolve_version`, `.datom_resolve_document_sha`, `.datom_lookup_history_document_sha`, `.datom_lookup_history_object_sha`, `.datom_build_set_metadata`, `.datom_check_artifact_kind`, `.datom_check_project_field`, `.datom_sync_data_metadata`, `.datom_update_manifest_entry`, `.datom_repair_results`, `.datom_report_repair`, `.datom_repair_restore_payloads`, `.datom_restore_set_payload`, `.datom_stop_payload_restore_failed`, `.datom_check_write_entry`, `.datom_writer_floor_gate` | yes; 7 of them group with the rest |
| 7 | `conn.R` | `utils-path.R`, `ref.R` | `.datom_render_readme`, `.datom_follow_ref_in_clone`, `.datom_resolve_data_location` | yes |
| 8 | `store.R` | `utils-path.R` | `.datom_store_constructor_snippet` | yes |
| 9 | `pull-push.R` (new) | `utils-git.R`, `forward-compat.R` | `.datom_git_pull`, `.datom_stop_pull_blocked`, `.datom_reset_floor_leftover`, `.datom_git_push` | yes |
| 10 | `read_write.R` | `utils-sha.R` | `.datom_sync_metadata` | yes |
| 11 | `lineage-commands.R` (new) | `lineage.R`, `query.R` | `datom_parent`, `.datom_parents_from_set`, `datom_get_parents`, `datom_get_lineage` | yes; `datom_get_parents` groups with `datom_get_lineage` |
| 12 | `utils-sha.R` | `lineage.R`, `utils-validate.R` | `.datom_parent_record`, `.datom_check_namespace_free` | yes |

Not moved: `.datom_has_changes()` stays in `read_write.R` with `datom_write()`, its caller (the
brief moved it only because its other caller, `.datom_sync_metadata()`, sat in a lower block; that
function now moves up instead). The test stand-ins `interactive` and `readline` stay in `sync.R`
(owner, 2026-12-08).

**Order.** The numbering is an order in which no commit adds a wrong-way call, so each leaves the
suite green: a move removes the allowed lines it clears and adds none, because the test fails on a
new wrong-way call. The rule behind it: a caller moves up before, or with, the function it calls.
`research/move-order.R` checks an order commit by commit on the measured graph; on this one the
count falls from 69 to 0 with nothing added at any step. (The draft's first numbering added a
wrong-way call at three moves; the review of `d71942e` found it.) If a later change to the plan
makes a move add one, the move is reordered, never allowed. The exact lines each move clears are
known only once the allowed list exists, so task 1 records them per move.

**Load order.** Moving a function between files could change behaviour only if something that runs
at load time read a name from another file. `research/file-order-check.R`, run at `60e1dbd`: 25
top-level expressions run at load time besides function definitions (constants, environments, the
two test stand-ins, and three expressions in `datom-package.R`), and none reads a name defined in
another file. Task 1 records this result before the first move (R4.7, AC11).

**Each move commit** (R4.3), message headed `Move only: <functions> to <file>`:

1. `Rscript dev/move-check.R record /tmp/before.rds`.
2. Cut each definition, with the comments directly above it, from its old file; paste at the end of
   the destination.
3. Add a new file to `blocks.txt`; delete the cleared lines from `allowed-calls.txt`.
4. `Rscript dev/move-check.R compare /tmp/before.rds`: passes, and lists exactly the planned
   functions.
5. `devtools::document()`: `git diff man/` shows only the "Please edit documentation in R/..." line
   of each moved function's page.
6. `devtools::test()`: the baseline count, 0 failed.
7. The message records: the move check's list, the test count, the allowed list's new length, and
   the `man/` result.

**Help pages.** Most moved functions, internal ones included, have a page under `man/` (internal
ones are `dot-*.Rd`, marked `@keywords internal`). The page's first lines name the source file, so
that line changes and nothing else. Three moved functions are exported (`datom_parent`,
`datom_get_parents`, `datom_get_lineage`) and one is a registered S3 method (`print.datom_conn`);
`NAMESPACE` does not change, because it lists names, not files.

**`.git-blame-ignore-revs`**: one commit after the last move lists all twelve move commits, with a
comment line naming each. The file goes into `.Rbuildignore`, since R CMD check notes hidden files.
GitHub reads it for its blame view; local `git blame` reads it once
`git config blame.ignoreRevsFile .git-blame-ignore-revs` is set, which `dev/tooling.md` notes.

**This PR is merged with a merge commit** (owner, 2026-12-08), as #161 was. The file names the move
commits by id, so they must reach `dev` unchanged: a squash would fold them into one commit that
also holds the test and the docs, and a rebase would give them new ids. The PR description says so.

## 6. The docs track

### 6.1 Slimming `.github/copilot-instructions.md` (R1.2)

- **Where moved text goes**: `dev/conventions-background.md`, a new file no steering rule loads.
  Each rule that loses its story or long reasoning ends with a pointer, `(Background:
  dev/conventions-background.md, "<heading>".)`.
- **What moves**: dated stories, justifications longer than about two sentences, and examples
  longer than a few lines. Every rule, table and "Don't" stays.
- **The cut list**, shown to the owner before any edit: one row per passage, with its section, its
  first words, its size, where it goes, and the pointer left behind. It goes in `research/` as
  `instructions-cut-list.md`.
- **The line check**: `dev/doc-move-check.R <old-commit> <file>` lists each line removed from
  `<file>` since `<old-commit>` that is not found, as a whole line, anywhere in the files the commit
  added or changed. It ran by hand for the README patch; this makes it a script. Reworded lines
  (headings, pointers) show up and are named in the commit message.

### 6.2 Splitting `dev/engineering-notes.md` (R1.3)

**Files**, under `dev/notes/`:

| File | Holds | Loaded by the steering file | Pattern |
|---|---|---|---|
| `rules.md` | rules for any R code in datom | `notes-rules.md` | `**/*.R` |
| `testing.md` | writing tests and probes | `notes-testing.md` | `**/tests/testthat/**` (not `**/tests/**`, which would also match datom-py's Python tests) |
| `<block>.md`, for each block that has notes | notes about one block | `notes-<block>.md` | that block's files, as a list |

**`dev/engineering-notes.md` becomes the index**: one line per note, with its heading and the file
it is now in. It keeps its name because closed specs and the instructions cite
`dev/engineering-notes.md, "<heading>"`, and those citations then still lead to the note. The
existing steering file `.kiro/steering/engineering-notes.md` keeps loading it for `.R` files, now
at a few KB.

**Which note goes where** is a list of all 33 notes, shown to the owner before the split (decision
9). Sorting rule: a note about one block's code goes to that block; a note about tests or probes to
`testing.md`; a note that applies to any R code to `rules.md`. A note that fits two places goes to
the one where missing it costs more, and the index names both.

**Patterns.** Kiro accepts a list under `fileMatchPattern`. Task 4 checks the patterns actually
match: whether `**/*.R` matches `R/heal.R` in this workspace, which holds two folders (`datom` and
`datom-py`; datom-py has no `.R` files and no `testthat` folder). The owner opens an `R/` file, a
datom test and a datom-py test in the Kiro IDE and confirms which notes loaded for each.

The line check (6.1) runs on the split, against the old `dev/engineering-notes.md`.

### 6.3 Reading a spec in parts (R1.4), and reviews in their own file (R1.5)

- Quick start step 2 in `.github/copilot-instructions.md`, and step 3 of the quick context in
  `dev/README.md` (already partly done by the README patch), say: read the status block at the top
  of `tasks.md`, then the current task, then the design's invariants and correctness properties,
  then the requirement and design sections the task cites (search for their IDs or headings).
- The spec-start steps (`.github/copilot-instructions.md`, item 0c) add `reviews.md` to the spec's
  files, and say review rounds go there, not in `tasks.md`.
- The agent's own saved notes on handling Claude Code reviews are updated to say the same.

## 7. The map (R5)

**File**: `dev/map.R` writes `dev/map.md`. It sources `tests/testthat/helper-layering.R` for the
calls and reads `blocks.txt` for the blocks and their purposes.

**What `dev/map.md` holds.**

1. **A diagram of the blocks**: a Mermaid flowchart (GitHub and the Kiro preview draw it), blocks
   bottom to top, an arrow for each pair of blocks with calls between them, labelled with the number
   of calls.
2. **A card per block**: its purpose (from `blocks.txt`), its files, its exported functions (from
   the package's exports), the blocks it uses and the blocks that use it, and its notes file if it
   has one.
3. **The detail**: per block, each function with the datom functions it calls.

**Kept current by hand.** The map is regenerated by running `Rscript dev/map.R`; nothing runs it
automatically. The layering test keeps the rules true whether or not the map is current, so a stale
map can show old counts or an old file list, never a call the rules forbid. The README's
maintenance list gets the step "regenerate `dev/map.md` after moving functions or adding a file".
This is a gap left open on purpose: a test that fails on a stale map would fail on every edit that
adds a call.

**Making the order easy to recall** (R5.2) is settled with the owner at task 6, once the map exists.

## 8. Tasks, in outline

`tasks.md` will hold these; listed here so the design can be judged against the order.

1. The layering test, the block list, the allowed list (69 lines), `dev/move-check.R`; probes P1-P5
   and M1-M5; the per-move lines each move clears; the load-order result. Coverage-tool check.
2. Slim the instructions: cut list (owner stop), then the edit and the line check.
3. Reading specs in parts, and `reviews.md` (docs).
4. The moves, twelve commits in the order of section 5, then `.git-blame-ignore-revs`.
5. Split the engineering notes: the sorting list (owner stop), then the split, the steering files,
   the pattern check with the owner, and the line check.
6. The map: block purposes (owner stop), `dev/map.R`, `dev/map.md`, and how to recall the order.
7. Spec completion: measure again (R3.5), `dev/e2e-solo-local.R`, the follow-up proposal issue (R6),
   one Claude Code read of the branch, the PR.

The notes split comes after the moves so each block's notes can name its final files.
