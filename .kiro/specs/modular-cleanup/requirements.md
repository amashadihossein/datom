# Requirements -- modular cleanup and lean session context

**Issue**: none; the owner judged one not needed (2026-12-08).
**Branch**: `spec/modular-cleanup`, cut from `dev` at `44c5fd6` on 2026-12-08. **One PR into `dev`**
for both tracks (owner, 2026-12-08).
**Tier**: 2. Nothing here changes what datom does: the docs track edits only `.github/`, `.kiro/` and
`dev/`, and the code track moves functions between files without changing them. Run with a lighter
process than a Tier 3 spec (decision 9).
**Status**: **approved by the owner on 2026-12-08.** Reviewed twice by Claude Code before that
(`reviews.md`). After the review of `bf8be6c`: R0.2, R1.3, R2.1, R2.2, R3.3, R3.5, R4.2, R4.5, R4.6,
decisions 1, 4 and 5, AC4 and AC6 changed; R4.9, AC10 and AC11 added. After the review of
`d85443e`: R2.2 and R4.2 changed. After the review of `eb6a354` (2026-12-13), R1.2 and AC1 reworded to the
result the owner accepted (no size target).
**Test baseline**: 7671 expectations, 0 failed, 0 skipped (`devtools::test()` on this branch at
`90a1934`, 2026-12-08).
**Source**: a brief worked out by the owner with Claude Code (handoff
`claudecode_office/inbox-kiro/2026-12-09-modular-cleanup/prompt.md`), scoped with the owner on
2026-12-08. The brief's measurements came from an approximate scan; this spec measures again (R3).

## Goal

datom has been built in long agent sessions, and the owner has found it harder to take part as a
design partner rather than a reviewer of features. The owner's preferred shape is **blocks strung
together**: the whole can be understood at a high level, and any one block can be read without
holding the rest in mind.

At the level of single functions datom already has that shape. At the level of files it does not:
most files can reach most others through their calls, because many functions sit in a file that does
not match what they do. Since R loads every file of a package into one shared namespace, and datom
sets no load order (no `Collate` field), moving a function to another file changes nothing about how
it runs.

So this spec:

1. cuts what every session loads, without losing a rule (the docs track, R1);
2. names datom's blocks and their order, and adds a test that stops calls going the wrong way (R2,
   R3);
3. moves functions into the files their block implies, changing none of them (R4);
4. builds a map of the blocks that the test keeps true (R5).

## R0. Function comes first

The owner's rule for this spec (2026-12-08): housecleaning is secondary to function, so nothing here
may put datom's behaviour at risk.

1. No exported function changes its name, arguments or behaviour.
2. No moved function changes. Each move is proven by comparing every object in the package before
   and after, and by checking that each name is defined in one file only (R4.2), not only by a
   passing test suite.
3. No rule is dropped from the docs. Each docs change is proven by finding every removed line in its
   new home (R1.2, R1.3).
4. Where tidiness and safety pull apart, safety wins, and the tidier option is recorded for later
   (as with decision 4).

## Requirements

### R1. Lean session context

1. **`dev/README.md` keeps only what every session needs.** Done in `90a1934` (Claude Code's patch,
   applied unchanged): completed specs, backlog, release steps and tooling notes moved to
   `dev/history.md`, `dev/backlog.md`, `dev/releasing.md` and `dev/tooling.md`; 90 KB down to 15 KB.
   Checked: every removed line is in a new file or was reworded in place.
2. **`.github/copilot-instructions.md` keeps every rule in place, and moves out the history and the
   long reasoning.** Dated stories ("Added 2026-10-16, after #131 ..."), long justifications and long
   examples go to an on-demand file, and the rule they explain points at it. No size target: most of
   the file is rules, which stay, so moving the rest frees about 15% (owner, 2026-12-08; the draft
   aimed at half). The README's older copy of the working rules is removed where the instructions
   state them (owner, option b). The owner reviews a cut list (each passage, where it goes, the
   pointer left behind) before any edit. Afterwards, every removed line is found in its new home.
   (decision 6)
