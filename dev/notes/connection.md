# Engineering notes: connection block

The connection block: opening a connection, the developer and reader paths, the data location.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-connection.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **Migration detection is role-aware**: `.datom_resolve_data_location()` compares whole location records (`.datom_location_same()`). Developer: `ref.json` vs the clone's `project.yaml`, for every store kind; a difference → pull and compare again; still different → **warn** and connect at `ref.json`'s location (writes then stop until they agree; `datom_repo_set_data_store()` approves). A developer's store is compared with `project.yaml` only when the store's own location is used. Reader: `ref.json` vs the store decides whether the connection is rebuilt at `ref.json`'s location, with the reader's own keys or credential function.

- **`project.yaml` two-component structure**: `storage.governance` + `storage.data` — each has its own `type`, `bucket`, `prefix`, `region`. Secrets are never persisted.

- **Developer conn cross-check compares BOTH root and prefix**: `.datom_get_conn_developer()` checks `project.yaml` root AND prefix against the store, normalizing both prefixes with `.datom_normalize_prefix()` (so NULL/"" compare equal). Two projects can share a bucket under different prefixes, so a matching root is not sufficient — a wrong-prefix store would otherwise silently operate on the other project's namespace.

