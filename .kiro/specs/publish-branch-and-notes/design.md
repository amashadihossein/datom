# Design -- the publish-branch rule and reader notes

**Requirements**: `requirements.md`, approved by the owner on 2026-12-17 (decisions 1-28).

**Status**: draft. Design points D1-D3 decided with the owner on 2026-12-17, one at a time; the rest
of this document follows from the requirements and those three. Reviewed by Claude Code at
`91b8a41` (six points) and `393b524` (one point), decided on 2026-12-17 (`reviews.md`,
decisions 29-32 in the requirements).

**Probes this design rests on** (all in `research/`, run 2026-12-17 on git2r 0.36.2 / libgit2
1.9.2): `probe-checkout.R` (what `git2r::checkout()` does in each case the switch relies on, and
that rewriting a bare remote's HEAD makes a fresh clone check out the publish branch),
`probe-empty.R` (`git2r::is_empty()` against the name in HEAD), `probe-branch-names.R` (which
names `git2r::init()`, `git2r::branch_create()` and `git check-ref-format --branch` accept),
`probe-ansi.R` (what `cli::ansi_strip()` and `Cc` removal leave behind).

## 1. Read first

### What a user sees after this spec

- `datom_init_repo(path, project_name, store)` records `publish_branch: main` in
  `.datom/project.yaml` and creates the clone, and a folder remote, on `main` (or on the name
  passed). A fresh `datom_clone()` checks out that branch, even when the folder remote was made by
  hand on `master`.
- On any other branch, `datom_write()`, `datom_write_set()`, `datom_sync()` (ordinary repo),
  `datom_validate(fix = TRUE)`, `datom_repo_set_data_store()` and `datom_repo_attach_governance()`
  stop before changing anything, with `datom_not_publish_branch`, naming both branches and
  `datom_repo_switch(conn, "main")`.
- In a repo made before 0.3.0 (no `publish_branch`, or an unusable one) those commands stop on any
  branch with `datom_no_publish_branch`. Reads, `datom_pull()`, `datom_repo_commit()`,
  `datom_repo_push()`, `datom_repo_switch()` and the storage tools work everywhere.
- `datom_repo_switch(conn, branch, create = FALSE)` moves the clone to another branch.
- `datom_read()` prints the notes recorded for the data file it reads, as one
  `datom_version_note` message.

### Files and the calls into them

| File | Layer | Change |
|---|---|---|
| `R/utils-validate.R` | foundation | `.datom_is_branch_name()` (D2) |
| `R/utils-git.R` | git | `.datom_folder_remote_state()` decides "empty" by references (D1); `.datom_git_branch()`'s "no commits" check likewise, and its detached-HEAD stop reworded with a class (R2.6); new `.datom_point_bare_head()` |
| `R/publish-branch.R` (new) | write protocol | `.datom_check_publish_branch()` and the two refusals |
| `R/write-steps.R` | write protocol | `.datom_check_write_entry()` split (section 3) |
| `R/heal.R` | write protocol | the manifest-conflict resolver calls the format half only |
| `R/version-notes.R` (new) | documents | gather, clean and show notes |
| `R/read_write.R` | tables | `datom_read()` calls the notes |
| `R/validate.R` | inspect | `datom_validate(fix = TRUE)` calls the branch check first |
| `R/repo.R` | repo admin | init's argument, name check, branch, HEAD repoint; the order in the two repo commands |
| `R/repo-switch.R` (new) | repo admin | `datom_repo_switch()` |
| `DESCRIPTION` | -- | `git2r (>= 0.33.0)` |

Every new call goes to the same layer or one below, so `tests/testthat/layering/allowed-calls.txt`
stays empty. The three new files get lines in `tests/testthat/layering/blocks.txt`, and
`Rscript dev/map.R` regenerates `dev/map.md`.

### Invariants (must never break)

| ID | Invariant |
|---|---|
| I1 | A command refused by the branch check, the name check or the switch's refusals changes nothing: no clone file, commit, push, pull, merge, or storage object. Exception (decision 36): the two repo commands may first finish a pull's manifest-only merge (local commit only). |
| I2 | Nothing publishes from the clone to storage unless HEAD is on the recorded publish branch. |
| I3 | The writer floor check runs before the branch check, wherever both run. |
| I4 | `datom_pull()` (its manifest-conflict step included), the reads, `datom_repo_commit()`, `datom_repo_push()`, `datom_repo_switch()` and the two storage tools never run the branch check. |
| I5 | Note text is never interpolated into a cli or glue template, and never reaches the terminal with a `Cc` character or bidi control in it. |
| I6 | The note lines R prints are exactly the lines the shared reader cases record. |
| I7 | `datom_repo_switch()` writes no state of its own; which branch a clone is on is read from git each time. |
| I8 | A folder remote counts as empty exactly when it has no references, whatever its HEAD names. |
| I9 | `publish_branch` is never assumed: a missing or unusable value refuses, and is never read as `main`. |

### Correctness properties (each has a test)

| ID | Property |
|---|---|
| P1 | For each covered command and each refusal (other branch, no usable value, detached HEAD), the clone's files, its git refs, the remote's refs and storage are byte-identical before and after. Exception (decision 36): the two repo commands may first finish a pull's manifest-only merge, a local commit with no push and nothing in storage. |
| P2 | On the publish branch, the existing suite passes unchanged (apart from fixtures that now record it). |
| P3 | After `datom_init_repo(publish_branch = b)` on any folder remote, a fresh `datom_clone()` has HEAD on `b` with the init commit checked out, for `b` equal to and different from the machine's git default. |
| P4 | For any name, `.datom_is_branch_name()` agrees with `git check-ref-format --branch` on the probe's table, except `@` and `a//b`, where it is stricter (section 2). |
| P5 | `datom_read()`'s note message is a function of the `notes` values of the history entries with the read `data_sha` alone; R and the shared case agree line for line. |
| P6 | After `datom_repo_switch(conn, b)` succeeds, HEAD is on `b` and every file whose content was not committed on the old branch (modified, untracked or ignored) is still in the working tree, byte for byte; after a refusal, HEAD, refs and the working tree are unchanged. |
| P7 | `.datom_version_note_lines()` never errors, whatever `history` holds: tested over generated values (every `Cc` character, bidi controls, plain ASCII, empty and long strings, numbers, `NULL`, nested lists, named and unnamed lists). |

## 2. Branch names (D2, R1.2, decision 18)

`.datom_is_branch_name(x)` in `R/utils-validate.R`: `TRUE` when `x` is a single non-`NA` string
that git accepts as a branch name. It follows `git check-ref-format`'s rules for `refs/heads/<x>`:

- not empty, not `HEAD`, not `@`;
- no ASCII control character (U+0000-U+001F, U+007F), and none of space `~ ^ : ? * [ \`;
- none of `" < > |` (decision 34: Windows forbids them in file names, and libgit2 there
  refuses such a branch, though git elsewhere accepts them);
