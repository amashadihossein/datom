# datomanager / datomanager Integration — Context for datom Development

> **Purpose**: This file provides context for development tools (Copilot, Claude, etc.)
> about planned companion packages, so that datom development decisions remain compatible
> with future governance management and access enforcement integration.
>
> **Neither package exists yet.** Nothing here needs to be built now unless marked as a
> datom requirement. This is forward-looking context only.
>
> **Package naming (settled June 2026)**:
> - **datomanager** = the companion governance package that owns the GOV_SEAM surface
>   (gov lifecycle: init, register, decommission, migrate). See `dev/datomanager_scope.md`
>   for the full scope doc.
> - **datomanager** = the access enforcement layer described in this file (roles, grants,
>   IAM-backed S3 access points). Separate package, further out in the roadmap.
>
> **Terminology drift (datom has changed since this doc was written)**:
> The following names changed in datom and appear with old names in this document:
> - `routing.json` → `dispatch.json` (Phase 11)
> - `.redirect.json` → `ref.json` (Phase 11)
> - `conn$bucket` → `conn$root` (Phase 12; root = bucket for S3, dir path for local)
> - `datom_get_conn(bucket=, prefix=, ...)` → `datom_get_conn(store=)` (Phase 10)
> - `.datom_s3_*()` direct calls → `.datom_storage_*()` dispatch layer (Phase 11)
> - `conn$role` does not exist on datom_conn; roles are a datomanager concept only
>
> The access management architecture described below (Sections 3 onwards) remains
> conceptually valid. The specific datom API references above need updating before
> datomanager implementation begins.
>
> **Unresolved naming defect in this file**: the two bullets above both read "datomanager",
> naming two different packages (the governance-lifecycle package and the access-enforcement
> layer). This is a rename artifact. The access-enforcement package still needs a distinct
> name; picking one is a prerequisite for implementing it. Until then, "the access layer" is
> used below where the distinction matters.

---

## Constraints Established by the `datom-sets` Spec (August 2026)

Recorded here, not only in `.kiro/specs/datom-sets/`, because they are **obligations on the
access layer** or facts it must build around. Full derivation in that spec's `design.md`,
sections 19-20.

### 1. `role` is taken -- the access layer must choose another term

datom uses `role` on `datom_conn` for the **developer / reader** distinction. This file uses
"role" for a **named permission set**. Two unrelated meanings, one word, in adjacent docs.

