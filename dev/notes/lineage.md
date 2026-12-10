# Engineering notes: lineage block

The lineage block: parents and source lineage.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-lineage.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **Walker invariant for lineage traversal**: Code that walks lineage must follow `parents`, NEVER `source_lineage`. `source_lineage` entries are terminal leaves -- they describe raw sources, not traversable edges. For imported tables, the self-entry in `source_lineage` creates a fixed point that would produce an infinite loop if followed. `datom_get_lineage()` is intentionally read-only with no recursion, and the composable lineage-consistency recipe (below) is likewise a set of reads, not a walk.

- **Lineage consistency is a composable recipe, not a dedicated function**: `datom_validate_lineage()` was removed. `datom_write()` derives a derived table's `source_lineage` from its parents' union at write time and lineage is version-pinned, so a recompute equals the recorded value in normal operation. To check consistency, compose existing reads: `datom_get_parents(conn, name)` -> for each parent read `datom_get_lineage(parent_conn, parent$table, version = parent$version, depth = "source")` through a conn scoped to that parent's project -> `datom_lineage_union(...)` -> compare to `datom_get_lineage(conn, name, depth = "source")`. This honors the one-connection-per-project model (each parent is read through its own conn) and keeps semantic checks in the caller's workflow, orthogonal to `datom_validate()`'s git/S3 storage-consistency pass.