- no `..`, no `@{`, no `//`;
- no component (between `/`) that starts with `.` or ends with `.lock` or `.` (decision 35);
- does not start with `-` or `/`, does not end with `/` or `.`.

`git check-ref-format --branch` accepts `@` (it expands it to the current branch) and libgit2
accepts `a//b` (it normalises it); the helper refuses both. Stricter is safe: neither is a name
anyone means as a publish branch.

Used by `datom_init_repo()` (before anything is created), `datom_repo_switch()` (before anything
changes, for every `branch` argument), and `.datom_check_publish_branch()` (to decide whether a
recorded value is usable). Why a rule of datom's own: `git2r::init(branch = )` checks nothing (it
accepted every name in the probe, `""` included, and wrote a HEAD git can never resolve), and
`git2r::branch_create()`, the only call that validates, needs a repo with a commit.

## 3. The branch check and the shared write check (R2, R3, decisions 1, 10, 18, 20, 27, 28)

### 3.1 `.datom_check_publish_branch(conn)`, `R/publish-branch.R`

```r
.datom_check_publish_branch <- function(conn, call = rlang::caller_env()) {
  if (is.null(conn$path) || !nzchar(conn$path)) return(invisible(NULL))   # reader: R2.2
  recorded <- .datom_recorded_publish_branch(conn$path)                   # NULL when unusable
  if (is.null(recorded$branch)) .datom_stop_no_publish_branch(recorded$found, call)
  current <- .datom_git_branch(conn$path, call = call,                    # detached: R2.6
                               switch_to = recorded$branch)
  if (!identical(current, recorded$branch)) {
    .datom_stop_not_publish_branch(recorded$branch, current, call)
  }
  invisible(recorded$branch)
}
```

- **Order inside** (review note 2): `project.yaml` first, HEAD second, so a detached HEAD in a repo
  with no usable value gets `datom_no_publish_branch`, the more basic problem.