**Decision: datom keeps `role`. The access layer picks a different term.** The rename is free
for a package that does not exist yet and would be a breaking change in a CRAN-submitted one.
Candidates worth considering when the package is named: `grant_set`, `permission_set`, `gate`.
(Note the terminology-drift block above already stated "`conn$role` does not exist on
datom_conn" -- that is stale; it does exist and carries the developer/reader value.)

### 2. There is a second artifact kind now: `set`

A **set** is a versioned, citable collection of pointers to other datoms (issue #89). Its
payload is a JSON document of member records `{project, name, kind, version}`. It carries
**no `parents` and no `source_lineage`** -- members are *references*, not lineage.

Consequences for access resolution:

- **A lineage walk from a set terminates immediately with no leaves**, so under the algorithm in
  this file a set requires **no roles** unless explicitly overridden. That is intended: a set
  contains no data. Reading it tells you what exists; each member is gated when it is read.
- **Conjunctive (AND) access across members would be wrong.** A 50-member product must not
  become unreadable to someone lacking one member. If you can read `AE` but not `CM`, you read
  the set and work with `AE`.
- **Granting a product does not grant its members.** Auto-inheritance flows through `parents`;
  sets have none. This will surprise people and should be documented in the access layer's own
  docs, not just here.
- **A sensitive member list is an explicit-override case.** Knowing which studies a product
  pools can itself be confidential. Step 2 of the resolution algorithm (explicit entry in the
  roles table) already covers this -- no new mechanism needed.
- **A set is independently grantable**, because like every artifact it has its own folder under
  the namespace.

### 3. Access granularity is per-artifact, and datom's layout supports it

Every artifact lives at `{prefix}/datom/{artifact}/`, so a policy can grant
`.../datom/adsl/*` without granting `.../datom/adae/*`. This is what makes the table-level roles
in this document enforceable at Layer 2 via prefix patterns rather than only advisable at
Layer 1.

It also means **two derived tables in the same product, bucket and prefix legitimately carry
different requirements** -- their leaf ancestors differ, so the union differs, with no
configuration. The `datom-sets` spec explicitly does *not* treat a storage namespace as an
access boundary, to avoid foreclosing this.

### 3a. STALE: there is no lineage walk any more -- `source_lineage` is the leaf map

**This is the largest stale item in this document.** Section 1 below requires only `parents`, and
the "Access Resolution" sections then build an optimization ladder -- naive per-hop walk ->
session cache -> **precomputed leaf map stored in the registry**. That ladder was designed before
datom had transitive lineage.

Since **Phase 20 (May 2026)** every table carries `source_lineage`: a **precomputed transitive
union of its imported leaf ancestors**, maintained at write time.

| Table kind | `source_lineage` | Built by |
|---|---|---|
| imported (`datom_sync`) | `[self]`, with `version_sha = data_sha` | `R/sync.R:570-574` |
| derived (`datom_write`) | `union(parents' source_lineage)` | `datom_lineage_union()` |

So by induction, **"which imported tables ultimately feed table X" is a single metadata read with
zero hops** -- read `source_lineage` and you have the leaf set. `dev/history.md` records the Phase
20 API as *"single-read, no DAG walk"*. It cannot go stale, because a parent pins an
already-existing immutable version.

**What this means for the access layer:**

- **Delete the walk.** `access_check()` step 1 ("walk lineage upward to find all leaf ancestors")
  becomes one read of the requested table's `source_lineage`, via
  `datom_get_lineage(conn, name, version, depth = "source")`.
- **The `ROLE_LEAVES` precomputed-leaf-map optimization is unnecessary.** datom already maintains
  that mapping per table, at write time, drift-free. Do not rebuild it in the registry.
- **Cross-bucket metadata reads during the walk go away too** -- there is no walk, so there is no
  need to construct temporary parent connections just to traverse. (The SOURCES table may still be
  wanted for other reasons; see section 4.)
- **The session cache and full-access fast path remain useful**, but for a much cheaper baseline:
  they now save one read plus registry queries, not a multi-hop traversal.
- **The worked examples below are still correct in their conclusions** (which roles are required)
  but obsolete in their mechanics (how the leaves are found). Read them for the access semantics,
  not the algorithm.

The two lineage fields answer different questions and **neither requires traversal**:
`source_lineage` = transitive leaf ancestors; `parents` = one step back, carrying `data_sha`.

### 4. Name-to-location resolution is the access layer's job, not datom's

datom performs **no** project-name-to-bucket lookup anywhere. Cross-project members and parents
work by **caller-supplies-connection**: the caller passes the other project's `datom_conn`, and
the project name is recorded as a label. So a product pooling three studies across three buckets
works with **no governance attached**.

The SOURCES table in this document is therefore the access layer's own mechanism for its lineage
walker, and it must not expect datom to grow a competing one. Note also that datom already has a
location-indirection layer the access layer should prefer over hardcoding: an explicit address
lives in each project's config, `ref.json` in the governance repo takes priority once governance
exists, and `governance.json` is the flag for whether it is attached.

Corollary the spec locked in: **member records carry a logical project name and never a
location**, because an embedded bucket would go stale the moment that bucket moves -- which is
precisely what `ref.json` exists to prevent.

### 4a. CONSTRAINT ON THE RESOLVER: a project name must be verified before it is used to place a connection

**This is the failure mode of the sentence in section 4 above** -- "`ref.json` in the governance
repo takes priority once governance exists". Read that priority rule together with an unverified
name and the pair does something neither does alone. Recorded here rather than as a datom issue,
because the component that has to prevent it does not exist yet: whoever builds the resolver is the
audience, and they read this section.

**What datom does today.** On a **reader** connection, `project_name` is a string the caller passes
to `datom_get_conn()`; the storage location comes from the store's own root and prefix, and nothing
compares the two. With no governance attached that is harmless -- the name is a label and never
selects anything. With governance attached, the name **chooses which `projects/{name}/ref.json` is
read**, and if the location that record names differs from the caller's store, the connection is
repointed at it.

**Reproduced, not reasoned about** (2026-09-15, datom-sets Task 26). Two real projects, each with
its own store; a governance store holding only the second one's `ref.json`; a reader whose store
holds the **first** project's location and whose typed name is the **second** project's. The
connection is repointed, and reading a table returns **the other project's rows**. The only signal
is a warning saying the data has been *migrated*, which is exactly what a genuine migration says --
so the message cannot distinguish a move from a typo. The same mistyped name with no governance
store reads the intended project correctly. Both halves are pinned in
`tests/testthat/test-ref.R`, as a **characterization** test: it records datom's current behaviour
and is labelled as a hazard rather than a guarantee, so if a fix ever lands it becomes the
assertion of that fix.

**The constraint, stated as a requirement on the resolver.** *A name supplied by a caller must be
verified against the namespace it is about to be used to reach, before it is allowed to move a
connection.* Two things make that cheap rather than theoretical: every namespace's
`.metadata/manifest.json` records its own `project_name` (it has, since 0.1.2), and datom already
does exactly this cascade on the write side -- a stored document's project name is the repo's own
declaration, never a connection label (datom-sets Task 26). So the resolver has something to
compare against and a precedent for the shape.

**Two costs the fix carries, which is why datom has not simply added it.** A reader connection does
no storage read at all today, so verification adds one request per connection; and a caller whose
name does not match the repo currently succeeds, so verifying breaks them -- deliberately, but it is
a break, and it needs its own decision about whether to warn or refuse. Doing that inside datom now
would change behaviour for existing readers in order to defend against a component nobody has built.

**The hard edge**: this must be settled before `datomanager`'s attach ships. Attach is what writes
`projects/{name}/ref.json`, and nothing in datom writes that file any more -- `.datom_create_ref()`
has no caller left in the package. So today nothing can arm the hazard, and the release that arms it
is the release that must carry the answer.

### 5. STALE IN ITS MECHANISM: the `.access/` reservation still holds, but by construction only

**The reservation itself stands. What is stale is the claim that something enforces it.** Marked
2026-09-15, on the same terms as section 3a: read this section for the reservation, not for the
guard it describes.

Section 5 below reserves `{prefix}/datom/.access/` and records an audit showing datom is safe
there **by construction** (no list/delete calls, point-access only, key builder always inserts
`datom/`). That part is unchanged and is still the whole basis of the reservation.

What changed: this section used to say the `datom-sets` spec adds datom's first general-purpose
public **write** surface, `datom_storage_write_json()`, specified to refuse any key under a
`.access/` segment. **That export was dropped on 2026-08-18 and never shipped.** Only the internal
`.datom_storage_write_json()` exists, reached from datom's own write paths, which write nowhere near
`.access/`. The spec shipped the **read** half of the pair (`datom_storage_read_json()`, and reads
were always going to be unrestricted), so datom still has no public write door at all.

So there is no key refusal to inherit, and nothing for a test to sit behind. If a public write
surface is ever added -- to datom or to datomanager -- the refusal specified here is the thing to
build with it, and until then the reservation rests on datom having no way to reach those keys.

### 6. Repo and namespace topology to build against

One datom project = one git repo = one storage namespace (`{root}/{prefix}/datom/`) = one
manifest, 1:1:1. A data-product repo (`mode: product`) holds its derived tables *and* its set in
its own namespace, separate from the namespaces holding onboarded source data; initializing a
product repo over another project's namespace is refused. So for a three-study product the access
layer should expect: three source namespaces, one product namespace, one gov namespace.

---

## What is datomanager?

A future R package (with Python counterpart) that layers access management on top of datom. It will:

- Let domain owners define **roles** (named sets of table-level read permissions)
- Map **users** (enterprise identities) to roles via **grants**
- Store roles and grants in a **registry** (itself a datom in a governance bucket)
- **Auto-inherit** access requirements for derived tables by walking lineage
- **Enforce** access at the cloud storage API level (S3 access points, IAM)

datomanager depends on datom. datom does **not** depend on datomanager. datom must work fully without datomanager installed.

---

## What datom Needs to Accommodate datomanager

> **STALE (see "Constraints Established by the `datom-sets` Spec" -> item 3a above).** This
> section describes only `parents`. Since Phase 20, datom also writes `source_lineage` -- the
> precomputed transitive union of imported leaf ancestors -- which makes the lineage *walk*
> described later in this file unnecessary. Read this section for the `parents` schema; read
> item 3a for what actually resolves leaves.

### 1. Lineage (parents) in Metadata — REQUIRED

Every table written via `datom_write()` should include a `parents` field in `metadata.json`.

**Schema:**

```json
{
  "data_sha": "abc123...",
  "table_type": "derived",
  "parents": [
    {
      "source": "med-mm-001",
      "table": "os_data",
      "version": "a3f8c1..."
    }
  ],
  "...other fields..."
}
```

**Rules:**

- `parents` is a **first-class metadata field** (not inside `custom`)
- It participates in `metadata_sha` computation (changing parents = new version)
- For `table_type: "imported"` (via `datom_sync`): `parents` is always `null`
- For `table_type: "derived"` (via `datom_write`): `parents` is a list or `null`
- `parents: null` on a derived table means "lineage not recorded" — valid, not an error
- Each parent entry has: `source` (project_name of source data space), `table` (table name), `version` (metadata_sha at derivation time)
- For tables derived within the same project, `source` equals `conn$project_name`

**Why:** datomanager walks lineage upward to compute access gates. A product layer built on datom also uses lineage for data product construction. Even without datomanager, lineage serves datom's own reproducibility story.

**Files to modify:**

- `R/read_write.R`: `.datom_build_metadata()` — add `parents` field
- `R/read_write.R`: `datom_write()` — add `parents` parameter, pass to `.datom_build_metadata()`
- When `parents` is provided, `table_type` should be `"derived"`

### 2. parents Parameter in datom_write — REQUIRED

```r
# Current signature:
datom_write(conn, data = NULL, name = NULL, metadata = NULL, message = NULL)

# Proposed signature:
datom_write(conn, data = NULL, name = NULL, metadata = NULL,
           message = NULL, parents = NULL)
```

`parents` is a list of named lists: `list(list(source = "...", table = "...", version = "..."), ...)`.

When `datom_write` is called from `datom_sync` (imported tables), `parents` is never passed — those tables always have `parents: null`.

### 3. datom_get_parents() — REQUIRED

New exported function:

```r
#' Get Parent Tables from Lineage
#'
#' Reads the `parents` field from a table's metadata. Returns NULL for
#' imported tables or derived tables with no recorded lineage.
#'
#' @param conn A `datom_conn` object.
#' @param name Table name.
#' @param version Optional metadata_sha. If NULL, uses current version.
#' @return List of parent entries (each with source, table, version), or NULL.
#' @export
datom_get_parents <- function(conn, name, version = NULL) {
  .datom_validate_name(name)
  meta <- .datom_read_metadata(conn, name)

  if (!is.null(version)) {
    # Read versioned snapshot
    versioned_key <- .datom_build_s3_key(
      conn$prefix, name, ".metadata", paste0(version, ".json")
    )
    versioned_meta <- .datom_s3_read_json(conn, versioned_key)
    return(versioned_meta$parents)
  }

  meta$current$parents
}
```

**File:** Create in `R/query.R` or `R/read_write.R` (wherever lineage-related reads best fit).

### 4. Endpoint — DONE in datom 0.3.0, on the store and in `ref.json`
datomanager will route reads through S3 access points, which need an endpoint. datom 0.3.0
(s3-credential-function) gives each store component its own: `datom_store_s3(endpoint = )`; the
argument of `datom_get_conn()` it once had is removed. With governance attached, the data
location's `endpoint` comes from `ref.json`'s `current`, which datomanager writes, and the
connection follows `ref.json`'s whole location. Every client gets an explicit address
(`.datom_s3_client()`), so no ambient setting moves a request. A reader is told at connect when the
location is not standard AWS; a developer's writes stop until `project.yaml` agrees, which
`datom_repo_set_data_store()` records. What datomanager still needs from datom (an exported way to
read a connection's location and client, among others) is #160.

### 5. Reserved Namespace — CONVENTION ONLY

The S3 key prefix `{prefix}/datom/.access/` is reserved for datomanager. datom should not read, write, or delete keys under this prefix.

`datom_list()` already reads from `manifest.json` only, so this is safe by construction. Just document the convention in the spec's storage structure section.

**Verified (Phase 8, Chunk 4)**: Full audit confirms datom is safe:
- No R/ source file references `.access` in any S3 key construction
- All S3 operations are point-access (`put_object`, `get_object`, `head_object`) on explicit keys
- No `list_objects` or `delete_object` calls exist in package code
- `.datom_build_s3_key()` always inserts a `datom/` segment, structurally separating datom keys from `.access/`

Add to the S3 storage structure diagram:

```
bucket/
└── {optional_prefix}/
    └── datom/
        ├── .access/                    # Reserved for datomanager package
        │   └── (managed by datomanager)
        ├── .metadata/
        │   ├── routing.json
        │   ├── manifest.json
        │   └── migration_history.json
        ├── .redirect.json
        └── {table_name}/
            └── ...
```

### 6. Storage Utility Sharing — RECOMMENDED, NOT BLOCKING

datomanager will need S3 read/write capabilities. datom already has:

```
.datom_s3_exists()
.datom_s3_read_json()
.datom_s3_write_json()
.datom_s3_upload()
.datom_s3_download()
```

No action needed now. When datomanager is built, these can be accessed via `datom:::` or re-exported. Just keep these functions with clean interfaces (conn + key based) so they remain reusable.

---

## Table Type Convention

The `table_type` field maps directly to the entry path:

```
datom_sync()   → "imported"   (file on disk → parquet)
                 original_file_sha: populated (in version_history.json)
                 parents: null (always)

datom_write()  → "derived"    (data frame in memory → parquet)
                 original_file_sha: null (in version_history.json)
                 parents: list or null
```

"Derived" aligns with clinical data science convention (CDISC/ADaM) — anything that isn't a raw source extract. This includes joins, transformations, synthetic data, API pulls, and manually constructed tables.

`datom_write` should NOT accept `table_type = "imported"`. If data came from a file, it goes through `datom_sync`.

---

## Design Invariants (Do Not Break)

These properties are critical for datomanager integration:

1. **Three independent layers**: DATA (parquet + SHA) and METADATA (git-tracked JSON) are versioned and immutable once written. Access/routing is a separate mutable layer that does not affect versions.

2. **dispatch.json is method routing, not access routing**: datom's `dispatch.json` controls which R/Python function handles reads (e.g., "default" → `datom::datom_read`). Access routing (who can read what) is a completely separate concern owned by datomanager, stored in `.access/`.

3. **datom_conn exposes key fields**: `conn$project_name`, `conn$bucket`, `conn$prefix`, `conn$region`, `conn$role` must remain accessible as simple list fields. datomanager reads these to resolve access points and registry lookups.

4. **S3 utilities use conn-based interface**: All `.datom_s3_*` functions take `conn` as first argument and derive bucket/client from it. This means swapping the endpoint (via access points) works transparently.

5. **datom works fully without datomanager**: No conditional logic checking for datomanager. No optional imports. datom is complete on its own. datomanager wraps/intercepts from outside.

---

## Retroactive Access Management Adoption

Users can start with datom alone and add datomanager later. This works because:

- The registry maps roles to current tables — no historical context needed
- `datom_list()` shows all tables; domain owners group them into roles after the fact
- Tables with `parents: null` require manual role assignment (no auto-inheritance)
- Tables with `parents: [...]` get auto-inheritance via `access_compute_gates()`
- No metadata migration, no data movement, no version changes needed

The only cost of late adoption: older derived tables written without `parents` won't benefit from automatic gate inheritance. They still work — they just need manual role assignment.

---

## datomanager High-Level Architecture (For Context Only)

```
┌─────────────────────────────────────────────────────┐
│                   REGISTRY (a datom)                  │
│                                                      │
│   roles:   role → [source, table] mappings           │
│   grants:  user_identity → [role] mappings           │
│                                                      │
│   Lives in a dedicated governance bucket              │
└──────────────────────┬──────────────────────────────┘
                       │
          ┌────────────┼────────────┐
          ▼            ▼            ▼
   ┌────────────┐ ┌────────────┐ ┌────────────┐
   │ med-mm-001 │ │ med-mm-002 │ │ med-mm-xxx │
   │  (study)   │ │  (study)   │ │  (meta)    │
   │            │ │            │ │            │
   │ datom data  │ │ datom data  │ │ derived    │
   │ + .access/ │ │ + .access/ │ │ + .access/ │
   └────────────┘ └────────────┘ └────────────┘
```

**Enforcement model:**

- **Layer 1 (R-level, advisory):** datomanager checks registry before `datom_read()`. Bypassable if user calls S3 directly. Useful for development/exploration.
- **Layer 2 (Cloud IAM, enforced):** datomanager materializes registry into S3 access points and IAM policies. Unbypassable. Required for compliance/production.

Layer 1 ships first as datomanager MVP. Layer 2 adds cloud enforcement later.

---

## Access Resolution — Full Specification

This section describes how datomanager determines whether a user can read a given table. This is the core algorithm that makes access management work. It relies on three things that datom provides: **lineage** (parents in metadata), **connection context** (project_name, bucket), and **the registry** (roles and grants stored as datom tables in a governance bucket).

### Core Concepts

**Registry** — A governance data space (its own datom bucket) containing three tables:

```
ROLES TABLE: Maps roles to the specific tables they grant access to.
┌──────────────────────┬────────────┬──────────────────┐
│ role                 │ source     │ table            │
├──────────────────────┼────────────┼──────────────────┤
│ studyx_safety        │ study-x    │ ae_data          │
│ studyx_safety        │ study-x    │ dm_data          │
│ studyx_pk            │ study-x    │ pc_data          │
│ mm001_efficacy       │ med-mm-001 │ os_data          │
│ mm001_efficacy       │ med-mm-001 │ tumor_response   │
│ mm002_efficacy       │ med-mm-002 │ os_data          │
└──────────────────────┴────────────┴──────────────────┘

GRANTS TABLE: Maps users to the roles they hold.
┌──────────────────┬──────────────────────┐
│ user             │ role                 │
├──────────────────┼──────────────────────┤
│ sara@company.com │ studyx_safety        │
│ sara@company.com │ studyx_pk            │
│ sara@company.com │ mm001_efficacy       │
│ sara@company.com │ mm002_efficacy       │
│ john@company.com │ mm001_efficacy       │
└──────────────────┴──────────────────────┘

SOURCES TABLE: Maps project names to their bucket/prefix locations.
┌────────────┬──────────────┬─────────┐
│ source     │ bucket       │ prefix  │
├────────────┼──────────────┼─────────┤
│ study-x    │ bucket-x     │ trial/  │
│ med-mm-001 │ bucket-001   │ trial/  │
│ med-mm-002 │ bucket-002   │ trial/  │
│ med-mm-xxx │ bucket-xxx   │ meta/   │
└────────────┴──────────────┴─────────┘
```

A domain owner manages the roles for their own study. A governance admin manages cross-study grants. The sources table is populated when studies are registered in the governance system.

**Lineage** — Each derived table's metadata records its immediate parents. Only immediate parents — not grandparents or deeper ancestors. The access algorithm walks upward through the lineage to discover the full ancestor tree.

**Leaf tables** — Imported tables (from `datom_sync`) or derived tables with `parents: null`. These are the endpoints of the lineage walk — the original data sources whose access restrictions gate everything derived from them.

> **STALE MECHANICS.** Everything from here to the end of the optimization sections describes
> discovering leaf ancestors by traversing lineage hop by hop. datom has done this for you since
> Phase 20: `source_lineage` on each table is already the transitive leaf set, so step 1 collapses
> to a single read (see item 3a above). The **access semantics** below -- leaf-derived
> requirements, explicit overrides, role/grant comparison -- remain correct and are worth reading.
> The **traversal and its optimization ladder** are not.

### The Naive Walk Algorithm

This is the baseline approach. It is correct, simple, and sufficient for most workloads. Optimizations (described later) can be layered on top without changing the interface.

**When a user calls `datom_read(conn, "some_table")`**, datomanager runs `access_check()`:

```
access_check(acc, user, conn, table_name):

  STEP 1 — WALK LINEAGE UPWARD TO FIND ALL LEAF ANCESTORS

    Start at the requested table. Read its metadata to get parents.
    For each parent, read that parent's metadata to get its parents.
    Repeat until reaching tables with no parents (leaves).

    The walk is a depth-first traversal of the lineage DAG.
    It terminates at:
      - Imported tables (table_type: "imported")
      - Derived tables with parents: null (lineage not recorded)

    Collect all unique leaves into a set.

  STEP 2 — CHECK FOR EXPLICIT OVERRIDE

    Check if the requested table itself has an explicit entry in the
    roles table. If so, those roles are added to the required set.
    This allows domain owners to add restrictions beyond what lineage
    would imply (e.g., restricting a summary table even if the user
    can access the underlying data).

  STEP 3 — LOOK UP REQUIRED ROLES FOR EACH LEAF

    For every leaf in the set, query the roles table:
      "Which roles grant access to (leaf.source, leaf.table)?"
    
    Union all required roles into a single set: required_roles.

  STEP 4 — LOOK UP USER'S GRANTED ROLES

    Query the grants table:
      "Which roles does this user hold?"
    
    This gives: user_roles.

  STEP 5 — COMPARE

    missing = required_roles − user_roles

    If missing is empty → ALLOW the read.
    If missing is not empty → DENY with an informative error
      listing exactly which roles are missing.
```

### Worked Example: Within-Study Derivation

**Setup:** A single study with a two-layer derivation chain.

```
study-x (one bucket):

  ae_data   (imported, LEAF)        ← requires studyx_safety
  dm_data   (imported, LEAF)        ← requires studyx_safety
  pc_data   (imported, LEAF)        ← requires studyx_pk

  x         (derived from ae + dm)
  Y         (derived from x + pc)
```

The metadata looks like:

```json
// x metadata.json
{
  "table_type": "derived",
  "parents": [
    {"source": "study-x", "table": "ae_data", "version": "aaa111"},
    {"source": "study-x", "table": "dm_data", "version": "bbb222"}
  ]
}

// Y metadata.json
{
  "table_type": "derived",
  "parents": [
    {"source": "study-x", "table": "x", "version": "ccc333"},
    {"source": "study-x", "table": "pc_data", "version": "ddd444"}
  ]
}
```

**Sara reads Y. The walk proceeds:**

```
Y (derived)
├─ study-x:x (derived → keep walking)
│   ├─ study-x:ae_data (imported → LEAF ✓)
│   └─ study-x:dm_data (imported → LEAF ✓)
│
└─ study-x:pc_data (imported → LEAF ✓)

Leaves found: {ae_data, dm_data, pc_data}

Role lookup:
  ae_data  → studyx_safety
  dm_data  → studyx_safety  (deduplicates)
  pc_data  → studyx_pk

Required roles: {studyx_safety, studyx_pk}

Sara has: {studyx_safety, studyx_pk} → ALL PRESENT → ALLOW
```

**John reads Y:**

```
Same walk, same required roles: {studyx_safety, studyx_pk}

John has: {mm001_efficacy} → MISSING both → DENY

Error: "Access denied for Y. Missing roles: studyx_safety, studyx_pk"
```

**John reads x (not Y):**

```
x (derived)
├─ study-x:ae_data (LEAF)
└─ study-x:dm_data (LEAF)

Leaves: {ae_data, dm_data}
Required: {studyx_safety}
John has: {mm001_efficacy} → MISSING studyx_safety → DENY
```

### Worked Example: Cross-Study Derivation

**Setup:** A meta-analysis product draws from two studies, each with their own roles.

```
med-mm-001:  os_data (imported)     ← requires mm001_efficacy
med-mm-002:  os_data (imported)     ← requires mm002_efficacy
med-mm-xxx:  pooled_os (derived from both)
```

```json
// med-mm-xxx: pooled_os metadata.json
{
  "table_type": "derived",
  "parents": [
    {"source": "med-mm-001", "table": "os_data", "version": "abc123"},
    {"source": "med-mm-002", "table": "os_data", "version": "def456"}
  ]
}
```

**Sara reads pooled_os from med-mm-xxx:**

```
pooled_os (med-mm-xxx, derived)
├─ med-mm-001:os_data (imported → LEAF ✓)  [different bucket!]
└─ med-mm-002:os_data (imported → LEAF ✓)  [different bucket!]

Leaves: {med-mm-001:os_data, med-mm-002:os_data}

Required: {mm001_efficacy, mm002_efficacy}
Sara has both → ALLOW
```

**Cross-bucket metadata reads:** The lineage walk needs to read metadata from med-mm-001 and med-mm-002, which are in different buckets than med-mm-xxx. The `source` field in each parent entry is a `project_name`. datomanager uses the registry's SOURCES table to look up the bucket/prefix for each source, then constructs a temporary reader connection to fetch metadata:

```r
# Inside the lineage walker (pseudocode)
parent_conn <- datom_get_conn(
  bucket = sources_table[parent$source, "bucket"],
  prefix = sources_table[parent$source, "prefix"],
  project_name = parent$source
)
parent_parents <- datom_get_parents(parent_conn, parent$table, parent$version)
```

### Worked Example: Deep Mixed Derivation

**Setup:** Three layers deep, mixing within-study and cross-study lineage.

```
study-x:     ae + dm → x;  x + pc → Y
study-z:     ae → Z
med-mm-xxx:  Y + Z → final_table
```

**Sara reads final_table:**

```
final_table (med-mm-xxx, derived)
│
├─ study-x:Y (derived → keep walking)
│   ├─ study-x:x (derived → keep walking)
│   │   ├─ study-x:ae_data (LEAF ✓)
│   │   └─ study-x:dm_data (LEAF ✓)
│   └─ study-x:pc_data (LEAF ✓)
│
└─ study-z:Z (derived → keep walking)
    └─ study-z:ae_data (LEAF ✓)

Leaves: {study-x:ae_data, study-x:dm_data,
         study-x:pc_data, study-z:ae_data}

Required roles:
  study-x:ae_data  → studyx_safety
  study-x:dm_data  → studyx_safety  (dedup)
  study-x:pc_data  → studyx_pk
  study-z:ae_data  → studyz_safety

Required: {studyx_safety, studyx_pk, studyz_safety}
```

Three roles, across two studies, resolved from a three-layer lineage. The algorithm is the same at every depth.

### Why Walk to Leaves (Not Every Level)?

Access restrictions originate from the **source data** — patient records from specific trials. If you can access the raw ingredients, you can access anything derived from them. This matches clinical data intuition: the sensitivity lives in the original data, not in a summary statistic derived from it.

Checking every intermediate level would create confusing scenarios where a user has access to all inputs but not the output. The leaf-only approach avoids this.

**Exception: explicit overrides.** If a domain owner wants to restrict a specific derived table independently of its lineage (e.g., a table containing results under embargo), they add that table directly to the roles table. Step 2 of the algorithm catches this. The final required set becomes:

```
required_roles = (roles for leaf ancestors) ∪ (roles for this specific table if any)
```

### Performance: Naive Walk Cost

For the typical case (≤3 layers deep, ≤3 cross-study hops):

```
Metadata reads per hop:  1 (read parents from metadata.json)
Typical hops:            3-6 (for a 3-layer tree with branching)
Cost per read:           ~50ms per S3 GET
Total overhead:          ~150-300ms

For comparison:
  Reading the actual parquet:  200-2000ms (depending on size)
```

The naive walk adds ~150-300ms to a read that already takes 200-2000ms. Noticeable but not blocking. For the MVP, this is fine.

### Optimized Resolution: Session Cache

The naive walk is correct but redundant — the same user reading multiple tables from the same study will re-walk overlapping lineage paths and re-query the same registry data. Since roles and grants change infrequently, we can cache the resolved permission set and invalidate only when something changes.

**The key insight:** The registry is a datom, so it has a `metadata_sha` (version). If the registry version hasn't changed since the last resolution, the cached result is still valid. Checking the registry version is a single S3 HEAD request (~20ms).

**Cache structure:**

```
Session cache (in-memory R environment):

  Key:   {user, source (study), registry_version}
  Value: {allowed_tables, full_access_flag, resolved_roles}

  Example entry:
    user: "sara@company.com"
    source: "study-x"
    registry_version: "v47abc..."
    allowed_tables: ["ae_data", "dm_data", "pc_data", "x", "Y"]
    full_access: TRUE
    resolved_roles: ["studyx_safety", "studyx_pk"]
```

**Cached read flow:**

```
datom_read(conn, "Y")
  │
  ├─ Cache lookup: key = {sara, study-x, *}
  │   │
  │   ├─ CACHE MISS (first read of session):
  │   │   1. Fetch registry metadata_sha (1 HEAD request, ~20ms)
  │   │   2. Walk lineage for Y → find leaves → resolve roles
  │   │   3. Store result in cache keyed on registry version
  │   │   4. ALLOW or DENY based on resolution
  │   │
  │   ├─ CACHE HIT + VERSION MATCH:
  │   │   1. Fetch registry metadata_sha (1 HEAD request, ~20ms)
  │   │   2. Compare to cached version → MATCH
  │   │   3. Look up "Y" in cached allowed_tables → FOUND
  │   │   4. ALLOW (no tree walk, no registry query)
  │   │
  │   └─ CACHE HIT + VERSION STALE:
  │       1. Fetch registry metadata_sha → MISMATCH
  │       2. Invalidate cache for this source
  │       3. Re-resolve (full walk)
  │       4. Update cache
  │
  └─ datom_read proceeds with the data fetch
```

**Cost after cache warmup:** One HEAD request (~20ms) to verify registry version. No lineage walk. No registry query. This is negligible.

### Optimized Resolution: Full-Access Fast Path

In practice, each study has 3-5 roles and 100-300 tables. Many users (especially data developers) will hold ALL roles for their study. Once detected, the cache stores a blanket pass.

**How it works:**

```
During resolution, after collecting the user's roles for a study:

  all_study_roles = (all unique roles in registry where source = this study)
  user_study_roles = (user's roles that apply to this study)

  if user_study_roles ⊇ all_study_roles:
    Cache: full_access = TRUE for this study
    → All future reads from this study skip both lineage walk AND table lookup
```

**When does this trigger?** After Sara reads a handful of tables from study-x and the resolver discovers she has `studyx_safety` + `studyx_pk` (which are the only roles for study-x), it flips to full-access mode. Every subsequent read from study-x is instant.

**Invalidation:** Same as before — if registry version changes, the cache is invalidated and re-resolved. A new role added to the study would change the registry version, and Sara's next read would re-resolve (discovering whether she has the new role or not).

### Optimized Resolution: Precomputed Leaf Map

This optimization moves the lineage walk from read time to role-definition time. When a domain owner creates or updates a role via `access_create_role()` or `access_update_role()`, datomanager precomputes the leaf ancestors for every table in the role and stores the result:

```
ROLE_LEAVES TABLE (precomputed, stored in registry):
┌──────────────────┬─────────┬─────────────┬────────────┐
│ role             │ table   │ leaf_source │ leaf_table  │
├──────────────────┼─────────┼─────────────┼────────────┤
│ studyx_safety    │ x       │ study-x     │ ae_data    │
│ studyx_safety    │ x       │ study-x     │ dm_data    │
│ studyx_safety    │ Y       │ study-x     │ ae_data    │
│ studyx_safety    │ Y       │ study-x     │ dm_data    │
│ studyx_pk        │ Y       │ study-x     │ pc_data    │
└──────────────────┴─────────┴─────────────┴────────────┘
```

With this table, `access_check()` skips the lineage walk entirely — it looks up the precomputed leaves directly. The tradeoff: this table must be recomputed when lineage changes (new derived tables, updated parents). Since role definitions and table lineage change infrequently, this is a good tradeoff at scale.

**Recommendation:** Don't build this for Phase B (MVP). The session cache + full-access fast path covers 95%+ of reads. Add the precomputed leaf map in Phase C only if profiling shows the walk is a bottleneck.

### Optimization Summary

```
                         │ Network calls │ Lineage walk │ When to use
─────────────────────────┼───────────────┼──────────────┼──────────────
Naive walk               │ N per hop     │ Yes          │ Phase B (MVP)
Session cache            │ 1 HEAD        │ No           │ Phase B+
Full-access fast path    │ 1 HEAD        │ No           │ Phase B+
Precomputed leaf map     │ 0-1           │ No           │ Phase C (if needed)
```

The Phase B MVP ships with naive walk + session cache. This is correct, simple, and fast enough for ≤3-layer lineage with 100-300 tables per study.

---

**Read-time flow with datomanager (complete):**

```
datom_read(conn, "some_table")
  │
  ├─ datomanager intercepts (if loaded)
  │   │
  │   ├─ Check session cache
  │   │   ├─ Cache hit + version valid → ALLOW (no walk)
  │   │   ├─ Full-access flag set → ALLOW (no walk, no lookup)
  │   │   └─ Cache miss or stale → continue to resolution
  │   │
  │   ├─ Resolve: walk lineage → collect leaves → look up roles
  │   ├─ Compare user grants against required roles
  │   ├─ Update session cache with result
  │   ├─ If Layer 2 active: route to access-point endpoint
  │   │
  │   └─ ALLOW → datom_read proceeds
  │      DENY  → error with missing roles listed
  │
  └─ datom_read fetches data normally
```
