# Block purposes (task 6, R5.1)

**Status**: draft, for the owner to edit or approve. Once approved, each goes into
`tests/testthat/layering/blocks.txt` as `>` lines under its block, and the map reads it from there.

Each purpose says what the block is for, in terms of what a user or a later block needs from it.
Functions and exports are counted from the code at `285daa0`.

| # | Block | Files | Exports | Draft purpose |
|---|---|---|---|---|
| 0 | foundation | `utils-validate.R`, `utils-path.R`, `hashable.R`, `hashable-set.R`, `manifest-upgrade.R`, `lineage.R`, `example-data.R` (37 functions) | `datom_check_hashable`, `datom_lineage_union`, the example data | Small rules everything else relies on: checking names and inputs, building storage paths, deciding what may be hashed, and merging lineage lists. Knows nothing about storage, git or a project. |
| 1 | storage | `utils-local.R`, `credentials.R`, `utils-s3.R`, `utils-storage.R`, `store.R`, `storage.R` (84) | the `datom_store*` constructors, the `datom_storage_*` commands | Where data bytes live: S3 or a local folder behind one set of calls, and the store objects that carry the credentials for them. |
| 2 | git | `utils-git.R` (25) | none | The plain git steps datom needs (commit, fetch, branch, identity, remote address), with no idea what a datom write is. |
| 3 | documents | `utils-sha.R`, `version-commit.R`, `forward-compat.R`, `manifest-rebuild.R`, `manifest.R`, `conn-class.R` (48) | none | datom's own files and what they mean: version ids, `metadata.json`, version history, the manifest, the checks that a file's format is one this datom understands, and the shape of a connection object. |
| 4 | governance | `governance_json.R`, `ref.R`, `utils-gov.R`, `projects.R` (34) | `datom_projects` | Reading the governance side: where a project's data lives (`ref.json`), the governance pointer, and the project register. Writing it belongs to datomanager. |
| 5 | write protocol | `heal.R`, `write-steps.R`, `pull-push.R` (68) | none | How any change reaches git and storage safely: pull and push, the steps every write shares, and heal, which finishes or resets what an interrupted command left behind. |
| 6 | connection | `conn.R` (9) | `datom_get_conn` | Opening a connection: working out the role (developer or reader), where the data is, and that the clone and the store agree. |
| 7 | tables | `read_write.R` (11) | `datom_read`, `datom_write` | Reading and writing one table. |
| 8 | sets | `set.R`, `set-draft.R`, `set-edit.R`, `set-members.R`, `member.R`, `sync-set.R` (86) | the set and member commands | Sets: a named, versioned list of members (tables or files), built, edited, written and fetched. |
| 9 | lineage | `lineage-commands.R` (4) | `datom_parent`, `datom_get_parents`, `datom_get_lineage` | Naming what a table was built from, and following that record back. |
| 10 | sync | `sync.R` (10) | `datom_pull`, `datom_sync`, `datom_sync_manifest` | Bringing a clone up to date, and importing a folder of input files as tables in one go. |
| 11 | inspect | `validate.R`, `query.R`, `summary.R` (22) | `datom_list`, `datom_history`, `datom_status`, `datom_summary`, `datom_validate`, `is_valid_datom_repo` | Looking at a project without changing it, plus `datom_validate(fix = TRUE)`, the repair. |
| 12 | repo admin | `repo.R` (12) | `datom_init_repo`, `datom_clone` and the `datom_repo_*` commands | Creating, cloning, moving and deleting a project, and committing or pushing the user's own files in it. |

Points for the owner, raised in chat:

- inspect holds the repair, which changes things; the purpose says so rather than hiding it.
- documents holds the connection object's shape (`conn-class.R`), so that heal can use a connection
  without the code that opens one (decision 1).