- **Reading the value**: `.datom_recorded_publish_branch()` reads `.datom/project.yaml` with
  `yaml::read_yaml()`. It runs only after `.datom_check_writer_floor()` (I3), which has already
  refused a file that will not parse or declares a newer format. That check returns quietly when
  the file **does not exist**, so the helper treats a missing file as "Found: nothing"
  (`datom_no_publish_branch`) before reading (review of `91b8a41`, point 5). A developer connection
  cannot be opened without the file, so this covers only a file removed after connecting. It
  returns `list(branch = <name or NULL>, found = <what was there>)`: `branch` is the value when
  `.datom_is_branch_name()` accepts it.
- **No connection field.** The value is read from the clone on every check, as the writer floor is
  (`test-conn.R`, "the connection does not carry the writer floor"), so a pull that changes it
  binds at once, and the connection's fields (a contract datomanager reads) do not grow.

### 3.2 The two refusals

Built with `cli::cli_abort()`. The branch names are values datom read from git or the file, passed
as `{.val {x}}`; datom's own text only.

`datom_not_publish_branch`:

```
datom writes to storage only from this project's publish branch.
x This clone is on "feature-x"; the publish branch is "main".
i Switch with `datom_repo_switch(conn, "main")`, then run the command again.
```

`datom_no_publish_branch` (evidence and installed version, as the format refusals give):

```
.datom/project.yaml records no usable publish branch, so datom will not write to storage.
x Found: nothing.                       (or: Found: "main branch", not a valid branch name.)
x Installed datom is 0.3.0.
i A project created before datom 0.3.0 records none.
i To keep writing this project, install the datom release it was made with.
i Or create a new project with this release and write the tables into it; version history is not
  carried over.
```

Both carry the branch names as condition fields (`publish_branch`, `current_branch`; `found`) so
tests and callers need not parse text.

**Naming the command refused (R2.3).** cli's error header names the `call` it is given; by default
that is the internal helper, as with today's floor refusal. So `.datom_check_publish_branch()` and
`.datom_check_write_entry()` take `call = rlang::caller_env()` and pass it to the stop.
Every covered command's first branch check is called straight from the command's own frame
(the door of `datom_write()`, `datom_write_set()` and `datom_sync()`, and the direct calls of
section 3.5), so the header reads "Error in `datom_write()`" and so on. A later check on the same
path (inside the repair, after a pull) passes its own frame; it only runs once the first has
passed.

### 3.3 The detached-HEAD stop (R2.6, decision 28)

`.datom_git_branch(path, call = rlang::caller_env(), switch_to = NULL)` keeps its logic. Its stop
becomes:

```
HEAD is detached: datom works on a branch.
i Switch to one with `datom_repo_switch(conn, "main")`.      (with switch_to = "main")
i Switch to one with `datom_repo_switch(conn, "<branch>")`.  (with switch_to = NULL)
```

