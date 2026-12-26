# datom Engineering Notes: index

Implementation gotchas and pitfalls, split by kind so a session loads only the notes for what it
is editing (modular-cleanup task 5). This index loads whenever an `.R` file is open, so a session
always sees that a note exists even when its file is not loaded. A citation of the form
`dev/engineering-notes.md`, "<heading>" means the note listed here under that heading.

| File | Holds | Loaded when |
|---|---|---|
| `dev/notes/rules.md` | Rules for any R code in datom: R and package traps that apply whatever file you edit. | any `.R` file |
| `dev/notes/testing.md` | Writing tests, probes and dev scripts: how a test can pass while checking nothing, and how to probe a guard. | a file under `tests/testthat/` |
| `dev/notes/docs.md` | Vignettes, pkgdown and the documentation build. | a vignette, `_pkgdown.yml` or `NEWS.md` |
| `dev/notes/identity.md` | Version identity: how table versions (cv1) and set versions (sv1) are hashed. Read before touching the hashing code. | `hashable.R`, `hashable-set.R` or `utils-sha.R` |
| `dev/notes/storage.md` | The storage block: S3 and local backends, credentials, store objects, storage keys. | one of the block's `R/` files |
| `dev/notes/git.md` | The git block: git2r behaviour, commits, identity, remotes. | one of the block's `R/` files |
| `dev/notes/documents.md` | The documents block: metadata.json, version history, the manifest, forward compatibility, the connection object's fields. | one of the block's `R/` files |
| `dev/notes/governance.md` | The governance block: ref.json, governance.json, projects, and what moved to datomanager. | one of the block's `R/` files |
| `dev/notes/write-protocol.md` | The write protocol block: heal, pull and push, and the steps every write shares; interrupted commands. | one of the block's `R/` files |
| `dev/notes/connection.md` | The connection block: opening a connection, the developer and reader paths, the data location. | one of the block's `R/` files |
| `dev/notes/lineage.md` | The lineage block: parents and source lineage. | one of the block's `R/` files |
| `dev/notes/sync.md` | The sync block: datom_sync() and datom_pull(). | one of the block's `R/` files |
| `dev/notes/inspect.md` | The inspect block: validate, query, summary. | one of the block's `R/` files |
| `dev/notes/repo-admin.md` | The repo admin block: datom_init_repo(), datom_clone() and the datom_repo_* commands. | one of the block's `R/` files |
| `dev/conventions-background.md` | The reasons behind rules in `.github/copilot-instructions.md` | on demand |
| `dev/schema-evolution.md` | Rules for changing what datom's files hold | a request about the shape of datom's files (Kiro), or by hand |
| `dev/releasing.md` | Release and CRAN steps | on demand |

New notes go in the file for what they are about, with a line here.

**Do not pin a branch head in this file.** It went stale three times in four commits on
`spec/datom-cv1-identity` for a structural reason: the commit that records the head changes
the head it just recorded. Read it from `git log --oneline -1`, and find the last code-bearing
commit with `git log --oneline -1 -- R/ man/ tests/ vignettes/`.

## Every note, by file

### `dev/notes/rules.md`

- R toolchain is available here
- return() inside a tryCatch handler returns from the HANDLER, not the enclosing function -- and the code after the tryCatch still runs
- R/ is sourced ALPHABETICALLY, so a namespace-level constant may not be built from values defined in a file that sorts later
- A cli::cli_alert_warning() is a MESSAGE, not a condition of class warning; also relevant to `dev/notes/testing.md`
- cli pluralization
- cli dot-literals
- Text datom did not write goes into a cli message as data, never pasted into its text
- glue + cli markup incompatibility
- NA-safe optional-string guards
- Interpolating two values into one {.code ...} span splits it
- Validate SHA-like inputs before splicing into a storage key; also relevant to `dev/notes/storage.md`
- A compatibility check must sit OUTSIDE any handler that softens read errors; also relevant to `dev/notes/documents.md`
- {.datom_supported_schema} is cli markup, not a value
- In a session without a UTF-8 locale, R rewrites good text on the way out, and reads unmarked bytes as something else
- Non-ASCII characters in R source and vignettes; also relevant to `dev/notes/docs.md`
- The ASCII-only rule for R/ is currently aspirational, not enforced -- 22 pre-existing non-ASCII characters live in 7 files
- In roxygen, a paragraph after the last @param belongs to that @param
- Two ways a condition's class silently disappears on its way to a handler
- A declared-but-unpopulated field has to be spelled list(x = NULL), not a conditional assign; also relevant to `dev/notes/documents.md`
- l[["missing"]] on a list is a subscript ERROR, not NULL
- A closure leaks a connection only once the connection has been FORCED; also relevant to the sets block (which has no notes file)
- "Not there" and "could not look" are different answers, and a tryCatch erases the difference

