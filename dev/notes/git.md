# Engineering notes: git block

The git block: git2r behaviour, commits, identity, remotes.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-git.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **git2r resolves an identity itself whenever a signature argument is NULL**: `git2r::commit()` (`author`, `committer`) and `git2r::merge()` (`merger`) then call `git2r::default_signature()`, which reads every config level and errors (`config value 'user.name' was not found`) when either half is missing -- on CI and fresh boxes. **`git2r::merge()` asks for a signature even when already up to date**, so every pull needs one, not just merges that create a commit. datom passes an explicit signature from `.datom_git_signature()` to every commit and merge, and uses the same one for the version-history `author`. **Never write `user.name` / `user.email` into a repo's config to make this work**: the old advice here ("always call `git2r::config(repo, user.name = ...)` after init") froze a placeholder into every repo datom set up, and a repo's own config overrides the user's global identity, so setting one later changed nothing (#131).

- **The git identity is resolved at commit time, not at setup** (#131): `.datom_git_signature()` returns git's own identity when it is complete; otherwise it builds a signature by hand, taking each half from the repo's config, then the global config (empty counts as missing), and the placeholder `datom` / `datom@noreply` for a half still missing. The hand-built shape (`git_signature` holding a `git_time` with `offset` in minutes) is git2r's S3 shape and is pinned by tests, so a git2r change breaks loudly. Gap: half an identity that only `~/.config/git/config` or an `includeIf` supplies is not seen by the per-half fallback, because `git2r::config()` lists only the repo and global levels.

- **git2r::merge()**: Expects a string (branch name), not a branch object. Use `upstream_ref$name`.

- **`.datom_git_commit()` is idempotent**: Returns HEAD SHA (instead of erroring) when staged files are unchanged. This is by design — enables safe re-runs after partial failures in the local → git → S3 pipeline.

- **datom writes no git identity into any repo it sets up** (#131): `datom_init_repo()`, `datom_clone()` and the gov clone (`.datom_gov_clone_init()`) call `.datom_git_ensure_local_config()`, which sets only `http.followRedirects`. When a commit or merge falls back to the placeholder, `.datom_git_signature()` tells the user once per R session (`.datom_notify_identity_fallback()`), offering only the global fix as a git2r command, via the flag `.datom_session$git_identity_notice_shown`, which is datom's only session state (a one-shot flag, not a cache). The note comes at the first commit or pull that falls back, not at setup. A test that expects the note calls `local_identity_notice_state(shown = FALSE)`; `tests/testthat/setup.R` pre-marks the flag as shown so every other test stays quiet on a host with no global identity (CI has none, so every datom commit there falls back).

- **Existing repos lose datom's placeholder at their next commit or pull** (#131): `.datom_git_drop_placeholder_identity()` runs first inside `.datom_git_signature()`. It reads only the repo's own config level and removes each key whose value is exactly datom's placeholder for that key (`user.name == "datom"`, `user.email == "datom@noreply"`), independently, so `datom <me@lab.org>` loses the name and keeps the email. It says so in one line, separate from the once-per-session note. A real identity saved in a repo, and every other key, is left alone. `git2r::config(repo, key = NULL)` deletes a key and errors if it is absent, so only keys just read are passed.

- **A writer connection checks the identity read-only** (#144): `datom_get_conn()` calls `.datom_git_signature(repo, cleanup = FALSE)` for a developer connection and drops the result, so the once-per-session note comes before the first commit (which otherwise carries the placeholder for good). It must not clean up: "get" changes no config. So read-only mode counts a repo-local placeholder value as missing and skips `git2r::default_signature()`, which would return the placeholder as a real identity and leave the check silent on exactly the old repos it exists for. Any error in the check is swallowed; a connection never fails on it. Readers are not checked. The tests use a real `datom_init_repo()` on a local store and bare remote; most older `test-conn.R` fixtures are not git repos, so the swallowed error is what keeps them green.

- **Gap: the gov clone is never cleaned of the placeholder.** Cleanup runs only where datom commits or pulls, and datom makes no commits in the gov clone, so a placeholder older datom saved there stays. Owned by datomanager, which takes over gov commits; it should resolve its signature through `.datom_git_signature()` (or the same rule) rather than write an identity.

- **A placeholder that cannot be removed warns on every commit, merge and version-history author.** The failure is a `cli::cli_warn()` and the commit goes on, but nothing remembers it, so a read-only repo config repeats the warning each call, and under `options(warn = 2)` it becomes an error that aborts the commit. The identity note was made a message to avoid exactly that. Left as is deliberately; making it a message or once-per-repo should be a decision, not drift.

- **`http.followRedirects` is set on every repo, for a reason no longer reproduced.** The comment says git2r's fetch errors when the key is absent, but fetch from a local bare repo works without it on libgit2 1.9.2. Kept unchanged; revisit under [#143](https://github.com/amashadihossein/datom/issues/143) (where datom uses git2r versus command-line git).

- **libgit2 lists config keys lower-cased**: `git2r::config(repo)$local` returns `http.followredirects` even though it was set as `http.followRedirects`, so `.datom_git_ensure_local_config()` reads `http.followredirects` for its "already set" check (`user.name` / `user.email`, which `.datom_git_drop_placeholder_identity()` reads, are lower-case already). Any code or test that reads a config key back must use the lower-case name.

### What git2r stages, and what a commit-shaped test actually proves

Landed 2026-09-18 with `datom_repo_commit()` / `datom_repo_push()` (datom-sets Task 12). Every
claim here was settled by **running git2r**, because each of them reads plausibly either way.

**Staging.** `.datom_git_commit()` has one staging call with two spellings, and they are not
interchangeable:

| Call | `.gitignore` | deletions | Use for |
|---|---|---|---|
| `git2r::add(repo, files)` -- default | **respected** | **staged** | everything, including `files = "."` |
| `git2r::add(repo, files, force = TRUE)` -- what `staged_deletions = TRUE` sets | **ignored -- gitignored files ARE staged** | staged | staging a path git would refuse |

- **`files = "."` is a legal add-all through the ordinary helper.** `fs::file_exists(".")` is
  `TRUE`, so it passes the existence pre-check, and default flags give exactly "what `git add .`
  would stage". No separate staging code is needed for an add-all wrapper.
- **`staged_deletions = TRUE` is the trap.** It exists to skip the existence check, which is what
  an author reaches for to make deletions work -- and it silently starts staging gitignored files.
  It is also unnecessary, since default flags already stage deletions.
- **An explicitly named gitignored path is dropped in SILENCE.** `git2r::add(repo, "ignored.txt")`
  raises no error and stages nothing. `.datom_git_commit()` cannot notice, because it only objects
  when **nothing at all** is staged and datom's own files always are -- so the commit succeeds
  carrying everything except the file the caller asked for. Any feature that takes a caller-supplied
  file list has to check for this itself; `datom_write_set(include_paths =)` does, in
  `.datom_check_include_paths()` (`R/set.R`).
- **There is no check-ignore verb in git2r.** The only route is
  `git2r::status(repo, staged = FALSE, unstaged = FALSE, untracked = FALSE, ignored = TRUE)`, and
  two properties of its answer decide how to use it. It reports an ignored **directory** with a
  trailing slash (`cache/`) and does **not** recurse into it, even with
  `all_untracked = TRUE` -- so match a caller's path as a **prefix** against a slash-stripped list,
  or every file inside an ignored directory passes the check. And a **tracked** file is never
  reported as ignored, which is correct rather than a gap: git stages it regardless of the rules, so
  it really does reach the commit. `.datom_git_ignored()` (`R/set.R`) wraps both facts.
- **`.datom_git_commit()` returning HEAD's SHA on an empty staging is a SUCCESS value, not a
  sentinel.** A wrapper that must report "nothing to do" cannot get that from the return value; the
  cheap way is to capture HEAD before and compare after, which is what `datom_repo_commit()` does.

**`git2r::status()` reports an untracked DIRECTORY, not its contents.** A new `dp/notes.txt` in an
otherwise-untracked `dp/` shows up as `dp/`. Assert the directory, or add the file to a directory
git already tracks. This also reaches `datom_status()`, which passes git's answer through.

**Asserting on a commit's real tree.** A test that mocks `.datom_git_commit()` and inspects the
`files` argument it captured proves the wrapper passed a list, **not** that the commit contains that
list -- so it stays green through an add-all refactor, which is exactly the regression the
machine-commit isolation guarantee exists to catch. Read the real tree instead:

```r
entries <- git2r::ls_tree(repo = repo, tree = git2r::tree(commit))
paths   <- paste0(entries$path, entries$name)   # `path` carries a trailing slash
blob    <- git2r::lookup(repo, entries$sha[paths == "R/foo.R"])
git2r::content(blob)                            # the bytes the commit holds
```

- **Assert content, not presence, for a tracked file.** The path is in the tree either way if the
  file was committed earlier; the claim worth making is that the tree still holds the *old* bytes.
- **Assert the working tree separately.** A write that "helpfully" committed or reset the edit are
  two different defects, and only the second leaves the tree clean.

**`fs::path_rel()` with a relative first argument resolves it against the working directory**, so
`fs::path_rel("dp/build.R", "/tmp/repo")` returns `"../../private/tmp/dp/build.R"`. Anything handed
to `.datom_commit_and_publish()` must be an **absolute** path, since that function relativises what
it is given against `conn$path`. The failure is loud (`.datom_git_commit()` aborts "files do not
exist"), so this costs minutes rather than correctness -- but repo-relative input has to be
absolutised first.

### Reading a file as one commit left it, and why tree indexing lies

Landed 2026-09-19 with `commit_sha` on the stored version history (datom-sets Task 15). Both facts
below were settled by running git2r 0.36.2, because the wrong one looks right.

- **`git2r::revparse_single(repo, "<sha>:<path>")` is the whole mechanism.** It resolves git's own
  `commit:path` syntax straight to the blob, and raises `Requested object could not be found` when
  the path is absent at that commit. `git2r::content(blob)` then gives the text, split by lines.
- **`tree(commit)["dir/file"]` returns an empty `list()` for a path that is not there** -- no error,
  no NULL, and `length()` 0. So the obvious "index the tree, `tryCatch` the failure" shape cannot
  tell absence from success. It also does not accept a slash-separated path at all: for a nested
  file the index has to be applied one level at a time (`tree(cmt)["dm"]["metadata.json"]`).
- **`git2r::commits(repo, path = )` filters to the commits that touched that path**, newest-first,
  and `reverse = TRUE` gives oldest-first. That is enough to answer "which commit first produced
  this version" with no extra bookkeeping: hash the document as each commit left it, and the first
  match wins. A commit that did not touch the document is not in the list, which is what makes a
  code-only commit correctly nobody's producer.
- **`ls_tree()` + `lookup()` also works and costs more** -- it walks the whole tree per commit. It
  is the right tool when you want the tree's contents (see the commit-shaped-test note above), and
  the wrong one when you know the path.


### Branches: what git2r does, and what datom checks itself

Found writing the publish-branch rule and `datom_repo_switch()` (#156, spec
`publish-branch-and-notes`; probes in its `research/`).

- **`git2r::is_empty()` depends on HEAD's name.** It is libgit2's `git_repository_is_empty()`,
  `TRUE` only when HEAD names git's default initial branch and that branch has no commits. A bare
  repo with no commits whose HEAD names `main`, on a machine whose default is `master`, reports
  `FALSE`. datom decides "empty" by references instead: `.datom_git_has_no_refs()`
  (`length(git2r::references(repo)) == 0L`), in the folder-remote check and in
  `.datom_git_branch()`'s "no commits" check.
- **`git2r::init(branch = )` checks nothing.** It accepted every name tried, `""` included, and
  wrote a HEAD git can never resolve. `git2r::branch_create()` is the only call that validates, and
  it needs a commit. So datom has its own rule, `.datom_is_branch_name()`, stricter than git: it
  also refuses `" < > |` and a `/` part ending in `.`, which libgit2 on Windows cannot hold.
- **A bare repo's HEAD decides what a fresh clone checks out.** Init points an empty folder remote's
  HEAD at the publish branch by writing the file's bytes (`.datom_point_bare_head()`), so a later
  `datom_clone()` lands on it rather than on the machine's default.
- **A branch with no commits yet is not detached.** After `git checkout --orphan`,
  `git2r::is_detached()` is `FALSE` and `git2r::repository_head()` is `NULL`. Test both before
  reading a branch name.
- **`git2r::checkout()` overwrites an ignored file the target branch tracks, with no error.** It
  refuses a clashing uncommitted edit with "N conflict(s) prevents checkout", naming no files;
  with `create = TRUE` on a name that exists it switches silently; from a remote-only branch it
  creates a local one tracking it; it refuses a branch checked out in another worktree.
  `datom_repo_switch()` checks each of these first, so the stop names the files or the worktree,
  and libgit2's refusals stay as a backstop that datom never matches by text.
- **On a case-insensitive disk, git records a new file under the case of a folder that already
  exists.** On macOS, adding `Input_Files/a.csv` when `input_files/` exists records
  `input_files/a.csv`. A test of a case-only clash must use a folder no fixture creates, and assert
  the case git recorded.