with class `datom_detached_head`, raised with the `call` it is given (review of `91b8a41`, point 6),
so from the branch check the header names the covered command, and the advice names the publish
branch, which the check already knows. The text is datom's own; no git command. Its other callers
(`datom_pull()`, `datom_repo_commit()`, `datom_repo_push()`, `datom_sync()`'s branch read) get the
same advice; those that pass their own frame get their name in the header, the rest keep today's
header. The existing tests match "detached" and still pass.

Its "repository has no commits" check uses `git2r::is_empty()`, which depends on HEAD's name (D1).
It becomes "no references" like the folder-remote check (section 5.3; done in task 1).

**A branch with no commits yet** (decision 33; `research/probe-unborn-head.R`). After
`git checkout --orphan` (or HEAD edited by hand) the repo has references but HEAD names a branch
with none: `is_detached()` is `FALSE` and `repository_head()` is `NULL`, and today's stop says
"HEAD is detached". Both states, a repo with no references and a current branch with no commits,
get one stop: "The current branch has no commits yet." It has no `datom_detached_head` class and
no advice, since `datom_repo_switch()` refuses from it too (6.1 step 4) and state made with git
directly is not supported. It takes the same `call` as the detached stop. Tests build the state by
rewriting HEAD to an unborn name in a repo that has a commit.

### 3.4 Splitting `.datom_check_write_entry()` (decision 1, R3.1, R3.2)

```r
.datom_check_write_entry <- function(conn, artifact = NULL, call = rlang::caller_env()) {
  .datom_check_writer_floor(conn)
  .datom_check_publish_branch(conn, call = call)
  .datom_check_write_documents(conn, artifact)
}
```

`.datom_check_write_documents()` holds everything after the floor in today's function, unchanged:
the reader return, the governance location check, the manifest read and shape refusal, the
vocabulary checks, the per-artifact metadata checks. Its roxygen moves with it; the entry's
roxygen keeps the ordered list, with the branch check as step 2 and why (I3).

**The manifest-conflict resolver** (`.datom_resolve_manifest_conflict()`, run inside a pull)
replaces its one call with the two halves it needs:

```r
.datom_check_writer_floor(clone)
.datom_check_write_documents(clone, NULL)
```

inside its existing `tryCatch()`, so its refusal path is unchanged and the branch check is never
reached from a pull (I4). Its `clone` is the path-only list, as today.

**`.datom_pull_before_write()`** keeps calling `.datom_check_write_entry()` after a pull that moved
HEAD. It runs only inside write routes, so the branch check there repeats and passes.

### 3.5 Who calls the check directly (R3.3, R3.4, decisions 19, 20)

`datom_repo_set_data_store()` and `datom_repo_attach_governance()`:

```r
.datom_check_before_commit(conn, ".datom/project.yaml")   # as now: merge and uncommitted files
.datom_check_writer_floor(conn)                           # new: no pull
.datom_check_publish_branch(conn)                         # new
.datom_writer_floor_gate(conn)                            # as now: pulls, checks the floor again
```

`datom_validate(fix = TRUE)`: after its connection checks and before its first read-only check,

```r
if (isTRUE(fix)) {
  .datom_check_writer_floor(conn)
  .datom_check_publish_branch(conn)
}
```

The repair's own call through `.datom_sync_data_metadata()` -> `.datom_check_write_entry()` stays,
for its other caller, `datom_write(conn)`.

### 3.6 For #166 (R13.4)

The shared write check now serves the ordinary write commands and the repair alike. #166 makes a
write off the publish branch go to that branch's own store while the repair stays refused, so it
must tell the two apart there: either the repair calls `.datom_check_publish_branch()` itself
before entering the shared write path (as it already does with `fix = TRUE`, section 3.5), or the
shared check takes the route. Nothing is built for it now.

## 4. Covered commands, by route (R3.4)

| Command | Reaches the branch check through |
|---|---|
| `datom_write(conn, data, name)` and the name-only route | `.datom_check_write_entry()` at its door |
| `datom_write(conn)` (mirror) | the door, then `.datom_sync_data_metadata()` |
| `datom_write_set()` | `.datom_check_write_entry()`, after its read-only name and project gates |
| `datom_sync()`, ordinary repo | `.datom_check_write_entry(conn, own)`, before heal. The product route returns earlier and writes nothing |
| `datom_validate(fix = TRUE)` | the direct call (3.5), then the shared check inside the repair |
| `datom_repo_set_data_store()`, `datom_repo_attach_governance()` | the direct call (3.5) |

In every row the check comes before the first pull, heal step, hash and file write (R4.2). In
`datom_write_set()` and `datom_sync()` read-only argument checks come before it, as they come
before the floor today; they change nothing.

## 5. Init (R1, decisions 3, 24; D1, D2)

### 5.1 The argument and the name check

`datom_init_repo(..., publish_branch = "main")`. Right after `.datom_check_init_folder_free()`,
before the folder remote is examined:

```r
if (!.datom_is_branch_name(publish_branch)) .datom_stop_invalid_branch_name(publish_branch)
```

Class `datom_invalid_branch_name`, shared with the switch. `publish_branch` goes into the config
list beside `min_writer_version`. `.datom_project_schema` stays 1; the key-set tests in
`test-conn.R` gain the key (R6.2).

### 5.2 Both repos on the branch

- The clone: `git2r::init(path, branch = publish_branch)`.
- A folder remote init creates: `git2r::init(folder_remote$path, bare = TRUE, branch = publish_branch)`.
- A folder remote that already exists and is empty: `.datom_point_bare_head(path, publish_branch)`
  in `R/utils-git.R` writes `ref: refs/heads/<branch>\n` to `<path>/HEAD` with
  `writeBin(charToRaw(...))` (decision 24), just before the first push, where init now creates the
  bare repo. Probed: a clone of a `master`-HEAD bare repo with `main` pushed checks out nothing;
  after the rewrite it checks out `main` (`probe-checkout.R`, case 8).
- GitHub: nothing (repos are created with `auto_init = FALSE`, so the first branch pushed becomes
  the default).

### 5.3 "Empty" means no references (D1, I8)

`git2r::is_empty()` is libgit2's `git_repository_is_empty()`, which is `TRUE` only when HEAD names
git's default initial branch and that branch is unborn. A bare repo with no commits whose HEAD
names `main` on a machine whose default is `master` reports `FALSE` (`probe-empty.R`). So:

- `.datom_folder_remote_state()` classifies a bare repo as `empty_bare` when
  `length(git2r::references(repo)) == 0L`, else `bare_with_history`.
- `.datom_git_branch()`'s "no commits" check uses the same test on the clone.

What this fixes: a hand-made bare remote on a non-default branch is no longer refused as "already
has content" (a defect on `dev` today); and after init rewrites an empty remote's HEAD, a failed
push leaves a remote that `.datom_undo_folder_remote()` and a re-run of init still see as empty.

A test builds a bare remote whose HEAD names a branch other than git's default (set by rewriting
HEAD, so it holds on both CI branch names) and checks it is accepted, undone on a failed push, and
cloned onto the publish branch.

