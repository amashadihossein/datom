# Engineering notes: repo admin block

The repo admin block: datom_init_repo(), datom_clone() and the datom_repo_* commands.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-repo-admin.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`git2r::clone()` target path**: Must not exist or must be an empty directory. `datom_clone()` validates this upfront.

- **`datom_init_repo()` validates before side effects**: All store/repo validation happens before any filesystem or git operations. On failure, nothing is left behind.

- **`datom_init_repo()` is data-only (post-lift-out)**: it initializes the data repo and leaves the project a Solo_Project — no gov clone bootstrap, no `projects/{name}/*.json`, no `.datom/governance.json`, no gov namespace check. A `store$governance` component is silently ignored for registration. Governance attaches later via `datomanager::gov_attach()`, which calls `datom_repo_attach_governance()` for the data-side pointer.

- **`datom_repo_attach_governance()` writes the data->gov pointer (C4)**: it is the only exported, C4-compliant way to write `.datom/governance.json` (git canonical) + its data-storage mirror. `datomanager::gov_attach()` MUST route the data-repo write through it (datomanager never mutates the data repo directly). Mirror failure warns but does not abort — the git copy is canonical. Guards abort before any write: non-developer conn, NULL `conn$path`, empty `gov_repo_url`, invalid `gov_store`, missing `.datom/project.yaml`.

- **`datom_repo_delete()` requires literal confirm**: `confirm = "{project_name}"` must match exactly (case-sensitive, no trimming). No interactive prompts (must be scriptable). It deletes the data GitHub repo + local clone only — NOT the data store namespace (use `datom_storage_delete_prefix()` for that) and NOT the caller-owned store root. Refuses governed projects (`gov_root` non-NULL) unless `force_gov_attached = TRUE` — solo teardown is the normal path; governed teardown goes through `datomanager::gov_decommission()`, which passes the force flag.

- **`datom_repo_delete()` ownership boundary**: it owns the GitHub repo + local clone, nothing in storage. For solo local-backend sandboxes the data store directory must be mopped up separately (see `.sandbox_wipe_local_component()` in `dev/dev-sandbox.R`). `datom_storage_delete_prefix()` removes the `datom/` namespace inside the store root but never the root itself (caller-owned).

- **`datom_repo_set_data_store()` must use read-modify-write on `project.yaml`**: Read the full yaml first (`yaml::read_yaml()`), then `modifyList` only the `storage.data` subtree, then write back. Never reconstruct the full yaml from conn fields -- that silently drops `storage.governance` on governed projects. The `storage.governance` block is write-once and permanent once populated; overwriting it with NULL or an empty list is a silent data loss.