3. **`dev/engineering-notes.md` is split by kind of note, with an index.** (decision 7)
   - rules for any R code in datom load whenever an `.R` file is in context;
   - notes about writing tests and probes load when a test file is in context;
   - notes about one block load when that block's files are in context, in one file per block that
     has notes;
   - an index, one line per note naming its file, loads whenever an `.R` file is in context, so a
     session always sees that a note exists.
   Every line of the old file is found in a new one. A steering file can name several file patterns
   (a list under `fileMatchPattern`, per Kiro's steering docs, checked 2026-12-08), so one notes file
   can match all of a block's files.
4. **A spec is read in parts.** The quick start, in `.github/copilot-instructions.md` and in
   `dev/README.md`, says: read the status block at the top of `tasks.md`, then the current task, then
   the design's invariants and correctness properties, then the requirement and design sections the
   task cites. (decision 8)
5. **Reviews go in their own file.** From this spec on, review rounds are recorded in
   `.kiro/specs/{feature}/reviews.md`; `tasks.md` holds the status block and the tasks. Closed specs
   are not edited. (decision 8)

### R2. The blocks and their order

1. datom's `R/` files fall into 13 blocks, listed bottom to top. A block may call itself and any block
   listed before it; a call to a block listed after it is a **wrong-way call**. A function's block is
   the block of the file it is in.

   | # | Block | What it holds |
   |---|---|---|
   | 0 | foundation | input checks, paths, hashing rules, lineage merging, package docs, example data |
   | 1 | storage | S3 and local backends, credentials, store objects |
   | 2 | git | git operations |
   | 3 | documents | version ids, `metadata.json`, version history, the manifest, the connection object's shape |
   | 4 | governance | the governance register, `ref.json`, projects |
   | 5 | write protocol | heal, pull and push, the steps every write shares |
   | 6 | connection | opening a connection |
   | 7 | tables | `datom_read()`, `datom_write()` |
   | 8 | sets | sets and their members |
   | 9 | lineage | the lineage commands: `datom_parent()`, `datom_get_parents()`, `datom_get_lineage()` |
   | 10 | sync | `datom_sync()` |
   | 11 | inspect | validate, query, summary |
   | 12 | repo admin | init, clone and the other repo commands |

   The owner accepted this list on 2026-12-08 (decision 1).
2. The block of each file, and the order of the blocks, live in one plain-text file under
   `tests/testthat/layering/`, which both the layering test (R3) and the map (R5) read. (`dev/` is not
   shipped, so R CMD check could not read it there.) (decision 5) The layering test fails when a
   file holding datom functions is missing from the list, so a new file cannot escape the check, and
   when the list names a file that holds no datom function, so a renamed file cannot leave a dead
   entry behind.

### R3. The layering test

1. A test finds every call from one datom function to another, maps each to its blocks, and fails on
   any wrong-way call not on the allowed list.
2. The allowed list is a plain-text file under `tests/testthat/layering/`, one call per line. It
   starts with today's wrong-way calls. The test also fails when a listed call no longer exists, so
   the list can only shrink, and each commit's diff shows which calls it removed.
3. The test reads the functions of the loaded package, not the files under `R/`, so it runs under
   R CMD check and in CI rather than skipping. It learns each function's file from the source
   references R keeps with it. Those exist under `devtools::test()` and in CI, which sets
   `R_KEEP_PKG_SOURCE: yes` in both R CMD check jobs; they do not exist on CRAN or under a plain local
   `R CMD check`.
   - It skips on CRAN, and wherever source references are absent.
   - It **fails**, rather than passing, if fewer functions are matched to a file than the package
     has, so it cannot pass having checked nothing.
   - Its behaviour under the coverage tool, which rewrites functions, is checked; it skips there if
     needed, as `test-credential-handlers.R` already does.
4. The test runs in the CI job that has no suggested packages installed, or skips there by the
   repo's rule for suggested packages.
5. The test's first run gives this spec's own measurement of the starting state (wrong-way calls,
   blocks in a loop, files in the largest knot), recorded in `tasks.md`. The same three numbers are
   measured again at the end, so the spec reports what it changed.

### R4. Functions move to the file their block implies

1. Functions move between files with no change: roxygen, comments and body byte for byte. Tests stay
   where they are.
2. Before and after each move, a script records:
   - every function in the namespace: its code, and its source text (R's `identical()` ignores source
     text by default, so a comment edited inside a body would otherwise go unseen);
   - every other value as it is, and each of datom's own environments (`.datom_session`,
     `.datom_cred_registry`, `.datom_cred_state`) by its contents. The objects R and devtools add to
     a namespace (`.__NAMESPACE__.`, `.__S3MethodsTable__.`, `.__DEVTOOLS__`) are left out;
   - from parsing `R/`: each top-level definition's text together with the comments and roxygen
     block above it, and the file it is in. Roxygen is not part of the loaded package, so only this
     record can show it moved unchanged.

   The two records must match, except for the file of each moved definition. The script also checks
   that every top-level name is defined in exactly one file (today: 471 names, none in two files).
   The comparison alone would miss a function copied instead of moved: R keeps one of the two
   identical copies, so the record does not change, and a later edit to the copy R ignores would do
   nothing.