## 6. `datom_repo_switch()` (R14, decisions 11-17, 25), `R/repo-switch.R`

### 6.1 Steps

```r
datom_repo_switch <- function(conn, branch, create = FALSE) {
  # 1. developer connection with a clone; `branch` a single string; `create` TRUE/FALSE
  # 2. .datom_is_branch_name(branch), else datom_invalid_branch_name
  # 3. a merge in progress (MERGE_HEAD exists): stop, naming datom_pull(conn, finish_merge = TRUE)
  # 4. read HEAD itself: git2r::is_detached(), else repository_head()$name   (never .datom_git_branch());
  #    not detached and repository_head() NULL (a branch with no commits yet): stop, the same
  #    "no commits yet" stop as .datom_git_branch(), no way out (decision 33)
  # 5. local  <- branch is a local branch; remote <- "origin/<branch>" is a remote branch
  # 6. create && (local || remote): stop, datom_branch_exists        (wins over "already on it")
  # 7. !create && current == branch: one-line message, return conn
  # 8. !create && !local && !remote: stop, datom_branch_not_found, naming create = TRUE and datom_pull(conn)
  # 9. branch checked out in another worktree, seen from the common git dir (6.4):
  #    stop, datom_branch_in_worktree
  # 10. files at risk (6.3): stop, datom_switch_would_overwrite, naming them
  # 11. git2r::checkout(repo, branch, create = create)   (libgit2's own refusals: backstop only)
  # 12. cli_alert_success("On branch {.val {branch}}."); invisible(conn)
}
```

Every stop is before step 11, which is the only step that changes anything (I1, P6).

### 6.2 What git2r does, and what datom adds (from `probe-checkout.R`)

| Case | git2r | datom |
|---|---|---|
| Uncommitted edit that clashes; untracked file the target has | Refuses: "N conflict(s) prevents checkout", no names; nothing changed | Step 10 refuses first, naming the files (6.3); libgit2's refusal stays as a backstop and is not recognised by its text |
| Ignored file (for example under `input_files/`) that the target tracks | **Overwrites it with the branch's copy, no error** (`probe-design-review.R`, case 3) | Step 10 refuses first (review of `91b8a41`, point 3) |
| Edit that does not clash | Carried over | Nothing |
| Detached HEAD | Switches | Nothing; step 4 never calls `.datom_git_branch()` |
| Remote-only branch | `checkout()` creates the local branch and sets its upstream to `origin/<branch>` | Nothing; step 5 only decides "exists" |
| Branch checked out in another worktree | Refuses with its own message, from either side | Step 9 detects it first (6.4), so the stop has datom's own message and class; libgit2's refusal stays as a backstop |
| `create = TRUE`, name exists | Switches silently | Step 6 refuses first |
| Invalid name | Refused only by `branch_create()` | Step 2 refuses first |

**Correction to what was said in discussion on 2026-12-17**: the probe summary said "no need to
read `.git/worktrees`", because libgit2 refuses. Telling that refusal apart from other checkout
errors would mean matching its message; reading the worktrees' `HEAD` files is the documented
layout and gives datom its own message. Hence step 9.

