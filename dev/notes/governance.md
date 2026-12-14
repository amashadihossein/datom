# Engineering notes: governance block

The governance block: ref.json, governance.json, projects, and what moved to datomanager.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-governance.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`governance.json` mirror -- git canonical, storage derived**: The git copy at `.datom/governance.json` is written and committed first; the storage mirror at `{prefix}/datom/.metadata/governance.json` is pushed in the same step. Never write only one. If the mirror is missing, `.datom_sync_governance_json(conn)` regenerates it from the git copy. The file is write-once -- do not update it after creation.

- **`ref.json` lives at governance store**: Created by `datom_init_repo()`, resolved by `.datom_resolve_ref()`. Contains `current` data location (bucket/prefix/region).

- **Ref resolution asymmetry**: Conn-time ref failure is **warn-only** (governance informs, does not gate). At write time, `.datom_check_location_agrees()`, inside `.datom_check_write_entry()` and so on every write route, re-reads `ref.json` from storage and **stops** when it cannot be read (`datom_location_unverified`) or when it, the clone's `project.yaml` and the connection name different locations on any field (`datom_location_disagrees`) — writing without a verified location risks orphaning data. Reads don't re-check — a stale conn fails cleanly and the user rebuilds. (Replaced `.datom_check_ref_current()`, s3-credential-function.)

- **Two repos, never one commit touching both**: governance and data live in separate git repos with separate histories. **Post-lift-out, datom only writes the data repo** (`datom_write`, `datom_sync`, `datom_init_repo`, `datom_repo_attach_governance`, `datom_repo_delete`). All gov-repo writes (register, dispatch/ref, decommission pruning, gov init) now live in `datomanager`. Any operation that spans both repos (e.g. `datomanager::gov_attach()`) produces two distinct commits in two histories — datomanager commits the gov repo itself and routes the data-repo commit through datom's exported `datom_repo_*` helpers.

- **Gov files live at `projects/{project_name}/`**: `dispatch.json`, `ref.json`, `migration_history.json` are project-scoped under `projects/` in both the gov repo and gov storage. They are NOT in the data repo's `.datom/` anymore. Anything reading those paths must use the gov clone (`conn$gov_local_path`) or `gov_client` (storage), never the data clone.

- **`# GOV_SEAM:` markers are gone — the seam is now the package boundary**: before the lift-out, gov-write helpers in `R/utils-gov.R` were tagged `# GOV_SEAM:`. Those nine write helpers are removed; `R/utils-gov.R` now holds only gov-**read** helpers (none seam-marked). Do not reintroduce gov-write code in datom — it belongs in `datomanager`. The port contract (helper inventory + commit-message strings + storage layout) is preserved in `dev/datom_specification.md` → "Governance Repository Contract".

- **`ref.json` is read from governance storage first, by every role**: `.datom_read_ref_location()` reads storage; a developer's governance clone is read only when storage cannot be, with its own warning (writes then stop, since the write check reads storage too). A clone datom cannot update (`datom_pull()` pulls the data repo only) must not decide where a connection points. The write check `.datom_check_location_agrees()` always reads storage.

- **gov teardown / `.datom_gov_destroy()` moved to datomanager**: the whole-gov-repo teardown helper (refuses if registered projects exist unless forced) was one of the nine removed write helpers. `dev/dev-sandbox.R` still references `datom:::.datom_gov_destroy()` and `datom_decommission()` in its **gov** teardown path — that path is now broken until datomanager provides the equivalents. The **solo** sandbox path (`attach_gov = FALSE` + `datom_repo_delete()`) works standalone; use `dev/e2e-solo-local.R` for datom-only E2E. The legacy `dev/e2e-test-local.R` (gov-attached) references removed functions and will not run until datomanager lands.

- **`gov_local_path` defaults to `tools::R_user_dir("datom","data")/<repo_name>`**: `datom_init_gov(gov_local_path = NULL)` resolves to the user data directory, never CWD. This avoids polluting a package source tree or any other working directory the user happens to be in. One gov clone serves many data projects. `.datom_gov_clone_init()` validates remote URL on existing dirs and errors on mismatch.

- **`datom_init_gov()` idempotence is remote-aware**: The early-return guard checks both local `projects/.gitkeep` AND that `git2r::remote_ls()` returns at least one ref. If the remote was wiped/recreated and is now empty, the function re-pushes the local skeleton (with `pull_first = FALSE`) instead of silently no-oping. A completely unreachable remote (fetch errors) propagates as an error -- it does not silently succeed.

- **`ref.json` carries `current$type`**: Records the data backend (`"s3"` or `"local"`). Set by `.datom_create_ref()` from `.datom_store_backend(data_store)`. Readers depend on this to identify the backend without already holding a store -- e.g. `datom_projects()` populates `data_backend` from this field.

- **`.datom_gov_list_projects()` is a pure read**: lives in `R/utils-gov.R`, which after the lift-out holds **only** gov-read helpers. Read helpers stay with datom; only gov **writes** moved to datomanager. Same rule applies to any future `.datom_gov_read_*()` helper — keep reads in datom.

- **(historical) `datom_attach_gov()` backend-correct snapshot + gov-remote precondition**: `datom_attach_gov()` was removed in the lift-out (attachment is now `datomanager::gov_attach()`). Two lessons it taught remain relevant for datomanager's reimplementation: (1) when building the data-store snapshot for `ref.json`, map `conn$root` to `bucket` (s3) or `path` (local) before calling `.datom_create_ref()` — `.datom_store_root()` reads `$bucket`/`$path`, so passing `root = conn$root` yields an empty root; (2) attaching requires an initialised gov remote (the seeded `projects/.gitkeep` skeleton), not a bare empty GitHub repo.

