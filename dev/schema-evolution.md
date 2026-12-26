# Schema evolution and forward compatibility

The rules for changing what datom's files hold. Moved here unchanged from
`.github/copilot-instructions.md`, so that it loads when it is needed (Kiro: the `schema-evolution`
steering rule, or `/schema-evolution` in chat; elsewhere, open it by hand).

The goal this serves: **code that worked once keeps working.** A pinned analysis should not stop
reading a repo because someone else upgraded datom. (Background for this section, by heading:
`dev/conventions-background.md`, "Schema evolution".)

**Forward compatibility is a writer-side problem.** Nothing can be retrofitted into a build already
installed, so a "converter for old readers" is not buildable. (Background: "Why forward
compatibility is a writer-side problem".)

**Reader compatibility and writer compatibility are separate guarantees.** Only the reader one
survives an addition; datom **refuses** an older writer outright (see "The writer refusals" below).
Do not reason from "additive changes are free" without saying free *for whom*. (Background: "Reader
and writer guarantees".)

## The four rules, in decreasing order of what they buy

1. **Additive only, by default.** Add fields; never rename, move, or remove one. This keeps **readers**
   working, which is the guarantee that can be kept. It does **not** keep older writers working -- a
   release that adds any field to a datom-owned document forces a fleet-wide writer upgrade, cosmetic
   additions included. Accepted deliberately. (Background: "Why additive-only forces a writer
   upgrade".)
2. **A field's name and meaning are fixed forever.** Never repurpose. Renaming is the loud version
   of the same violation.
3. **If a break is genuinely unavoidable, dual-write** the old shape alongside the new for a
   declared window. The danger is a **stale** legacy copy, not a leftover one. (Background: "Why
   dual-write, and its danger".) So: repo-level policy rather than a per-call
   argument, removal as a verb that deletes the copies in the same operation, and the sunset
   recorded inside the legacy file.
4. **`schema_version` is the alarm, not the mechanism.** It exists for when rules 1-3 could not be
   followed. Leaning on it means the guarantee is already gone.

## Stamped always, incremented only on a break

Two separate decisions, routinely confused:

- **Stamp** every manifest and every per-artifact metadata document. It costs nothing (the field is
  in the identity exclusion set, so a stamped file mints no version) and any build can then say what
  shape it holds.
- **Increment** only when a change would break a reader. Breaking: renaming a field or moving it to
  a different parent, removing one, changing what one means or its type, restructuring a container.
  **Not** breaking: adding a field.

The call is made at design time, alongside model-escalation flags -- not at implementation time.
(Background: "Why increment only on a break".)

**Classify by effect on a reader, not by the shape of the edit.** A content-bearing addition is
reader-safe and writer-breaking: the number must not move, and the writer-side stop comes from the
vocabulary check instead.

**Per-file response.** The number moves for both documents on a break and always describes the shape
the file actually has. What differs is the reader's response, because only one file is rebuildable:
a too-new **manifest** makes a reader warn and rebuild; a too-new **per-artifact metadata** document
makes a reader refuse. Writers refuse in both cases. Do not "simplify" this by freezing the manifest's
number. (Background: "Why the manifest's number is not frozen".)

## The writer refusals

Two mechanisms, **complementary, neither sufficient alone.** Document them together or you oversell
whichever you name.

| Change | Caught by |
|---|---|
| field added | **vocabulary check** -- the number does not move |
| field renamed | vocabulary check, and the number too |
| field removed | **the number** -- the old name is still in an append-only vocabulary, so nothing looks unrecognised |
| type or meaning change | **the number** -- no new name appears |
| container restructured | **the number** -- no new name appears |
| policy block for a non-format reason | **the writer floor** only |

**The vocabulary check**: before writing, a build inspects the top-level keys of each datom-owned
document and refuses if it meets one it cannot classify -- neither in its identity list nor on its
documented excluded list. `custom` is opaque and classified as a whole. It is the primary mechanism
because **it cannot be forgotten**. (Background: "Why the vocabulary check is primary".)

**The vocabulary list is append-only, and this is the discipline the rest depends on.** Never stop
recognising a name that has ever existed, including names you no longer write; retire by marking, never
by deleting. (Background: "Why the vocabulary list is append-only".)

**Do not add directional logic to it.** (Background: "Why no directional logic".)

**All write-side refusals bind from 0.2.0 forward only.** 0.1.0 to 0.1.2 have no schema check, no
vocabulary check and no floor read, and none can be added to a released build. When describing these refusals,
separate the population that can be stopped from the one that cannot -- "an older build writing into a
newer repo" hides that distinction.

**A refusal must leave no partial state.** Every forward-compatibility check runs before any hashing,
any local file write, and any commit. Aborting mid-pipeline leaves a half-finished write, which is
worse than the disagreement being prevented.

`schema_version` is the **contract**; `datom_version` is **provenance**. One schema version spans
many releases, so the schema-to-release mapping must be published in the docs -- it is not inferable
from either field, and it is the only question a refusal message raises.

## Which files may break, and which may never

| File | May break? | Why |
|---|---|---|
| `.metadata/manifest.json` | **yes**, with a hatch | **Derived.** Every fact in it also lives in per-artifact metadata or the storage listing, so a build that cannot read it can rebuild one. |
| `{name}/.metadata/metadata.json` | **never** | **Source of truth.** Nothing can rebuild it, and a legacy-shaped copy hashes differently from the recorded version -- change detection recomputes identity from the stored file, so dual-write there helps old readers by making older writers mint a version on every run. |

For per-artifact metadata the four rules are **absolute**: additive only, forever.

## Pitfalls worth knowing before you touch either file

- **Identity hashing must select fields by allowlist, never by exclusion.** Whenever you add a field
  to a metadata builder, classify it -- in the hash list or on the documented excluded list -- and
  there is a test that fails if you do not. (Background: "Why identity hashing uses an
  allowlist".)
- **Classify a field WHEN you start writing it, never earlier.** If you must classify early, say why
  at the site and add the name to the exception list in the classification test, which is what
  forces the decision into the open. (Background: "Why classify a field only when it is
  written".)
- **A field added to any datom-owned document is never destroyed by a build that does not understand
  it.** Preserve unrecognised top-level keys rather than rebuilding the document from scratch, at
  **four** levels: per-artifact metadata, manifest entries, manifest top level, and version-history
  entries. (Background: "Why unknown fields are preserved".)
- **A silent repair is a silent degradation.** If a read path recovers from an unreadable document
  -- by rebuilding a derived file, for instance -- it must say so and point at the upgrade. A
  recovery nobody is told about becomes a permanent invisible fallback, which is the failure the
  schema check exists to remove.