### 6.3 Files at risk: one rule before the checkout (review of `91b8a41`, point 3)

**Rule**: the switch refuses if it would change or remove any file whose current content is not
committed on this branch. `.datom_switch_files_at_risk(repo, target_tree)` returns them:

| File in the working tree | At risk when |
|---|---|
| Tracked, with uncommitted changes (staged or not, deletions included) | the HEAD tree and the target tree differ at that path |
| Untracked | the target tree has that path, a parent of it as a file, or a path under it |
| Ignored | the target tree has that path, a parent of it as a file, or a path under it |

**Compared by prefix, both ways** (second review of the design, at `393b524`; owner, 2026-12-17).
An exact match misses a path that is a file on one branch and a folder on the other
(`research/probe-files-at-risk.R`):

- an ignored folder `input_files/` holding the user's `mine.csv`, and a target that tracks a
  **file** named `input_files`: libgit2 switches with no error and deletes the folder. The target
  has a parent of `input_files/mine.csv` as a file;
- an ignored file `out`, and a target that tracks `out/file.txt`: libgit2 refuses with its raw
  conflict message. The target has a path under `out`.

For each file `f` and each path `t` in the target tree, `f` is at risk when `t == f`,
`startsWith(f, paste0(t, "/"))` or `startsWith(t, paste0(f, "/"))`. The first row needs no prefix
form: a path that is a folder on the other branch is absent from its tree there, so the trees
already differ at it (`research/probe-tracked-prefix.R`).