### `dev/notes/testing.md`

- sandbox_store_local() / sandbox_store() accept attach_gov = TRUE (default)
- A test file cannot see setup.R's namespace swaps by calling them directly (under R CMD check)
- testthat sorts as the C locale does, so it hides a sort that follows the session
- A test that expects unreadable bytes needs a UTF-8 session
- Run new test files under BOTH run modes before declaring them green
- Testing storage side effects without mocking storage
- conditionMessage() on a cli error carries terminal escape codes; also relevant to `dev/notes/rules.md`
- A probe fixture can be small enough to pass by coin flip
- A probe harness must restore from its own copy, never from git checkout
- The restore must run inside a function
- A guard that only fires on a rare route needs that route's test, not the obvious one
- A test can observe a layer that cannot distinguish the two behaviours
- A criterion that names a mechanism needs an assertion for the mechanism
- Probing a guard: the procedure, and the two ways a probe lies
- An offline stand-in cannot test the configuration it stands in for
- A mocked requireNamespace() can hide cli from every later test
- Timestamped test resources trade a loud failure for a quiet one
- Keychain prompts are per-binary on macOS, so a script that reads one will nag
- Tests without suggested packages: which tests need a guard, and where it goes
- A probe that trips the writer's vocabulary check is too crude

### `dev/notes/docs.md`

