# Requirements -- the publish-branch rule and reader notes

**Issues**: [#156](https://github.com/amashadihossein/datom/issues/156) (only the publish branch
writes to storage: its body and its comment of 2026-12-14; its first comment, the lanes direction, is
[#166](https://github.com/amashadihossein/datom/issues/166) and out of scope) and
[#165](https://github.com/amashadihossein/datom/issues/165) (`datom_read()` shows a note recorded on
a version's history entry).

**Branch**: `spec/publish-branch-and-notes`, cut from `dev` at `1b2d89b` on 2026-12-14. One PR into
`dev`. Ships in 0.3.0.

**Tier**: 3. It decides which branch may write to storage, and it adds a field to `project.yaml`
that writers must obey. Spec-driven workflow, a stop after every chunk.

**Status**: **approved by the owner on 2026-12-17.** Decisions 1-19 taken with the owner on
2026-12-14, one point at a time. Reviewed by Claude Code at `d8ecf83`, `7d9f30d` and `18f93ff`;
decisions 20-28 from those reviews taken on 2026-12-17 (`reviews.md`). Nothing open.
**Amended** on 2026-12-17 by decisions 29-32, from the two reviews of the design (`91b8a41`,
`393b524`; owner), on 2026-12-18 by decision 33, from the review of task 1 (owner), and on
2026-12-19 by decision 34, from CI, by decisions 35-36 and AC25's wording, from the review of
task 5 and the purity audit, by decision 37, from the review of task 6, by decision 38, from
the review of task 7, and by decision 39, from the review of tasks 8 and 9 (owner).


**Test baseline**: 7685 expectations, 0 failed, 0 skipped (`dev` at `1b2d89b`, recorded by the
modular-cleanup spec).

**Source**: a brief from the owner, worked out with Claude Code
(`claudecode_office/inbox-kiro/2026-12-14-publish-branch-and-notes/prompt.md`). Its suggestions were
taken as suggestions; decision 1 departs from it.

## Goal

datom has no users yet. Its real use starts with dpackr, the product layer, and two pieces of datom
work must come first because they are cheap now and costly or impossible later:

1. **The publish-branch rule (#156).** Git has branches; storage has one current version per table
   or set. Today a write on a feature branch replaces the shared store's current version, a branch
   that is behind can roll back other tables' rows in the stored manifest, and a deleted branch
   leaves stored versions no commit on the main line explains. So each repo records its **publish
   branch**, and every command that publishes from the clone to storage runs only on it. A repo that
   never recorded one is refused, not migrated, so recording has to start before real projects
   exist.
2. **Reader notes (#165).** A later feature (GDPR support, #164) may change the stored bytes behind
   a version without changing its version id. `datom_read()` learns now to show a note recorded on
   the version's history entry. Readers have no version floor, so a reader only ever shows notes if
   it already knows how, and readers installed from 0.3.0 may stay in use for years.

The refusal needs a way onto the publish branch, and datom never tells a user to run git, so a new
command, `datom_repo_switch()`, moves the clone to another branch (R14).

The publish branch is a name, never a default datom assumes: `"main"` is only the default value of
init's argument. After init, only the recorded name counts.

## Requirements

### R1. Init records the publish branch

1. `datom_init_repo()` gains `publish_branch`, default `"main"`, and writes it into
   `.datom/project.yaml` as `publish_branch:`, beside `min_writer_version`.
2. The name is checked before init creates anything, beside the existing "folder already
   initialised" check (`.datom_check_init_folder_free()`): it must be a single string that is a
   valid git branch name. A refusal leaves nothing behind.
3. Init creates the clone on that branch (`git2r::init(path, branch = )`), whatever git's own
   default-branch setting is on the machine.
4. A bare folder remote that init creates (`create_repo = TRUE`) is created on that branch too.
5. **A bare folder remote made beforehand** (decision 3). When init pushes to an existing, empty
   folder remote, it first points that remote's HEAD at the publish branch, as GitHub does for the
   first branch pushed to an empty repo. git2r has no call for this, so datom writes the remote's
   `HEAD` file itself: the bytes `ref: refs/heads/<publish_branch>` and a plain `\n`, written as
   raw bytes (`writeBin()`), never through a text connection that would write `\r\n` on Windows
   (decision 24). It does this only to a remote that `.datom_init_folder_remote()` has already found
   empty and bare, so nothing can be lost.
6. For GitHub nothing extra is needed: the first branch pushed to an empty repo becomes its
   default.
7. A fresh `datom_clone()` of the remote checks out the publish branch, for a folder remote init
   created, for one made beforehand whose HEAD named another branch, and for any name passed to
   `publish_branch`.
8. Re-running init in a folder that already has `.datom/project.yaml` stays refused as today
   (`datom_init_folder_taken`), so a re-run with a different value cannot change the recorded one.

### R2. The branch check

1. **One helper** decides it, so #166 has one place to change. It reads `publish_branch` from the
   clone's `.datom/project.yaml` and compares it with the current branch (`.datom_git_branch()`,
   which already refuses a detached HEAD and a repo with no commits; kept).
2. A connection with no clone (`conn$path` absent, a reader-role connection) passes quietly, as the
   shared write check does today, so the clearer "needs the developer role" error still comes
   later.
3. **Two refusals, with different fixes** (decision 10):

   | Situation | Condition class | The message says |
   |---|---|---|
   | The repo records a publish branch, and the clone is on another | `datom_not_publish_branch` | the command refused, the recorded publish branch, the current branch, that storage is written only from the publish branch, and the way there: `datom_repo_switch(conn, "<publish branch>")` (R14) |
   | The repo records no usable `publish_branch`: `.datom/project.yaml` or the key is missing, or its value is empty, not a single string, or not a valid branch name (decisions 18, 30) | `datom_no_publish_branch` | the command refused; that `.datom/project.yaml` records no usable publish branch, and what it found there (nothing, or the value quoted); the installed datom version; that a repo created before datom 0.3.0 has none; the ways out (R5.3) |

4. Neither message tells the user to hand-edit `project.yaml`, and neither names a git command
   (decision 11): the way onto the publish branch is a datom command, `datom_repo_switch()`.
5. The `datom_no_publish_branch` message infers that the repo was made by an older datom, so it names
   its evidence and the installed version, as the format-check refusals do.
6. **The detached-HEAD stop names the datom command** (decision 27). `.datom_git_branch()` refuses a
   detached HEAD with "Check out a branch with `git checkout <branch>`". The branch check calls it,
   so every covered command meets that stop on a detached HEAD. Its advice becomes
   `datom_repo_switch(conn, "<branch>")`, which allows a detached HEAD (R14.6), and it gains a
   condition class, `datom_detached_head`, as the two new refusals have (decision 28). Reached from
   the branch check, its header names the covered command, as the two new refusals do, and its
   advice names the recorded publish branch, e.g. `datom_repo_switch(conn, "main")` (decision 31).
   Its existing tests (in `test-utils-git.R` and `test-repo.R`) match "detached" and keep
   passing; one test checks the class, the new advice and that no `git` command is named.
   **A branch with no commits yet is not a detached HEAD** (decision 33). git2r reports such a
   HEAD (`git checkout --orphan`, or HEAD edited by hand) as not detached and with no
   `repository_head()`, and today's stop calls it "detached". It stops instead saying the current
   branch has no commits yet, with no `datom_detached_head` class and no advice: `datom_repo_switch()`
   refuses from that state too, and state made with git directly is not supported.
   `datom_repo_set_data_store()` and `datom_repo_attach_governance()` may stop earlier there, at
   their uncommitted-files check (`datom_unfinished_work`: against a branch with no commits every
   tracked file looks uncommitted), with nothing changed; its way out leads to the stop above
   (amended 2026-12-19, review of task 5).

### R3. Where the check runs

1. **Inside the shared write check** (decision 1). The check every write command already passes
   (`.datom_check_write_entry()`, which today runs the writer floor, the governance location check,
   and the format and vocabulary checks) gains the branch check. It is split into two functions: the
   branch check, plus a function holding everything it checks today.
   **Order** (decision 20): the writer floor first, then the branch check, then the rest. The floor
   check is what refuses a `project.yaml` that will not parse or declares a newer format, so the
   branch check never reads such a file; and a repo whose floor is above this build may use a later
   scheme, where "upgrade datom" is the right advice, not "switch branches".
2. **The pull's manifest-conflict step calls only the format part.** When a pull meets a merge
   conflict in `.datom/manifest.json`, `.datom_resolve_manifest_conflict()` rebuilds the manifest and
   runs the format checks on it. That runs inside `datom_pull()`, which must work on any branch and
   in an old repo, so it calls the second function, not the branch check.
3. **The two repo commands that write storage without recording a version**,
   `datom_repo_set_data_store()` and `datom_repo_attach_governance()`, call the branch check
   directly. It cannot go inside `.datom_writer_floor_gate()`, which pulls and which
   `datom_repo_commit()` and `datom_repo_push()` share. **Order** in both (decision 20):
   1. the existing merge and uncommitted-changes check (`.datom_check_before_commit()`), which reads
      git only. It stays first because, with `project.yaml` itself conflicted, any read of that
      file would fail on the conflict markers with a parser error instead of the merge message;
   2. the writer floor, without a pull (`.datom_check_writer_floor()`);
   3. the branch check;
   4. `.datom_writer_floor_gate()` as now: it pulls, then checks the floor again, so a floor a
      teammate raised still binds.

   Steps 1-3 change nothing.
4. **Covered**, so refused off the publish branch and in a repo with no recorded branch:
   - `datom_write()`, on every route (with data, the name-only metadata route, and the no-argument
     mirror);
   - `datom_write_set()`;
   - `datom_sync()` on an ordinary repo;
   - `datom_validate(fix = TRUE)` (the repair, through `.datom_sync_data_metadata()`). With
     `fix = TRUE` it also calls the branch check directly at its start, before its read-only
     checks, so a refusal comes first rather than after a report (decision 19);
   - `datom_repo_set_data_store()`;
   - `datom_repo_attach_governance()`.
5. **Not covered**, so they work on any branch and in an old repo:
   - every read (`datom_read()`, `datom_get_set()`, `datom_fetch_member()`, `datom_history()`,
     `datom_list()` and the rest), and `datom_validate()` without `fix`;
   - `datom_pull()`, including its manifest-conflict step (R3.2);
   - `datom_repo_commit()`, `datom_repo_push()` and `datom_repo_switch()` (git only);
   - `datom_sync()` on a product repo, which hands back an edited set and writes nothing;
   - `datom_storage_delete_prefix()` and `datom_storage_copy()` (decision 2). They work from storage
     addresses, often with no clone, and give the same result from any branch. Their help pages say
     they ignore git and the branch.
   - `datom_init_repo()`, which creates the clone on the publish branch (R1), and `datom_clone()`,
     `datom_get_conn()`, `datom_repo_delete()`.
6. A future command that publishes from the clone to storage gets the check by passing the shared
   write check, or by calling the helper directly if it does not. `datom_release()` (#154), when it
   exists, is covered.

### R4. A refusal changes nothing

1. A covered command refused by the branch check leaves no change anywhere: no clone file, no
   commit, no push, no pull, nothing in storage. **One exception** (decision 36):
   `datom_repo_set_data_store()` and `datom_repo_attach_governance()` start with the merge check,
   which finishes a pull's merge when only `.datom/manifest.json` conflicts, as `datom_pull()` does
   on any branch. So when such a merge is in progress, they may make that local merge commit before
   refusing: no push, nothing in storage.
2. So the check runs before every pull, heal, the first hash and the first local file write, in
   every covered command, always after the writer floor check (R3.1, R3.3). Where a read-only merge
   check already comes first (the two repo commands, R3.3), it stays first.
3. The same command on the publish branch behaves exactly as before.

### R5. Repos made before this rule

1. A repo whose `project.yaml` has no `publish_branch` refuses every covered command, on every
   branch, with `datom_no_publish_branch`. It is not migrated, and a missing key is never read as
   `"main"` (the owner's own repos are on `master`).
2. Reads, `datom_pull()`, `datom_repo_commit()` and `datom_repo_push()` keep working on it.
3. The message and `NEWS.md` give the ways out: to keep writing an old project, install the earlier
   datom release; or create a new project with this release and write the tables into it (version
   history is not carried over).

### R6. Format number and writer floor

1. `project.yaml`'s own format number (`.datom_project_schema`) stays at 1 (decision 5). The
   minimum writer version already stops every older writer from writing to a repo this release
   creates, so raising the number would block nothing more, and would stop an older datom from even
   opening a developer connection to read.
2. The two tests that pin `project.yaml`'s key set (in `test-conn.R`, "project.yaml's key set is
   pinned to its declared format" and its product-repo twin) add `publish_branch` to the expected
   set, with the number unchanged.
3. The writer floor needs no change: it is already 0.3.0, written by init and raised by writes. A
   `dev` build from before this rule also reports 0.3.0 and passes it; with no users, accepted.
4. **The key survives every rewrite of `project.yaml`** (decision 23). Besides init, two paths
   rewrite the file: the writer floor raise (`.datom_write_floor_local()`) and
   `datom_repo_set_data_store()`. Both edit the parsed file in place today; one test each pins that
   `publish_branch` is still there afterwards, so a later rebuild of either cannot drop it and lock
   the repo.

### R7. git2r minimum version

1. `DESCRIPTION` lists `git2r (>= 0.33.0)` under Suggests (decision 4): the oldest release on which
   `init(branch = )` has been seen to work (probed for #156 on 0.33 and 0.36; git2r's NEWS says the
   argument arrived in 0.29.0).
2. datom's own check that git2r is available names the minimum version when it refuses.

### R8. Notes: the field and which ones a read shows (#165)

1. A `version_history.json` entry may carry `notes`: an array of objects, each with a `text` string.
   Other keys in a note are ignored, so a later feature can add a date or kind without changing
   readers.
2. Notes belong to a data file, not to one entry. `datom_read()` shows the notes of **every** history
   entry whose `data_sha` equals the one being read. Several versions can share a data file (a
   metadata-only change records a new version on the same file), and a writer adding such a version
   does not copy notes onto it.
3. It applies to the current version and to `version =`, after `.datom_resolve_version()`, where the
   history is already loaded. A table member fetched from a set (`datom_fetch_member()`) is read
   through `datom_read()`, and `.datom_read_parquet()` has no other caller, so every table read is
   covered. `datom_get_set()` reads no member data, so it shows no notes.
4. **Reads limp.** A malformed `notes` value (not an array, a note that is not an object, a note
   whose `text` is missing or not a single string, a text that is not valid UTF-8 once read
   (decision 39), a text empty after cleaning) is skipped, never an error and never a warning.

### R9. Notes: how they are shown

1. **One message per read**, a message condition with its own class, `datom_version_note`, built in
   base R, so callers can silence it (`suppressMessages()`) or catch it by class. No message when
   there are no notes.
2. **The text is data, never a template.** It is never passed through cli or glue formatting, so
   `{` and `}` print as themselves.
3. **Cleaning: one rule, the same in every reader** (decisions 6, 21 and 38). First, a text ends at
   its first U+0000 (decision 38): R strings cannot hold that character, and jsonlite ends the
   string there when it reads an escaped `\u0000`, so the rest of the text is not shown. Python
   does the same with `s.split("\x00", 1)[0]` before the rest of the rule. Then every control character
   becomes a space: Unicode category `Cc` (which includes newline, tab, ESC and the C1 range
   U+0080-U+009F), matched in R with `perl = TRUE`, and the bidi controls U+202A-U+202E and
   U+2066-U+2069. Then runs of spaces collapse to one and both ends are trimmed, where "space" means
   U+0020 only, in both steps (decision 26): a no-break space or any other Unicode space is kept as
   it is. R: `gsub(" +", " ", x)` and `trimws(x, whitespace = " ")`; Python: `re.sub(" +", " ", s)`
   and `s.strip(" ")` (not `\s` or a bare `strip()`, which are Unicode-aware in Python). Python
   reproduces the first step with `unicodedata.category(c) == "Cc"` and the same bidi list. There is no separate ANSI step:
   `cli::ansi_strip()` has no Python twin and leaves U+009B in place (probed 2026-12-17). Once ESC
   and U+009B are gone nothing can act on the terminal; what remains of an escape sequence (for
   example `[31m`) shows as harmless text. This differs from #165's wording "ANSI escapes removed":
   the escape character is removed, the rest of the sequence stays as text.
4. **What is shown** (decision 22), exactly, so the shared cases can pin it:

   ```
   Notes on dm, version 3f2a9c1e:
     - Rows for 2 people erased on 2027-03-01 under request 123.
     - <a second note, cut at 500 characters> ... [truncated]
     ... and 3 more
   ```

   The header names the table as the caller passed it and the first 8 characters of the version
   read, as datom's other messages do, so a loop over set members says which member each note
   belongs to. It is "Notes" even for one note. Neither part of the header comes from note text.
   Each note is on its own line after `  - `, so a note cannot print a line that looks like datom's
   own output. The markers are plain ASCII: ` ... [truncated]` after a cut note, and
   `  ... and N more` after the tenth.
5. **Steps, in this order** (decisions 21, 38): end each text at its first U+0000, then clean (R9.3); skip a text empty after cleaning; cut each
   to 500 code points (R `nchar(type = "chars")`, Python `len()`); remove duplicates, keeping the
   first; show at most 10. Duplicates are removed after cutting, so two notes that would print the
   same show once; the 10 counts notes left after duplicates are removed. Two notes are duplicates
   when their printed lines are equal, the ` ... [truncated]` marker included (decision 26): a note
   of exactly 500 code points and a longer one with the same first 500 both show.
6. **Order**: the order in which the entries, and the notes within each entry, appear in
   `version_history.json`.
7. **Caps** (decision 6): 500 code points per note, 10 notes per read. These are a display choice,
   not a standard, and not a limit on what can be stored: the full text stays in
   `version_history.json`. 500 characters is about five terminal lines, room for what happened and
   where to look; 10 notes keeps a table with many versions on one data file from flooding every read.

### R10. Notes: writes untouched

1. Nothing in datom writes `notes`.
2. A write keeps `notes` on older history entries. The existing test "an unplaceable field on a
   version-history entry survives a later write (AC34)" in `test-forward-compat.R` names `notes` too.
3. The write-side vocabulary check does not inspect history entries, so a note written later by
   another tool is neither refused nor dropped by this release.

### R11. Shared reader cases for notes (decision 9)

1. Two new cases under `tests/testthat/fixtures/reader-cases/`, so datom-py can prove it shows the
   same notes after the same cleaning as R:
   - one where the read shows notes: a note on another entry with the same data file, the same text
     on two entries, a note on an entry with a different data file (not shown), and text holding
     `{`, `}`, an ANSI colour code, a terminal hyperlink, U+009B, a bidi control, a newline and a
     tab, a no-break space at one end of a note, plus enough to exercise both caps, duplicates
     that differ only after character 500, and a note of exactly 500 code points beside a longer
     one with the same first 500, and a note with an escaped U+0000 inside it (decision 38);
   - one with malformed `notes` values that the read skips.
2. Both are "edited" cases: written by datom, then `notes` added to `version_history.json`, with the
   edit recorded in `case.json`.
3. The cases README gains an `expect.notes` field (the exact lines of R9.4 a reader shows, header
   included, in order; absent or empty when none) and a "Notes" entry of its own, not under
   "Warnings": in R a note is a message (`datom_version_note`), in Python a warning of its own
   class. The entry states the cleaning rule and steps of R9.3 and R9.5.
4. A committed case is never edited, so the cleaning and caps (R9) are final before the cases are
   generated.

### R12. Tests

1. Each covered command (R3.4) has a test that it refuses off the publish branch with
   `datom_not_publish_branch`, with nothing changed (R4.1): clone files, commits, the remote and
   storage compared before and after.
2. Each covered command has a test that it refuses in a repo with no recorded branch, on any branch,
   with `datom_no_publish_branch`, and that reads, `datom_pull()`, `datom_repo_commit()` and
   `datom_repo_push()` still work there.
3. `datom_pull()` with a conflict only in `.datom/manifest.json` still finishes on a non-publish
   branch and in a repo with no recorded branch (R3.2).
4. A repo recording a publish branch other than `main` is honoured: writes go through on it and are
   refused on `main`.
5. Init: the recorded value, the clone's branch, a created folder remote's branch, a refused invalid
   name with nothing created, and a fresh clone that checks out the publish branch from a bare remote
   made beforehand whose HEAD named a different branch. The test sets that difference itself, so it
   holds whatever the machine's git default is, and it runs on the Windows CI leg (R1.5's bytes).
6. **Order of the checks** (R3.1, R3.3): on another branch, a repo whose writer floor is above this
   build is refused by the floor, not the branch check; in the two repo commands, a conflicted
   `project.yaml` gets the merge message, not a parser error.
7. `publish_branch` survives the writer floor raise and `datom_repo_set_data_store()` (R6.4).
8. **Test fixtures that write `project.yaml` by hand** (decision 8). Those that go on to write
   storage record the branch their git repo is actually on, through one test helper that reads it
   from the repo (building on `test_head_branch()`, and handling a repo with no commits yet). None
   hard-codes a branch name: one CI leg pins git's default branch to `main` (the guard for #106) and
   the others use `master`. Fixtures that only connect or read stay as they are.
9. Tests that mock git around a folder that is not a git repo get the branch lookup mocked where
   they now reach it.
10. Notes: the eight tests listed in #165, plus the header line, the caps, the cleaning rule, the
    order of the steps (R9.5) and the condition class.
11. `datom_repo_switch()`: each case of R14.2, R14.4 and R14.6, each refusal leaving the clone
    unchanged; a change that does not clash carried over; after switching to the publish branch
    with it, a write that was refused goes through.
12. **Guard probes.** Each guard's test is watched going red when that guard alone is removed, with a
    control, and recorded in the commit message: the branch check in the shared write check; each
    direct call in the two repo commands and in `datom_validate(fix = TRUE)`; the floor-first order
    (R12.6); the two refusal cases separately; the conflict step's skip of the branch check; the
    init name check; the HEAD repoint (R1.5); each cleaning step and each cap; each refusal of
    `datom_repo_switch()`.
13. The layering test passes with the allowed wrong-way calls still empty. If the new code needs a
    line there, stop and raise it.

### R13. Documentation

1. `NEWS.md` under 0.3.0, the breaking change first: writes run only on the recorded publish branch;
   repos made before this release refuse writes, with the ways out; `datom_init_repo(publish_branch
   = )`; the new `datom_repo_switch()`; `git2r (>= 0.33.0)`; `datom_read()` shows notes as
   `datom_version_note`. Each line points at help, never at `dev/` or `.kiro/`.
2. Help: `?datom_init_repo` (the argument, what init does with folder remotes); a short paragraph on
   the publish branch in the help of each covered command, or one shared section they point at;
   `?datom_read` (notes, the class, how to silence them, the caps); `?datom_storage_delete_prefix`
   and `?datom_storage_copy` (they ignore git and the branch); `?datom_repo_switch` (what it does,
   what it refuses, that it neither fetches nor pulls), added to the pkgdown reference index.
3. `dev/datom_pathways.md`: the write-entry card gains the branch check; the read card gains notes.
4. A spec note for #166 (design): the shared write check covers both the ordinary write commands and
   the repair, which #166 must treat differently (writes go to a branch's own store, the repair stays
   refused), so #166 splits them there.

### R14. `datom_repo_switch()`: moving the clone to another branch (decisions 11-17, 25)

The publish-branch refusal needs a way onto the publish branch, and datom never tells a user to run
git. So datom gains a command that moves the clone to another branch. It adds no policy about who
branches or when: that belongs to the layer above (dpackr).

1. **The command**: `datom_repo_switch(conn, branch, create = FALSE)`, named to match
   `datom_repo_commit()` and `datom_repo_push()` (decision 11). It needs a developer connection (a
   clone); it returns `conn` invisibly. A connection does not record the branch, so the same `conn`
   keeps working after the switch.
2. **Any branch** (decision 12): an existing local branch; a branch the clone already knows on the
   remote (R14.4); or, with `create = TRUE`, a new branch from the current commit. `create` exists
   so that a typo in a name is refused rather than made into a branch.
3. **Uncommitted changes** (decisions 13, 29): changes that do not clash with the other branch come
   along, as in git. The switch refuses, naming the files, with nothing changed, if it would change
   or remove any file whose current content is not committed on this branch: a tracked file with
   uncommitted changes where the two branches differ, or an untracked **or ignored** file where the
   other branch has that path, a parent of it as a file, or a path under it (decision 32: a path
   can be a file on one branch and a folder on the other). The ignored case is stricter than git,
   which overwrites ignored files silently. Untracked and ignored files are also compared ignoring
   case (decision 37); tracked files exactly; datom ignores `input_files/`, where users keep source data, so a branch tracking a
   file there would replace the user's copy. datom's own files left uncommitted by a write that
   stopped before its commit need nothing special: off the publish branch nothing can publish
   them, and on it the next write resets or stops on them as it does today.
4. **A branch known only on the remote** (decision 14): when the clone has `origin/<branch>` but no
   local branch, the switch creates the local branch from it and sets it to track it. No fetch, so
   the switch works offline and with no PAT. A branch pushed since the last clone or pull is not
   found; the refusal says `datom_pull(conn)` brings it in.
5. **No pull** (decision 15). The switch only moves the clone. Every write pulls before its own
   work, and reads go to storage. The help page names `datom_pull(conn)` for anyone who wants the
   newest commits.
6. **What it refuses and what it lets through** (decision 16), every refusal before anything
   changes:

   | Situation | Behaviour |
   |---|---|
   | A merge in progress | Refuse, naming `datom_pull(conn, finish_merge = TRUE)`, as datom's other merge stops do |
   | The branch exists nowhere and `create` is not set | Refuse, saying `create = TRUE` makes it and `datom_pull(conn)` finds a branch pushed recently |
   | `create = TRUE` and the branch already exists, including the current branch (this row wins over "already on that branch", decision 25) | Refuse, so a new branch never turns out to be an old one |
   | Not a valid branch name | Refuse |
   | Already on that branch | Do nothing, with a one-line message |
   | Detached HEAD | Allowed: switching is the way out, and every other datom command refuses a detached HEAD |
   | The current branch has no commits yet (an unborn HEAD, made only with git directly, e.g. `git checkout --orphan`) | Refuse at once, before anything changes, saying the current branch has no commits yet; no way out offered (decision 33) |
   | The branch is checked out in another worktree | Refuse, with datom's own message |
   | A file whose content is not committed on this branch (modified, untracked or ignored) would be changed or removed | Refuse, naming the files (R14.3) |

7. **It records nothing** (decision 17). It writes no branch or lane state of its own: which branch
   a clone is on is read from git each time, as the rest of datom works out its state from git and
   storage. #166 may add to the switch (for example saying which store writes go to on the new
   branch); nothing is built for that now.
8. It works on any branch and in a repo with no recorded `publish_branch` (it is git only, R3.5).
9. **The design waits on a probe of git2r's checkout** (decision 25), as #156 probed
   `init(branch = )` before relying on it: whether a refused checkout names the clashing files or
   only counts them (if it only counts, datom works out the list: uncommitted or untracked paths
   that differ between the two branches' trees, including untracked files the target would
   create); whether libgit2 refuses a branch checked out in another worktree, or switches anyway
   (git2r has no worktree call, so datom may read `.git/worktrees/*/HEAD` itself); and whether a
   non-clashing change survives the checkout.

## Out of scope

- **#166, private lanes** (a write off the publish branch goes to that branch's own store). The
  refusal sits in one helper so #166 can replace it.
- **#98 and #157** (how `metadata_sha` is computed).
- **#154 release labels.** When `datom_release()` exists it calls the same check (R3.6).
- **Writing notes.** #165 only reads them.
- **Notes on set versions** (`datom_get_set()`) and in `datom_history()`. #165 covers table reads.
- **datom-py showing notes.** Yes, but as its own datom-py issue and PR, after this merges (decision
  7): [datom-py#10](https://github.com/amashadihossein/datom-py/issues/10). The shared cases (R11)
  are its contract.
- **`datom_storage_copy()` overwrites whatever is at its destination**, with no check. Pointed at a
  live store by mistake, it replaces that store's documents. Not a branch question, so not here; no
  issue filed (owner, 2026-12-14).
- **Messages that already name git** are reworded under #143, not here, with one exception: the
  detached-HEAD stop (R2.6), because this spec sends every covered command through it and ships the
  datom command that replaces its advice. #143's table lists that row, which this spec then closes.

## Decisions (owner, 2026-12-14)

| # | Decision | Why |
|---|---|---|
| 1 | The branch check goes **inside** the shared write check, which splits in two; the pull's manifest-conflict step calls only the format part. The brief suggested a call beside it in each command. | The code already moves checks into the one door every write passes, so the next write command cannot forget it (the governance location check moved there for that reason). It also needs no skip setting. |
| 2 | `datom_storage_delete_prefix()` and `datom_storage_copy()` are not covered. | They work from storage addresses, often with no clone, and give the same result from any branch. A refusal would block teardown and migration while protecting nothing. |
| 3 | Bare folder remotes made beforehand: init points an empty remote's HEAD at the publish branch (option a). | Without it a later clone silently checks out nothing. The remote is empty, so nothing is lost; the alternatives push 97 edits here and the same edit onto every user's script. |
| 4 | `git2r (>= 0.33.0)` in Suggests. | The oldest release seen working with `init(branch = )`. |
| 5 | `project.yaml`'s format number stays 1. | The writer floor already blocks older writers; a bump would only block older readers. |
| 6 | Notes: newlines and tabs become spaces, one line per note, 500 characters per note, at most 10 notes per read. | A note cannot fake datom's output or flood a read; the numbers are a display choice. |
| 7 | datom-py shows notes too, through its own issue, filed once these requirements are pushed. | Its readers have no floor either. Its table read already loads the history. |
| 8 | Fixtures that write `project.yaml` by hand and then write storage record their repo's actual branch, through one helper. | Hard-coding a name fails on one of the two CI branch names (#106). |
| 9 | Two shared reader cases for notes, in this spec. | They pin the two readers to the same cleaning. R is the reference and the cases live here. |
| 10 | Two refusal classes: `datom_not_publish_branch` and `datom_no_publish_branch`. | Different fixes; #166 later changes only the first. |
| 11 | A new export moves the clone to another branch, `datom_repo_switch()`, and the "on another branch" refusal names it. (Was open point A; the owner proposed the command, the name matches `datom_repo_commit()` / `datom_repo_push()`.) | datom never tells a user to run git, and switching branches was the one fix with no datom command. |
| 12 | It switches to any branch, and creates one only with `create = TRUE`. | Policy on branching belongs to the layer above (dpackr); `create` only catches typos. |
| 13 | Uncommitted changes are handled as git handles them. | Least code; nothing is lost, and datom's own leftover files are already handled by the next write. |
| 14 | A branch known only on the remote is taken from what the clone already has; no fetch. | Works offline and with no PAT; `datom_pull()` brings in newer branches. |
| 15 | No pull after switching. | Every write pulls first and reads go to storage; a pull would bring merge stops into a switch. |
| 16 | The refusals of R14.6. | Each refusal happens before anything changes; a detached HEAD is allowed because switching is the way out. |
| 17 | The switch records nothing; nothing is built for #166 now. | State comes from git each time; #166 decides what, if anything, the switch adds. |
| 18 | A recorded `publish_branch` that is not a usable name is refused like a missing one, with the same class; the message says "no usable publish branch" and quotes what it found. (Was open point B.) | A third class would offer no better fix, and the ways out work for a hand-edited repo too. One message true for both cases, no special branch for a typo. |
| 19 | `datom_validate(fix = TRUE)` checks the branch before its read-only checks. (Was open point C.) | Every refusal check runs before the first step; `datom_validate(conn)` without `fix` still reports on any branch. |

From the review of `d8ecf83` (owner, 2026-12-17; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 20 | The writer floor check runs before the branch check everywhere. In the two repo commands the existing merge check stays first, then the floor without a pull, then the branch, then the floor gate as now (R3.1, R3.3, R4.2). | The floor check is what refuses an unreadable or newer-format `project.yaml`, and a repo needing a newer datom should hear "upgrade", not "switch branches". The merge check stays first because a read of a conflicted `project.yaml` would fail with a parser error instead of the merge message. |
| 21 | Note cleaning is one rule: every `Cc` character and bidi control becomes a space, spaces collapse, ends trimmed; no ANSI step. Steps: clean, skip empty, cut to 500 code points, remove duplicates, show at most 10 (R9.3, R9.5). | Reproducible exactly in Python; `cli::ansi_strip()` has no twin and misses U+009B. Leftover escape text is harmless once ESC and U+009B are gone. |
| 22 | The note message's header names the table and the 8-character version: `Notes on dm, version 3f2a9c1e:`, notes under it after `  - ` (R9.4). | A loop over set members says which member a note belongs to; the shared cases pin exact lines. |
| 23 | A test per rewrite of `project.yaml` checks `publish_branch` survives (R6.4). | A rebuild of either rewrite would silently lock the repo. |
| 24 | The remote's HEAD file is written as raw bytes with `\n` (R1.5). | A text connection writes `\r\n` on Windows; CI has a Windows leg. |
| 25 | `create = TRUE` with an existing name, the current branch included, refuses (R14.6); the switch's design waits on a git2r checkout probe (R14.9). | A new branch must never turn out to be an old one; the switch relies on checkout behaviour nobody has observed yet. |

From the review of `7d9f30d` (owner, 2026-12-17; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 26 | Note cleaning collapses and trims U+0020 only, with the calls named for both languages; duplicates compare printed lines, truncation marker included; the shared case pins both (R9.3, R9.5, R11.1). | The obvious R and Python calls differ on no-break and other Unicode spaces, so the two readers would print different lines. |
| 27 | The detached-HEAD stop's advice names `datom_repo_switch(conn, "<branch>")` instead of `git checkout <branch>` (R2.6). Found while checking the review's point 4 against #143. | The branch check routes every covered command through that stop, and the datom command that replaces its advice ships in the same release. |

From the third look, at `18f93ff` and `4e97092` (owner, 2026-12-17; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 28 | The detached-HEAD stop gains the class `datom_detached_head` (R2.6, AC22). | Every covered command can now reach it and its message is changing anyway; tests check the class instead of matching a word. |

From the review of the design at `91b8a41` (owner, 2026-12-17; `reviews.md`). The review's other
points (the notes pattern, JSON arrays, the worktree check) change the design only.

| # | Decision | Why |
|---|---|---|
| 29 | The switch refuses if it would change or remove any file whose content is not committed on this branch, ignored files included, checked before the checkout (R14.3, R14.6). Amends decision 13 ("as git handles them") for ignored files. | libgit2, like git, overwrites an ignored file the target tracks, silently; datom ignores `input_files/`, where users keep source data. One rule checked first also removes the need to recognise libgit2's message by its text. |
| 30 | A missing `.datom/project.yaml` counts as no usable publish branch (R2.3). | The floor check returns quietly on a missing file, so the branch check would otherwise hit a raw file error. |
| 31 | Reached from the branch check, the detached-HEAD stop names the covered command in its header and the publish branch in its advice (R2.6). | It already knows both; the two new refusals do the same. |

From the second review of the design, at `393b524` (owner, 2026-12-17; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 32 | The switch's check compares paths by prefix both ways: an untracked or ignored file is at risk when the other branch has that path, a parent of it as a file, or a path under it (R14.3, AC24). | An exact match misses a folder replaced by a file: libgit2 deletes an ignored `input_files/` folder with no error when the other branch tracks a file named `input_files`. The guard is against a mistake, not a workflow, and the case is unlikely, but the check is cheap and makes "switching never silently destroys an uncommitted file" fully true. |

From the review of task 1, at `8aa2f08` (owner, 2026-12-18 local; handoff
`2026-12-19-owner-decision-direct-git`; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 33 | **A general principle: state made by using git directly is not supported. datom refuses cleanly, before changing anything, so nothing is lost, and it does not offer a way out.** This case: a branch with no commits yet (an unborn HEAD, from `git checkout --orphan` or editing HEAD by hand; no datom command makes it). Every command that reads the branch stops saying the current branch has no commits yet, not "detached", with no `datom_detached_head` class and no advice to switch (R2.6; the two repo commands may stop earlier, at their uncommitted-files check, with nothing changed, amended 2026-12-19); `datom_repo_switch()` refuses from it at once (R14.6, AC25). | Owner: "users shouldn't be directly working with git. Of course if someone does I don't want that to corrupt a project irreversibly, but don't want to support folks using git directly." Recorded once so later cases of the same kind need no decision each. Supporting this one would need an empty HEAD tree in the switch's check and a no-commit path for `create = TRUE`, for a state git itself handles. |

Also settled in the same discussion: under #166, the repair, `datom_repo_set_data_store()`,
`datom_repo_attach_governance()` and releases stay publish-branch only, so their refusal is
permanent; only `datom_write()`, `datom_write_set()` and `datom_sync()` change.

From the Windows CI leg of task 5's commit (owner, 2026-12-19):

| # | Decision | Why |
|---|---|---|
| 34 | The branch-name rule (R1.2, used by init, the switch and the branch check) also refuses `"`, `<`, `>` and `|`, which git on Linux and macOS accepts. Windows' reserved device names (`CON`, `NUL`, ...) are not checked. | libgit2 on Windows refuses such a branch (init failed at its first commit for `a"b` on CI), because a branch is stored as a file and Windows forbids those characters in file names. A publish branch is shared by everyone on a project, so it must work on every machine. |

From the review of task 5 and the purity audit after it (owner, 2026-12-19; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 35 | The branch-name rule also refuses a `/`-separated part that ends in `.`, such as `v1./x` (git refuses only a trailing `.` on the whole name). | Same reason as decision 34: a publish branch must work on every machine, and Windows strips trailing dots from file and folder names, so such a branch may not round-trip there. |
| 36 | The two repo commands may finish a pull's manifest-only merge before refusing (R4.1's exception, P1): a local commit, no push, nothing in storage. Recorded and pinned by a test; no code change. | It is the commit `datom_pull()` makes on any branch, local only. Making the refusal fully pure would mean splitting the merge check and reopening decision 20's order, for a case that only completes a pull. |

From the review of task 6 (owner, 2026-12-19; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 37 | For untracked and ignored files, the switch's check also compares paths ignoring case: such a file is at risk when its lowercased path, or the prefix rules on lowercased paths, hit a target path; the folder pruning uses the same. Tracked files keep the exact comparison (R14.3). | macOS and Windows disks ignore case by default, so a target's `input_files/mine.csv` would land on the user's ignored `input_files/Mine.csv`, which libgit2 overwrites silently. On a case-sensitive disk it can only add a refusal for a case-only clash. |

From the review of task 7 (owner, 2026-12-19; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 38 | A note's text ends at its first U+0000; the shared case `notes-shown` holds one such note, and an R test through `datom_read()` pins it (R9.3, R9.5, R11.1). | R cannot hold the character, and jsonlite ends the string at an escaped `\u0000`; Python keeps it, and the rule as first written made it a space, so the two readers printed different lines. Only Python can follow the other. A test through the read catches a later jsonlite that keeps or replaces the character. Rejected: leaving NUL outside the rule, which would let the readers differ on one control character. |

From the review of tasks 8 and 9 (owner, 2026-12-19; `reviews.md`):

| # | Decision | Why |
|---|---|---|
| 39 | A note text holding an unpaired UTF-16 surrogate escape is outside the shared rule. R skips a text that is not valid UTF-8 once read (which covers an unpaired low surrogate); the cases README says Python skips a text holding any code point in U+D800-U+DFFF. No shared case (R8.4). | JSON leaves an unpaired surrogate undefined (RFC 8259, 8.2), and jsonlite decodes them inconsistently: a lone low one gives bytes that are not UTF-8, which made `datom_read()` fail, while a lone high one before `\u0041` becomes U+10041 and loses the `A`. R cannot mirror that for Python, so only the low half could be pinned. Python's rule also keeps it from failing when it writes the warning to a strict UTF-8 stream. |

## Open with the owner

None. Points A, B and C, raised with the first draft, are settled as decisions 11, 18 and 19.

## Acceptance criteria

| ID | Criterion | From |
|---|---|---|
| AC1 | `datom_init_repo()` records `publish_branch` (default `main`, any valid name accepted), refuses an invalid name with nothing created, and creates the clone and a created folder remote on it | R1.1-R1.4 |
| AC2 | After init on a bare folder remote made beforehand whose HEAD named another branch, a fresh `datom_clone()` checks out the publish branch | R1.5, R1.7 |
| AC3 | Each covered command refuses on another branch with `datom_not_publish_branch`, naming both branches, with nothing changed in the clone, the remote or storage; `datom_validate(fix = TRUE)` refuses before printing any report | R2.3, R3.4, R4 |
| AC4 | Each covered command refuses in a repo with no usable `publish_branch` (missing, or an unusable value), on any branch, with `datom_no_publish_branch`, naming what it found, the installed version and the ways out; `datom_validate(fix = TRUE)` refuses before printing any report | R2.3, R2.5, R3.4, R5 |
| AC5 | Reads, `datom_pull()` (including a manifest-only conflict), `datom_repo_commit()`, `datom_repo_push()` and the two storage tools work on any branch and in a repo with no `publish_branch` | R3.2, R3.5, R5.2 |
| AC6 | A repo recording a publish branch other than `main` writes on it and refuses on `main` | R2.1 |
| AC7 | The same commands on the publish branch behave as before: the existing suite passes | R4.3 |
| AC8 | `project.yaml`'s format number is 1 and its pinned key set includes `publish_branch`; `DESCRIPTION` has `git2r (>= 0.33.0)` | R6, R7 |
| AC9 | `datom_read()` shows, as one `datom_version_note` message, the cleaned notes of every history entry with the read version's `data_sha`, once each, for the current version and `version =`; nothing otherwise | R8.1-R8.3, R9.1, R9.5 |
| AC10 | A malformed `notes` value never fails or warns on a read | R8.4 |
| AC11 | Note text holding `{`, `}`, ANSI escapes, U+009B, bidi controls, newlines and tabs prints literally on one line, with every control character turned into a space; the message has the header of R9.4; the steps run in R9.5's order; the 500-code-point and 10-note caps apply | R9.2-R9.5, R9.7 |
| AC12 | A later write keeps `notes` on older history entries | R10 |
| AC13 | The two reader cases pass in R, and the cases README documents `expect.notes`, the cleaning rule and a "Notes" entry with the R and Python classes | R11 |
| AC14 | Each guard in R12.12 is recorded going red when it alone is removed, with a control | R12.12 |
| AC15 | The layering test passes with no allowed wrong-way call | R12.13 |
| AC16 | `NEWS.md`, the help pages and `dev/datom_pathways.md` say what R13 lists, with no citation of `dev/` or `.kiro/` in shipped docs | R13 |
| AC17 | `datom_repo_switch()` moves the clone to an existing local branch, to a branch the clone knows only on the remote (tracking it), and to a new branch with `create = TRUE`, with no fetch or pull; a change that does not clash comes along | R14.1-R14.5 |
| AC18 | Each refusal in R14.6 leaves the clone unchanged; already on the branch does nothing; a detached HEAD can switch | R14.6 |
| AC19 | After `datom_repo_switch(conn, "<publish branch>")`, a write that was refused with `datom_not_publish_branch` goes through with the same `conn` | R2.3, R14.1 |
| AC20 | On another branch, a repo whose writer floor is above this build is refused by the floor; in the two repo commands a conflicted `project.yaml` gets the merge message | R3.1, R3.3, R12.6 |
| AC21 | `publish_branch` is still in `project.yaml` after a writer floor raise and after `datom_repo_set_data_store()` | R6.4 |
| AC22 | On a detached HEAD, a covered command stops with `datom_detached_head`, its header naming the command and its advice `datom_repo_switch(conn, "<publish branch>")`, and no git command | R2.6 |
| AC23 | `datom_repo_switch()` refuses, naming the file and changing nothing, when the other branch tracks a file that is ignored here (for example under `input_files/`) | R14.3 |
| AC24 | `datom_repo_switch()` refuses, naming the files and changing nothing, when an ignored folder here (for example `input_files/`) is a tracked file on the other branch, and when an ignored file here is a folder there | R14.3 |
| AC25 | On a branch with no commits yet, while other branches have commits, a covered command stops saying the current branch has no commits yet, without the `datom_detached_head` class or advice to switch, with nothing changed; `datom_repo_set_data_store()` and `datom_repo_attach_governance()` may stop earlier, at their uncommitted-files check, also with nothing changed; `datom_repo_switch()` refuses with the no-commits stop | R2.6, R14.6 |
