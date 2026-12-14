# Engineering notes: sync block

The sync block: datom_sync() and datom_pull().
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-sync.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`source_lineage` self-entry bootstrap**: `datom_sync()` auto-populates `source_lineage = [{project, table, version_sha}]` for imported tables. The `version_sha` in that self-entry uses `data_sha` (the parquet content SHA), NOT `metadata_sha`. This avoids a circular dependency: `metadata_sha` is computed from the metadata which includes `source_lineage` which would need to embed `metadata_sha`. `data_sha` is content-addressed and computed before metadata is assembled. Any future change to the auto-self logic must preserve this ordering.

- **`datom_pull()` is git-only**: No S3 manifest refresh — git is the source of truth for all metadata. The manifest is committed to git and pulled with everything else.