3. One commit per destination file, saying it is a move only, with: the full test suite passing at the
   baseline count; the code comparison passing; `devtools::document()` changing nothing except the
   source-file line in the `man/` page of a moved exported function; and the allowed list shrinking by
   exactly the calls the move was meant to clear. The results go in the commit message.
4. Move commits are listed in `.git-blame-ignore-revs`, so `git blame` skips them.
5. New files, where the moves need them: `conn-class.R` (the connection object), `manifest.R`
   (reading and summarising the manifest), `pull-push.R` (pull, push and their helpers),
   `write-steps.R` (the steps every write shares) and `lineage-commands.R` (`datom_parent()`,
   `datom_get_parents()`, `datom_get_lineage()`). (decision 5)
6. Pull, push and their helpers move to `pull-push.R`, unchanged. Push keeps the pull it runs first
   (decision 4). Every caller of push is in the write protocol block or above it, and push calls only
   git helpers and pull, so no wrong-way call remains from either.
7. Before the first move, check that nothing in `R/` depends on file order (for example, a top-level
   assignment that reads a value defined in another file). If anything does, stop and raise it with
   the owner.
8. The list of moves is derived from the layering test's allowed list, not taken from the brief's
   table.
9. `datom_get_parents()` and `datom_get_lineage()` move from `query.R` to `lineage-commands.R`, with
   `datom_parent()`. `datom_lineage_union()` stays in `lineage.R` (foundation), because
   `datom_write()`, in a lower block than lineage, uses it. (decision 1)

### R5. The map

1. A dev script, `dev/map.R`, writes `dev/map.md` from the block list (R2.2) and the layering test's
   call data, so the map cannot drift from the code. It has:
   - one diagram of the blocks, with arrows for the calls between them;
   - one card per block: its purpose in one or two sentences written or approved by the owner, its
     files, its exported functions, which blocks it uses and which use it, and a pointer to its notes
     (R1.3);
   - the detail: functions grouped by block, with what each calls.
2. The block order is made easy to recall. The method is open (owner, 2026-12-08) and is settled when
   the map is built.

### R6. The follow-up is filed, as a proposal

At the end of this spec, a GitHub issue proposes the change this spec leaves out: one entry point
for "start a change" that every command calls once, which runs the merge check, pull, heal's reset and
heal's publish in a fixed order; removing the hidden pull from push; and removing the internal
`.healed` argument from `datom_write()`. It is marked as a proposal for the owner to decide, and holds
the evidence: the five commands that run those steps by hand today, and `.healed` appearing on
`?datom_write`. (decision 3)

## Out of scope

- Any change to an exported function's name, arguments or behaviour.
- The heal algorithm, and the decision that datom keeps no separate record of a write in progress.
- Removing the pull from push, and the single "start a change" entry point (R6 files them as a
  proposal).