**Case and speed** (review of task 6; decision 37). Untracked and ignored files are also compared
ignoring case, with the same prefix rules on lowercased paths; tracked files exactly. A wholly
untracked or ignored folder is expanded only when the target could touch a file in it (it has the
folder's path, ignoring case for these, as a file or a folder, or a parent of it as a file), and the
prefix tests are set lookups on parent folders (`.datom_path_parents()`), so a large ignored
`renv/library/` costs nothing: 3,000 tracked and 60,000 ignored files went from 20 s to 0.1 s
(`research/task6-review/`).

From `git2r::status(repo, staged = TRUE, unstaged = TRUE, untracked = TRUE, ignored = TRUE)`, the
HEAD tree, and the target commit's tree (the local branch, the remote branch, or for
`create = TRUE` HEAD's own commit, where nothing is at risk). An ignored or untracked folder is
reported as the folder; the files under it are listed with `fs::dir_ls(recurse = TRUE)` and each
checked. One message names every file at risk.

This replaces recognising libgit2's "conflict prevents checkout" message by its text, so the
residual risk of libgit2 rewording it (section 10) goes. Tests: one per row, the ignored row with a
file under `input_files/` that another branch tracks (AC23); an ignored `input_files/` folder where
the other branch tracks a file named `input_files` (AC24); an ignored file where the other branch
has a folder of that name; each refusal leaves the working tree byte-identical (P6).

### 6.4 Other worktrees, from either side (review of `91b8a41`, point 4)

A linked worktree's git dir is `<main>/.git/worktrees/<name>/`; it has no `worktrees/` folder and
holds a `commondir` file (for example `../..`) naming the common git dir. The main clone's git dir
is the common dir. `.datom_branches_in_other_worktrees(repo)`:

1. common dir: `repo$path` joined with the contents of `<repo$path>/commondir` if that file
   exists, else `repo$path`;
2. HEAD files: `<common>/HEAD` and every `<common>/worktrees/*/HEAD`, minus the clone's own git
   dir;
3. each that reads `ref: refs/heads/<x>` gives `<x>`; a detached HEAD (a bare commit id) names no
   branch and is skipped.

Tests from both sides: the main clone switching to a branch a linked worktree holds, and a linked
worktree switching to the branch the main clone is on. The worktrees are made with command-line
git (git2r has no worktree call), so those tests skip when `git` is not on the PATH.

### 6.5 Classes

`datom_invalid_branch_name`, `datom_branch_exists`, `datom_branch_not_found`,
`datom_branch_in_worktree`, `datom_switch_would_overwrite`, and `datom_merge_in_progress` for step
3. That last one is new rather than a reuse: the existing merge stops (`datom_merge_conflict`,
`datom_merge_other`) come from heal's merge check, which may finish a merge (it writes), and the
"other merge" one advises `git merge --abort`. Step 3 only looks for `MERGE_HEAD` and changes
nothing. Each test checks its class with `inherit = FALSE`.

## 7. Notes (R8-R11, decisions 6, 21, 22, 26), `R/version-notes.R`

### 7.1 Functions

- `.datom_version_note_lines(history, data_sha)`: the lines to show (character; empty when none).
  Pure: no I/O.
  1. entries: elements of `history` that are lists with `data_sha` identical to `data_sha`;
  2. for each, `notes` if it is a JSON array, which in R is `is.list(x) && is.null(names(x))`:
     datom reads JSON with `simplifyVector = FALSE`, so an array and an object both arrive as
     lists and only the names tell them apart (review of `91b8a41`, point 2). Each note kept if it
     is a JSON object (`is.list(note) && !is.null(names(note))`) whose `text` is a single non-`NA`
     string; anything else skipped (R8.4). Python's `isinstance(x, list)` / `isinstance(note,
     dict)` make the same split;
  3. clean each text (7.2); drop empties. A text already ends at its first U+0000 (decision 38):
     an R string cannot hold the character, and jsonlite ends the string at an escaped `\u0000`, so
     there is no code step for it in R; a test through `datom_read()` with the escape in the stored
     history is what holds it;
  4. cut to 500 code points: `if (nchar(x, type = "chars") > 500L) paste0(substr(x, 1L, 500L), " ... [truncated]")`;
  5. `unique()` on the printed lines, first kept;
  6. keep the first 10; if more, a last line `"  ... and N more"`.
- `.datom_clean_note_text(x)`:
  ```r
  x <- enc2utf8(x)
  x[!validUTF8(x)] <- ""   # decision 39: an unpaired surrogate escape can give such bytes,
                           # and the regex below would stop on them; empty is then skipped
  x <- gsub("[\\p{Cc}\u202A-\u202E\u2066-\u2069]", " ", x, perl = TRUE)
  x <- gsub(" +", " ", x)
  trimws(x, whitespace = " ")
  ```
  The bidi range is written with R's `\u` escapes, never PCRE's `\x{...}` (review of `91b8a41`,
  point 1). When the pattern and the text are both plain ASCII, R compiles the pattern byte by
  byte, and `\x{202A}` above 255 makes it fail to compile, so every plain-ASCII note would error.
  With `\u` the pattern string is UTF-8, so PCRE runs in UTF-8 mode whatever the text is. Verified
  on plain ASCII, ASCII with tab and newline, and non-ASCII text, under `LC_ALL=C.UTF-8` and
  `LC_ALL=C` (`research/probe-design-review.R`). In `R/` the escapes stay ASCII in the source.
  Tests: a plain-ASCII note, and P7's generated values. No `tryCatch()` around the notes step in
  `datom_read()` (owner, 2026-12-17): a bug in it fails the read loudly rather than hiding the
  notes, and P7 is what keeps that from shipping.
- `.datom_show_version_notes(name, version, lines)`: if `length(lines) == 0L`, nothing. Else one
  message condition built in base R:
  ```r
  text <- paste0(c(sprintf("Notes on %s, version %s:", name, substr(version, 1L, 8L)),
                   paste0("  - ", body), more), collapse = "\n")
  message(structure(class = c("datom_version_note", "message", "condition"),
                    list(message = paste0(text, "\n"), call = NULL, notes = body)))
  ```
  `body` is the note lines, `more` the optional last line. `notes = body` lets a caller read the
  lines without parsing. No cli or glue call ever sees `text` (I5).

### 7.2 Where `datom_read()` calls it

After `.datom_resolve_version()` and before `.datom_read_parquet()`, using the history already in
`metadata_list$history` and the resolved entry's `data_sha` and `version`:

```r
.datom_show_version_notes(name, resolved$version,
                          .datom_version_note_lines(metadata_list$history, resolved$data_sha))
