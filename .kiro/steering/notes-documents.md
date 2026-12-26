---
inclusion: fileMatch
fileMatchPattern: ['**/R/utils-sha.R', '**/R/custom-metadata.R', '**/R/version-commit.R', '**/R/forward-compat.R', '**/R/manifest-rebuild.R', '**/R/manifest.R', '**/R/conn-class.R', '**/R/version-notes.R']
---

# datom -- engineering notes: documents block (on demand)

Loaded when one of the block's `R/` files is in context. The documents block: metadata.json, version history, the manifest, forward compatibility, the connection object's fields.

#[[file:dev/notes/documents.md]]
