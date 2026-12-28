# Engineering notes: inspect block

The inspect block: validate, query, summary.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-inspect.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`datom_history()` returns full SHAs by default**: `short_hash = FALSE` is the default. The `version` column is a functional identifier meant to be passed back to `datom_parent(conn, table, version)` and `datom_get_lineage(version=)` -- those open `{table}/.metadata/{version}.json`, so an 8-char abbreviation silently fails with "file not found". Use `short_hash = TRUE` only for display purposes.
- **The newest history line is not always the current version**: a write that goes back to earlier content adds no entry (A, B, A leaves B on top). `datom_history()` marks the current one in `current`, from the manifest. Examples and articles name it with `subset(datom_history(conn, "dm"), current)$version`, never `$version[1]`: `[1]` once made a derived table record the wrong parent, silently.