- Writing NEWS
- _pkgdown.yml index must be kept in sync
- pkgdown renders every vignettes/*.Rmd, regardless of the _pkgdown.yml index
- Deferred vignette suite lives in dev/vignettes-deferred/
- Vignette output comes from running the vignette's own chunks, not a copy

### `dev/notes/identity.md`

- writeBin() on text converts to the session's encoding
- datom-mv1: the version id, from values
- A radix sort compares a Latin-1 string by its Latin-1 bytes
- datom-cv1 identity (issue #72, landed pre-0.1.0)
- datom-sv1 set identity (issue #89, spec .kiro/specs/datom-sets/)

### `dev/notes/storage.md`

- paws.storage has no STS
- Storage abstraction
- Two key shapes, and mixing them double-prefixes silently
- Payload key vs snapshot key are different directories
- Never read a connection's client; ask for one
- conn$root is backend-neutral
- conn$client is NULL for the local backend, and for a function-built S3 connection
- datom_store_local$path vs datom_store_s3$bucket
- .datom_storage_delete_prefix() local backend returns 1L, not object count
- Backend labels should be lookup-based, not binary
- Storage list dispatch returns full keys
- httr2 errors from GitHub calls are classed; classify by class, not message
- .datom_storage_rel_key() strips the prefix literally, not as a regex
- .datom_mask_secret(secret, reveal_prefix = TRUE)
- fs::dir_ls() hides datom's storage metadata, because every bit of it is under a dot; also relevant to `dev/notes/testing.md`
- S3 credentials and the data location: failure modes and their guards; also relevant to `dev/notes/connection.md`

### `dev/notes/git.md`

- git2r resolves an identity itself whenever a signature argument is NULL
- The git identity is resolved at commit time, not at setup
- git2r::merge()
- .datom_git_commit() is idempotent
- datom writes no git identity into any repo it sets up
- Existing repos lose datom's placeholder at their next commit or pull
- A writer connection checks the identity read-only; also relevant to `dev/notes/connection.md`
- Gap: the gov clone is never cleaned of the placeholder
- A placeholder that cannot be removed warns on every commit, merge and version-history author
- http.followRedirects is set on every repo, for a reason no longer reproduced
- libgit2 lists config keys lower-cased
- What git2r stages, and what a commit-shaped test actually proves; also relevant to `dev/notes/testing.md`
- Reading a file as one commit left it, and why tree indexing lies
- Branches: what git2r does, and what datom checks itself

### `dev/notes/documents.md`

- A metadata field name that is CLASSIFIED but not yet WRITTEN is invisible to carry-forward, so classifying one early is not free
- Write a document that can hold custom with .datom_to_json(), never toJSON() or write_json()
- jsonlite renames a list element with no name, or a repeated one
- A document with no version_algo is hashed as JSON text
- metadata SHA selects fields by ALLOWLIST, and the obligation runs the other way from what you would guess
- The exclusion list is not the same idea as "volatile"
- Retiring a metadata field means: stop writing it, keep classifying it
- S3 namespace check swallows connectivity errors; also relevant to `dev/notes/repo-admin.md`
- Namespace-check S3 client in datom_init_repo() needs session_token; also relevant to `dev/notes/storage.md`
- conn$gov_backend is the 12th interface field (C6)
- datom_conn carries gov_root = NULL for no-gov projects
- Gov-guard messages intentionally name datomanager — this is NOT a C1 violation; also relevant to `dev/notes/governance.md`
- The manifest's artifact list, and the two ways a fixture goes quietly wrong; also relevant to `dev/notes/testing.md`
- Adding a field to a metadata document is not the same size of change on each list
- A field only storage may carry has to be merged, not appended; also relevant to `dev/notes/write-protocol.md`
- The writer floor; also relevant to `dev/notes/write-protocol.md`
- Notes on version-history entries (#165)

### `dev/notes/governance.md`

- governance.json mirror -- git canonical, storage derived
- ref.json lives at governance store
- Ref resolution asymmetry
- Two repos, never one commit touching both
- Gov files live at projects/{project_name}/
- # GOV_SEAM: markers are gone — the seam is now the package boundary
- ref.json is read from governance storage first, by every role
- gov teardown / .datom_gov_destroy() moved to datomanager
- gov_local_path defaults to tools::R_user_dir("datom","data")/<repo_name>
- datom_init_gov() idempotence is remote-aware
- ref.json carries current$type
- .datom_gov_list_projects() is a pure read
- (historical) datom_attach_gov() backend-correct snapshot + gov-remote precondition

### `dev/notes/write-protocol.md`

- version_history dedup guard
- .datom_sync_data_metadata() is the data-only half of the old datom_sync_dispatch()
- .datom_git_push() accepts pull_first = TRUE (default)
- PAT plumbing: .datom_git_pull()/.datom_git_push() accept pat but callers must pass it
- .datom_git_push() sets upstream tracking after a successful push
- A push the remote does not take stops the command, and the write takes its commit back
- Manifest size_bytes uses as.numeric(), not as.integer(); also relevant to `dev/notes/documents.md`
- Interrupted commands: the facts the recovery code relies on (#155)
- Interrupted commands: what a re-run does not finish, and where each case is covered

### `dev/notes/connection.md`

- Migration detection is role-aware; also relevant to `dev/notes/governance.md`
- project.yaml two-component structure
- Developer conn cross-check compares BOTH root and prefix

### `dev/notes/lineage.md`

- Walker invariant for lineage traversal
- Lineage consistency is a composable recipe, not a dedicated function; also relevant to the tables block (which has no notes file)

### `dev/notes/sync.md`

- source_lineage self-entry bootstrap; also relevant to `dev/notes/lineage.md`
- datom_pull() is git-only; also relevant to `dev/notes/write-protocol.md`

### `dev/notes/inspect.md`

- datom_history() returns full SHAs by default

### `dev/notes/repo-admin.md`

- git2r::clone() target path
- datom_init_repo() validates before side effects
- datom_init_repo() is data-only (post-lift-out)
- datom_repo_attach_governance() writes the data->gov pointer (C4); also relevant to `dev/notes/governance.md`
- datom_repo_delete() requires literal confirm
- datom_repo_delete() ownership boundary
- datom_repo_set_data_store() must use read-modify-write on project.yaml

### `dev/conventions-background.md`

- Long commit messages: git commit -F <tempfile>, never a multi-line -m
- Line-number citations in a spec rot; cite by function name

### `dev/releasing.md`

- In a git worktree, .git is a FILE, and three tools silently misbehave because of it

The header this file had before the split is kept in `dev/history.md`.