- Any on-disk format.
- datomanager, datom-py and other packages.
- Moving test files to match the new code files.
- Editing closed specs, whose `R/file.R:NNN` citations will go stale. `dev/check-spec.R` reports
  those as a note, not a failure.

## Decisions

All taken with the owner on 2026-12-08.

| # | Decision | Chosen | Set aside |
|---|---|---|---|
| 1 | The block list and order | The 13 blocks in R2.1; the write protocol below connection (the owner trusted the agent's call); a lineage block holding the three lineage commands, after the review | `datom_parent()` inside the sets block; a lineage block holding `datom_parent()` alone, or renaming it "parent" |
| 2 | How the work ships | One spec and one PR into `dev` for both tracks; the datom-py draft cleanup and the README patch ride along | A docs PR first, then a code PR |
| 3 | The single "start a change" entry point | Filed at the end as a proposal issue, with its evidence (R6) | Building it here |
| 4 | Making push's pull visible | Not here: push still pulls first. After the review, pull and push both move, unchanged, to `pull-push.R`, so no wrong-way call remains from them | Splitting push into "push" and "pull, then push" now, which edits code every write runs; moving pull alone, which left "push calls pull" as a permanent exception |
| 5 | Names and places | `conn-class.R`, `manifest.R`, `pull-push.R`, `write-steps.R`, `lineage-commands.R`; the block list and allowed list as plain text in `tests/testthat/layering/` | The brief's `write-core.R` and `lineage-cmd.R`; `pull.R` and `parent.R`, which fit only before the review |
| 6 | Slimming the instructions | Every rule stays; history and long reasoning move to an on-demand file; cut list reviewed first | Also moving whole topic sections into file-triggered steering, which a session designing before opening a file would not see |
| 7 | Splitting the engineering notes | By kind (everywhere-rules, test notes, block notes) plus an index of every note | One file per block, which would hide the everywhere-rules from most edits |
| 8 | Reading specs and recording reviews | Read the status block, the current task, the design's invariants and correctness properties, and the cited sections; reviews in `reviews.md` | Reading only the cited sections |
| 9 | Process | Requirements, design and tasks each approved; during the work, stops only where the owner decides (the instructions cut list, the notes split, each block's purpose, the PR); full suite and the code comparison on every move commit; `dev/e2e-solo-local.R` at the end; one Claude Code read of the branch before the PR | A stop after every task, and the real-S3 end-to-end run |

## Acceptance criteria

- **AC1.** `.github/copilot-instructions.md` keeps every rule, its history and long reasoning are in
  `dev/conventions-background.md` behind pointers, the README no longer repeats the working rules,
  and every removed line is in its new home.
- **AC2.** `dev/engineering-notes.md` is split by kind with an index, and every line of it is in a
  new file.
- **AC3.** The quick start reads a spec in parts, and this spec keeps its reviews in `reviews.md`.
- **AC4.** The layering test passes, and each of its refusals is shown once by a probe: it fails on a
  new wrong-way call, when an allowed call disappears, when a file is missing from the block list,
  and when fewer functions are matched to a file than the package has.
- **AC5.** Every move commit records: the full suite at the baseline count, the code comparison
  passing, `devtools::document()` clean, and the allowed list's new length.
- **AC6.** Every call left on the allowed list is named in `tasks.md` with why it stays, and none
  remains only because no move was tried. The start and end measurements (R3.5) are both recorded.
- **AC7.** `dev/map.md` is generated by `dev/map.R`, and each block's purpose is approved by the
  owner.
- **AC8.** `dev/e2e-solo-local.R` succeeds on the finished branch, and CI passes on the PR.
- **AC9.** The follow-up proposal issue is filed and the spec points at it.
- **AC10.** Every move commit is listed in `.git-blame-ignore-revs`.
- **AC11.** The file-order check (R4.7) is recorded in `tasks.md` before the first move, with what it
  found.
