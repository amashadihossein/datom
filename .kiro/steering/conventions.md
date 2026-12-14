---
inclusion: always
---
# datom — conventions (shared with Copilot)

The single source of truth for coding conventions and operational discipline is
`.github/copilot-instructions.md` (also read by GitHub Copilot). It is included below so Kiro
and Copilot share one, up-to-date context — no duplication.

Implementation gotchas and pitfalls live in `dev/notes/`, split by kind, and load on demand when
matching files are open (the `notes-*` steering rules); `dev/engineering-notes.md` is their index
and loads with any R file (the `engineering-notes` steering rule). This keeps the always-on context
small.

#[[file:.github/copilot-instructions.md]]
#[[file:dev/README.md]]