```

`resolved$version` can be `NULL` on the current-version path when the current version cannot be
worked out from the history (`.datom_recorded_current_version()`); the header is then
`Notes on dm:`. A test covers it.

Before the data read, so a note still shows when the read then fails (a note may be what explains
the failure). One call per read, so one message.

### 7.3 Shared reader cases (R11)

Two `make_case()` calls in `dev/reader-cases/generate.R`, both edited cases:

- `notes-shown`: table `dm` written three times, the second a metadata-only change (same data
  file). The edit adds `notes` to entries: on the read version; on the older entry with the same
  `data_sha`; on the entry with a different `data_sha` (must not show); the same text twice; texts
  with `{`, `}`, an ANSI colour code, an OSC 8 hyperlink, U+009B, U+202E, a newline, a tab and a
  leading no-break space; a 600-code-point text; a text of exactly 500 code points beside a
  longer one with the same first 500; at least one note that is plain ASCII from start to end
  (review of `91b8a41`, point 1); enough notes to pass 10; a note with `\u0000` inside it, which
  shows only up to that point (decision 38). R cannot hold the character, so the edit writes the
  escape into the JSON text of the stored history after writing the rest.
- `notes-malformed`: `notes` as a string; as an object holding a note-shaped value, exactly
  `{"k": {"text": "a"}}` (review of `91b8a41`, point 2); a note written as an array (`["a"]`); a
  note without `text`; a `text` that is a number; a `text` of only control characters. Expect no
  notes.

`case.json` gains `expect.notes`: the message's lines, header first, as an array (absent when
none). `helper-reader-cases.R` captures the `datom_version_note` condition and compares
`strsplit(conditionMessage(m), "\n")` with it. The README gains a "Notes" section: the field, the
R class (a message) and the Python class (a warning, name chosen by datom-py#10, recorded here when
known), and the rule and steps of R9.3-R9.5, written out so datom-py can implement from the README
alone.

## 8. Tests and fixtures (R12)

- **`test_record_publish_branch(repo_dir)`** in `tests/testthat/helper-git.R`: reads the fixture
  repo's branch from `<repo>/.git/HEAD` (`ref: refs/heads/<x>`), which works before the first
  commit, and writes it into the fixture's `project.yaml` by read-modify-write. Fixtures that write
  `project.yaml` by hand and then write storage call it (decision 8); none hard-codes a name.
- **`local_no_publish_branch(fx)`**: removes the key from a fixture made by init, for the
  old-repo refusal tests.
- **Before/after snapshots** for I1/P1 reuse `snapshot_clone()`, `snapshot_remote()` and
  `snapshot_storage()` from `helper-interrupt.R`.
- **Tests per command**: one parameterised test over the six covered commands for each refusal
  (other branch, no usable value, detached HEAD), each comparing the three snapshots; one over the
  uncovered commands for "works on another branch and in an old repo".
- **Mocked-git tests**: tests that mock git around a folder that is not a git repo and now reach
  `.datom_check_publish_branch()` mock it to return the branch, in the same `local_mocked_bindings()`
  they already use.
- **Guard probes** (R12.12): each guard listed there removed alone, its own test file run, recorded
  in the commit message.

## 9. Documentation (R13)

- `NEWS.md`, under the development version, first items: the publish-branch rule (breaking), repos
  made before 0.3.0, `datom_repo_switch()`, `publish_branch =`, notes, `git2r (>= 0.33.0)`.
- Roxygen: a shared section "Which branch writes to storage" in `?datom_write`, pointed at from the
  other covered commands' help; `?datom_init_repo`; `?datom_read` ("Notes"); `?datom_repo_switch`;
  `?datom_storage_delete_prefix` and `?datom_storage_copy` (ignore git and the branch).
- `_pkgdown.yml`: `datom_repo_switch` beside `datom_repo_push`.
- `dev/datom_pathways.md`: the write-entry card gains the branch check and its order; the read card
  gains notes.
- `dev/notes/`: the `is_empty()` finding (git), the git2r checkout facts (git), the notes rule
  (documents).

## 10. What this design leaves open

| Failure mode | Why it stays | Who owns it |
|---|---|---|
| A `dev` build from before this rule reports 0.3.0, passes the floor and writes from any branch | Accepted: no users (requirements R6.3) | -- |
| datom 0.1.0 checks no floor and no branch | Nothing can be added to a released build | -- |
| Renaming the publish branch on GitHub (or deleting it) leaves every write refused; no datom command changes `publish_branch` | Out of scope; the way out is to rename it back. A command to change the recorded branch could come with #166 | #166 |
| A user commits datom's own files with plain git on another branch and merges them | datom files are written only by datom commands (conventions); such a merge is a hand edit, which the next write or the repair resets | -- |
| A conflicted `project.yaml` gets advice git refuses (`git checkout --` on an unmerged path) | Already on `dev`; listed in #143 | #143 |

## 11. Pathway impact

Yes: the write-entry card (branch check, its order) and the read card (notes). Recorded in
`dev/datom_pathways.md` in the task that ships each.
