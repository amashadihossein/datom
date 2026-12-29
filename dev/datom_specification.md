# datom Package Specification

## Overview

Picture an analytical workflow built to derive specific insights from evolving data served as snapshots. Your dataset might consist of 50 or 100 different tables from which you create additional derived tables as your analysis requires. As these tables evolve and your transformation logic changes, ensuring that outputs remain trackable and reproducible for all collaborators becomes increasingly difficult. This scenario is familiar in clinical data science, where agility is key and reproducibility is paramount.

datom serves as a foundational building block for addressing this use case, leveraging only tools readily available to data scientists: git, GitHub, and cloud object storage. While initially supporting AWS S3 and local filesystem, datom is designed to be storage agnostic. Similarly, though we begin with an R implementation, the architecture supports future Python and other language implementations.

The package enables version-controlled data management by abstracting tables as code in git while storing actual data in cloud storage. For collections of tabular datasets that evolve over time, datom enables:

- Setting up cloud-based repositories
- Frequently syncing data with automatic versioning
- Tracking complete data lineage
- Accessing any historical version for reproducibility

The primary utility motivating datom is building version-tracked data products. A product layer built on datom (a new package, name still open; see #141) is planned to create, manage and give access to reproducible data products in clinical and scientific workflows. daapr and its packages (dpbuild, dpdeploy, dpi) are a separate, pins-based world: they stay untouched, run in parallel, and have no migration path to datom.

datom versions **two kinds of artifact**, and both live in one namespace keyed by name. A **table** is the tabular data described above. A **set** is a versioned, citable collection of pointers at exact versions of other artifacts, plus free-text labels -- so "product v47" is one string that resolves to the fifty inputs it was built from, each pinned. A set stores no data of its own and reading one requires access to the set's project only, which is what lets a fifty-member product be citable by someone entitled to none of its members. See "Set Identity = data_sha" for its identity regime and "Set Operations" for the verbs.

For quick route lookups across metadata, storage, governance, lineage, and access-control concerns, see `dev/datom_pathways.md`. The pathway map is a companion navigation aid: this specification remains the source of truth for schemas and algorithms, while the pathway map records the intended routes through those components.

---

## Design Principles

1. **Git as source of truth**: All metadata originates in git for version control
2. **Git + GitHub for the data repo are mandatory; governance is optional and on-demand**: Every datom project requires a data git repo with a remote (today: GitHub) and a storage backend for parquet bytes. The governance layer (portfolio register, dispatch routing, managed migration) is adopted on-demand via `datom_attach_gov()` -- typically when graduating to object storage or migrating data. The storage backend (`datom_store_s3`, `datom_store_local`, future GCS, etc.) controls only where parquet bytes live; it does **not** make git optional. Once gov is attached, it cannot be detached. There is still no "local-only / no-remote" mode for the data repo. Amended Phase 18, 2026-05-02 (supersedes the Phase-16 lock that required gov from day one).
3. **S3 metadata caching**: Metadata synced to S3 enables data reader access without GitHub
4. **Separated workflows**: Data developers need git + S3 access for writes; data readers need only S3 access for reads
5. **Content addressing**: SHA-based storage for efficient deduplication
6. **Explicit data reference**: Data location stored in `ref.json` at the governance store, resolved via `.datom_resolve_ref()` — single read, no recursion
7. **Two-store architecture**: Governance store (dispatch, ref, migration history) and data store (manifest, table data/metadata) can target different buckets
8. **Storage abstraction**: Business logic calls `.datom_storage_*()` dispatch functions; backend-specific code (`.datom_s3_*()`) is isolated behind a dispatch layer keyed on `conn$backend`
9. **Language agnostic**: Designed for R and Python implementations
10. **Storage agnostic**: S3 and local filesystem supported; extensible to other cloud providers
11. **One repo per project**: Each git repository manages a single project/prefix

---

## Versioning Model

### What Gets Versioned

datom distinguishes between **versioned content** and **tracked configuration**:

| Category | Files | Versioned? | Creates version_history entry? |
|----------|-------|------------|-------------------------------|
| **Data** | `{data_sha}.parquet` | Yes | Yes |
| **Metadata** | `metadata.json`, `{metadata_sha}.json` | Yes | Yes |
| **Configuration** | `dispatch.json`, `project.yaml`, `manifest.json` | No | No |

### The Three SHAs

Three hashes describe a table version, each answering a different question. A fourth, `original_file_sha`, records *file* provenance for imported tables and is not part of table identity.

| SHA | Question | Computed over |
|-----|----------|---------------|
| `data_sha` | Is this the same table content? | the table's values, canonically encoded (`datom-cv1`) |
| `metadata_sha` | Is this the same version? | the values of the table's semantic metadata (`datom-mv1`) |
| `parquet_sha` | Are the stored bytes intact? | the exact parquet object that was uploaded |

Introduced by issue [#72](https://github.com/amashadihossein/datom/issues/72) (spec `.kiro/specs/datom-cv1-identity/`), pre-`0.1.0`. See `vignette("design-version-shas")` for the user-facing treatment.

**A set answers the same three questions with two of the same names and one different one.** `data_sha` is the content hash of its payload under `datom-sv1` rather than `datom-cv1`, `metadata_sha` is the version exactly as it is for a table, and the integrity slot is **`document_sha`** -- the SHA-256 of the stored JSON payload's bytes -- because a set has no parquet object. The two integrity fields are never both present: which one a document carries follows the `kind` it declares.

| Artifact kind | Content identity | Version | Stored-byte integrity |
|---|---|---|---|
| table | `data_sha` (`datom-cv1`) | `metadata_sha` | `parquet_sha` |
| set | `data_sha` (`datom-sv1`) | `metadata_sha` | `document_sha` |

`hash_algo` records which regime produced `data_sha`, and **`kind` participates in `metadata_sha`**, so a table and a set can never share a version string even if their content hashes somehow agreed.

### Table Identity = data_sha (`datom-cv1`)

`data_sha` is a canonical hash of the table's **values**, not of its parquet serialization:

```
per column, in table column order:
  col_digest = sha256(utf8(type_tag) || utf8(column_name) || 0x00 || payload)

then:
  data_sha   = sha256("datom-cv1" || f64le(nrow) || f64le(ncol) ||
                      concat(col_digest_hex ...))
```

Computed by `.datom_canonical_hash()` (`R/utils-sha.R`), which returns `list(data_sha)`. It performs **zero I/O**, never coerces the container, and never invokes arrow.

**Why not the parquet bytes.** Pre-`datom-cv1`, `data_sha` was `digest::digest(file = <parquet>)`. Parquet bytes move with the *writer* -- an arrow upgrade or a different compression default produces different bytes for identical content -- so serialization-based identity minted spurious versions. Hashing values decouples identity from the serializer; the serializer's bytes are still hashed, as `parquet_sha`, for integrity rather than identity.

**Identity decisions** (each deliberate, all covered by tagged property tests):

- `logical` / `integer` / `double` unify: `1L` and `1` are the same number.
- Factor **levels** and **orderedness**, value **labels** (`haven_labelled`), and `POSIXct` **tzone** are not identity.
- All `NaN` payloads collapse to one canonical `NaN`; `-0` encodes as `+0`; `NA_real_` stays distinct from `NaN`.
- Doubles are hashed **bit-exact** -- no rounding, no tolerance (a tolerance makes identity non-transitive).
- Unicode NFC and NFD differ (no normalization; would require an ICU dependency and a permanent form choice).
- Row order and column order are **significant**, and nothing is sorted: sorting needs a collation order, which is locale-dependent. `.datom_compute_data_sha()` therefore takes **no** `sort_columns`/`sort_rows` parameters (removed pre-release).

The line is drawn at **platform non-determinism**, not at human-equivalence: differences a user cannot control are canonicalized; real, visible properties of the data are preserved.

**The table contract.** Hashing values requires a per-type encoding decision, so `datom-cv1` supports a defined set -- `logical`, `integer`, `double`, `character`, `factor`, `Date`/`IDate`, `POSIXct`, `difftime`/`hms`, `ITime`, `bit64::integer64`, and labelled vectors over those -- and refuses everything else. `R/hashable.R` holds the single classifier (`.datom_column_kind()`) and the single recourse source (`.datom_hash_recourse()`); the hash gate, the encoder dispatch, the exported checker `datom_check_hashable()`, and the vignette's recourse table all bind to them, so advice cannot drift from behavior. The refusal names every offending column in **one** abort, fires before any git/storage/manifest mutation, and therefore leaves no partial state.

**No column index -- metadata carries no per-column fingerprints.** The per-column digests are computed as the input to `data_sha` and then discarded. 0.1.1 and 0.1.2 persisted them as `column_hashes`; it was retired in [#119](https://github.com/amashadihossein/datom/issues/119), and **do not reintroduce it** (nor an opt-in switch for it) without revisiting these reasons:

- **Metadata is meant to be a data-free surface.** Names, dimensions, lineage and provenance let a collaborator or an AI assistant write analysis code against a table without seeing a value, and metadata lives in git, which is often shared more widely than storage. A per-column digest lets its holder confirm a guess about one column: a low-cardinality or constant column, a small table, a few rows appended to a version already seen, or equality of same-named columns across tables.
- **Little diff value.** Each digest covers every row, so appending rows -- the common change -- moves every entry. A future `datom_diff` (#73) downloads both versions and hashes them.
- **Residual, by necessity.** `data_sha`, `parquet_sha` and `original_file_sha` stay: they are the storage address and the integrity checks. Each confirms a guess only about the whole table at once. User `custom` metadata is stored as given.

The name stays on `.datom_metadata_excluded_fields`, marked retired, because existing files carry it: forgetting it would make the write-side vocabulary check refuse those repos, and would make carry-forward attach an old version's digests to new data. Kept known, it is dropped when the document is next rebuilt. Existing git history is not scrubbed.

**Cross-language scope.** Guaranteed within R + `renv` (pinned by golden vectors across the CI matrix). The algorithm is specified in bytes and is language-implementable: `dev/datom_cv1_reference.R` is a standalone base-R + `digest` reference the package is tested byte-for-byte against and doubles as that specification. Agreement from another language requires implementing it, not luck. Raw-file onboarding identity (`original_file_sha`) is already language-independent.

**Boundary: text -> double conversion is NOT portable.** `data_sha` is a portable identity of *doubles*; producing doubles from decimal text is a separate step outside the algorithm, and base R's is neither correctly rounded nor platform-independent. `R_strtod5()` (`src/main/util.c`) accumulates decimal digits into an `LDOUBLE` accumulator and scales by a power of ten built with repeated squaring; `LDOUBLE` is `long double` unless the build lacks it. The result is therefore a function of the platform's `long double` width, and `as.numeric()`, decimal literals, `scan()`, and `read.csv()` all share it.

**The variable is `long double` width, not architecture** -- Linux and macOS on the same arm64 chip fall on opposite sides:

| Build | `long double` | Decimal parsing |
|-------|---------------|-----------------|
| x86_64 (Linux / Windows / Intel mac) | 80-bit x87 extended | agrees with correct rounding on all inputs tested |
| aarch64 **Linux**, s390x, riscv64 | IEEE 128-bit quad | agrees |
| **Apple silicon macOS**, 32-bit ARM | same as `double` (53-bit) | **deviates** |
| any `--disable-long-double` build (CRAN noLD flavour) | forced to `double` | **deviates** |

Detect it at runtime with `.Machine$sizeof.longdouble` (`8` means no extra precision). This is documented, accepted R behaviour, not a bug: CRAN maintains the noLD check flavour precisely because results differ, and *Writing R Extensions* instructs authors to tolerate it. `?NumericConstants` promises only the grammar of numeric constants, never correct rounding.

**When deviation occurs.** Whenever `mantissa * 10^expn` cannot be produced by a single correctly-rounded operation at the platform's `LDOUBLE` precision -- i.e. the accumulated mantissa exceeds the significand, or `10^|expn|` is not exactly representable. `10^22` is the largest exactly-representable power of ten in a double and `10^23` the first that is not, which is exactly why a bare `1e-23` is the first one-digit value to drift on a 53-bit `LDOUBLE`. Longer mantissas drift at smaller exponents (`3.14159265358979e-9` is 1 ULP off; `1e300`/`1e-300` are 4). Short decimals (`0.1`, `1`, `1e15`) are exact because only one rounding occurs -- an emergent property, **not** a special fast path in the parser.

**x86_64 is a de facto, not a provable, reference.** Clinger (PLDI 1990) proves decimal->binary conversion cannot be solved in any fixed precision; correct rounding needs guard bits plus a bignum fallback for near-ties, which `R_strtod` does not have. So no `long double` width makes it provably correct -- 80-bit and 128-bit merely shrink the error set to (empirically) nothing on real data. Ground truth for verification is a bignum parser: CPython's `float()` (David Gay `strtod`) or `fast_float`.

**Mitigation, in order:** read via `arrow` (its CSV reader uses `fast_float`, correctly rounded and platform-independent by design) or store parquet (the doubles themselves -- no parsing at read time); else hold the ingesting platform fixed per table; for exact literals in code use C99 hex-float notation (`0x1.999999999999ap-4` is exactly `0.1`), which `?NumericConstants` documents and which is parse-exact everywhere. **`data.table::fread()` is not a fix** -- its own parser is also not correctly rounded and its errors differ from base R's, so the two can disagree on the same string. `readr`/`vroom` is unverified; do not assume either way.

**Consequence for tests:** golden fixtures must build values parse-exactly -- powers of two, `.Machine$double.xmax`/`xmin`, hex-float literals, or short decimals verified to agree -- and never from many-digit or extreme-exponent decimal literals. A `1e300` in a golden fixture made the golden platform-dependent and broke CI on the x86_64 jobs while passing on Apple silicon. Note this also makes CRAN's noLD flavour a third relevant configuration: a fixture that is parse-exact is safe there too, one that is not would fail there as well.

### Set Identity = data_sha (`datom-sv1`)

A **set** is datom's second artifact kind: a named, versioned, citable list of pointers at specific versions of other artifacts, plus text labels. It is a reference layer, not a data layer -- it stores no rectangle of its own, so nothing about it is tabular and none of `datom-cv1` applies to it. Everything else is the machinery a table write already uses: content addressing, version history, change detection, and the git-gates-storage write ordering.

**The payload is the content, so the payload is what identity hashes.** A set's `data_sha` is a hash of the parsed payload's data model -- its members and its labels -- under a sibling regime, `datom-sv1`:

```
h(x)       = sha256(x)

str(s)     = h( 0x01 || utf8(s) )
strset(v)  = h( 0x02 || concat( str(e) for e in sort(unique(utf8(v)), radix) ) )
map(m)     = h( 0x03 || concat( str(k) || strset(m[k]) for k in sort(keys(m), radix, by utf8(k)) ) )

member(x)  = h( 0x04 || map(x.id) || map(x.tags) )
set(p)     = h( 0x05 || map(p.tags) || concat( sort(unique( member(m) for m in p.members ), radix) ) )

data_sha   = h( 0x06 || utf8("datom-sv1") || set(payload) )
```

One marker byte per constructor, so a collision across two positions reduces to a SHA-256 collision:

| Marker | Position | Shape |
|---|---|---|
| `0x01` | string | UTF-8 bytes, never `NA` |
| `0x02` | string set | radix-sorted, deduped |
| `0x03` | map | radix-sorted keys; serves both a member's `id` and any tag map |
| `0x04` | member | `map(id) \|\| map(tags)` |
| `0x05` | set | `map(tags) \|\| concat(member digests, sorted + deduped)` |
| `0x06` | payload root | prefixed with `utf8("datom-sv1")` |

**No marker exists for a number, a boolean, or null**, because none of the three is in the payload grammar: every value position is a string or a set of strings, and absence is spelled by omitting the field rather than by writing `null`. `.datom_canonical_set_hash()` (`R/hashable-set.R`) computes it.

**Properties, each of which is a decision that can be undone by tidying.**

- **No serializer in the identity path.** The hash is a function of the parsed data model, so whatever formats the stored file is irrelevant. That is deliberate rather than incidental: stored-byte integrity is `document_sha`'s separate job, and identity must not share a dependency with it. This is the `datom-cv1` lesson applied to JSON -- there, hashing parquet bytes meant an arrow upgrade minted versions on content that had not moved.
- **No runtime type dispatch.** Every position's shape is fixed by where it sits, so the encoder never asks what type a value is and therefore cannot have an unhandled answer.
- **Every collection is sorted and deduped** -- tag keys, tag values, member digests -- with no carve-out, using C-locale byte order (`method = "radix"`) of the UTF-8 bytes, so the result depends neither on the locale nor on how a string's encoding is marked (a radix sort compares a Latin-1 string by its Latin-1 bytes, so the text is converted first). Consequences a caller can rely on: label order is not identity, a repeated label value is not identity, member order is not identity, and a member listed twice identically hashes as one member.
- **No Unicode normalization.** NFC and NFD spellings of the same-looking label are different labels. Normalization tables are versioned Unicode data, and nothing versioned belongs in an identity path.
- **No length prefixes and no numeric primitive.** Every intermediate is a fixed 32 bytes, so concatenation is already unambiguous. `datom-sv1` shares no numeric encoder with `datom-cv1`.

**The file's member order is not the hash's member order, and the difference is load-bearing.** The hash sorts member *digests*, which keeps the encoder ignorant of what an `id` looks like. The stored file sorts members by `project`, then `name`, then `version`, which is stable under an edit: with digest order, changing one member's label would relocate its entry and `git diff` would report a delete plus an insert instead of one changed field.

**The write canonicalizes; the read never does.** Every "same fact, two spellings" decision is made once, on the way in -- labels sorted and deduped, a one-element array and a bare string unified, a label key pointing at nothing removed entirely. The read parses and normalizes *representation* only (the three R shapes a JSON string array comes back as) and reshapes nothing. Two rules matter more than they look: an empty label map has its key **removed** rather than set to `null`, because `{}` and an absent map hash identically and nothing would ever fail; and tidying runs **before** validation, so the spellings nobody can reasonably care about are cleared and validation only ever reports genuine ambiguity.

**Cross-language scope, and the normative home.** `dev/datom_sv1_reference.R` is a standalone base-R + `digest` reference written against the encoding rather than against any emitter, with 44 self-tests and printed golden constants; the package is tested byte-for-byte against it on x86_64 and arm64, and `dev/check-spec.R` compares the rules above against every other copy of them so the four documents that carry the encoding cannot drift apart. Any change to a golden means the specification was violated and requires a conscious bump to `datom-sv2`.

### datom Version = metadata_sha

The datom version is the **metadata_sha**: a hash of the identity fields of a table's or set's
metadata document, `data_sha` among them. It identifies a (data, metadata) pair.

**Method `datom-mv1`** (from 0.3.0; issues #98 and #157). The id is computed from the parsed
**values** by fixed byte rules. No JSON text is in the path, so it does not depend on how a library
writes a number, and memory, the clone's file, storage and git give one id:

```
h(x)       = sha256(x)
str(s)     = h(0x01 || utf8(s))
num(x)     = h(0x02 || x as an IEEE-754 double, 8 bytes, little-endian)     -0 hashed as 0
bool(b)    = h(0x03 || 0x01 for true, 0x00 for false)
null       = h(0x04)
array(v)   = h(0x05 || concat(value(e) for e in v))                          order counts
object(m)  = h(0x06 || concat(str(k) || value(m[k]) for k in sort(keys(m))))  keys sorted by UTF-8 bytes
version id = lowercase hex of h(0x07 || utf8("datom-mv1") || object(identity fields))
```

A number is its double, so `1` and `1.0` are one number. `"a"` and `["a"]` differ, except in
`colnames`, where a lone name counts as a list of one. Text is not Unicode-normalised.
`dev/datom_mv1_reference.R` (with a Python copy) states the rules;
`tests/testthat/fixtures/mv1_vectors.json` pins 35 documents and their ids.

**Each document names its method** in `version_algo`:

| `version_algo` | How the id is computed |
|---|---|
| `"datom-mv1"` | the rules above |
| absent (written before 0.3.0) | SHA-256 of the `jsonlite::toJSON(auto_unbox = TRUE)` text of the byte-order-sorted identity fields, unchanged |
| anything else | error `datom_version_algo_unknown`; a write is refused before it writes anything |

A different id for the same values is a new method under a new name, and raises the writer floor.

**Identity fields** (`.datom_metadata_identity_fields`): `colnames`, `custom`, `data_sha`,
`hash_algo`, `kind`, `ncol`, `nrow`, `original_file_sha`, `parents`, `source_lineage`,
`table_type`. Fields are selected by name, so one this build does not know takes no part.

**Volatile fields excluded**: `created_at`, `datom_version`, `parquet_sha`, and `size_bytes` are not hashed.

- `created_at` / `datom_version` -- wall-clock and package facts.
- `parquet_sha` / `size_bytes` -- both move with the arrow version for identical logical content; including them would re-import serializer drift into identity, undoing the point of hashing values. Excluding `parquet_sha` is also what lets `datom_write()` assign it *after* `metadata_sha` is computed (its value is unknown until change detection).
- `column_hashes` -- retired, no longer written (see "No column index" above); it was never identity, so documents with and without it hash alike.
- `schema_version` / `version_algo` -- the document's format and method, not its content.

**Semantic, therefore included**: `original_file_sha` (a new source file is a new version of the table's provenance) and `hash_algo` (a new algorithm is a new identity regime).

**One version for one meaning.** A write records `parents` sorted by `source`, `table`, `version`
and `data_sha`, each once, and treats an empty `parents` or `metadata` as none.

**Custom metadata** (`custom`) holds plain values only: text, numbers, `TRUE`/`FALSE`, `Date` and
factor values (stored as text), and lists of these. Names are kept. Anything else is refused with
`datom_custom_value_unstorable`, naming the place. Numbers are written to the file exactly.

**Text** that R cannot turn into UTF-8 is refused by every write (`datom_text_not_utf8`); other
text is stored as given, whatever the session's locale.

**Routing is explicitly excluded** from version computation. Changing routing does not change any datom version.

### Git's Role

Git serves two distinct purposes:

| Purpose | Applies to | Git commits? | Affects datom version? |
|---------|------------|--------------|----------------------|
| **Version control** | Data + metadata | Yes | Yes |
| **Conflict resolution** | Routing + config | Yes | No |

All files live in one repo for simplicity, but:
- Data/metadata commits → create version_history.json entries
- Routing/config commits → tracked in git only (audit trail, multi-dev coordination)

### Example: Routing Change

```
Day 1:  datom_write() → version "xyz789" created
        git commit includes: metadata.json, version_history.json
        
Day 2:  Edit dispatch.json (add "cached" context)
        git commit includes: dispatch.json only
        
Result: datom version unchanged ("xyz789")
        git log shows both commits
        version_history.json unchanged
```

### Why This Separation?

- **Routing is operational**: "how to access" — applies to all versions
- **Data + metadata is content**: "what exists" — each version is immutable
- **Single repo simplicity**: git handles conflict resolution for everything
- **Clean versioning**: version identity not polluted by config changes

---

## User Types

| User Type | Description | Credentials Required |
|-----------|-------------|---------------------|
| **Data developers** | Create and update datasets, manage evolving clinical/scientific data | Storage credentials (AWS for S3, none for local) + GITHUB_PAT |
| **Data readers** | Consume versioned data for analysis, need reproducible access | Storage credentials (AWS for S3, none for local) |
| **Data products** | Analytical applications built on versioned datoms (via a product layer built on datom) | AWS credentials only |

Developer vs reader role is derived from the `github_pat` field on the `datom_store()` object. Users may source that value from `keyring`, `Sys.getenv("GITHUB_PAT")`, CI secrets, or another runtime secret store before constructing the store.

---

## Architecture

### Two Repositories: Governance + Data

datom uses **two separate git repositories**:

- **Governance repository** (one per organization/governance bucket): a thin git repo that tracks routing/governance metadata for *every* data project sharing the governance store. Per-project metadata lives at `projects/{project_name}/`. The governance repo is created once via `datom_init_gov()` and shared across all projects.
- **Data repository** (one per project): the per-project git repo containing table metadata, version history, and the project manifest. Created by `datom_init_repo()`.

Both repos are git-tracked and pushed to GitHub. They are cloned to **separate** local working directories (siblings by default, e.g. `study-001-data/` next to `acme-gov/`).

```
                ┌──────────────────────────────────────────┐
                │ Governance GitHub repo (acme-gov)         │
                │ Mirrors gov clone:                        │
                │   projects/STUDY_001/dispatch.json        │
                │   projects/STUDY_001/ref.json             │
                │   projects/STUDY_001/migration_history... │
                │   projects/STUDY_002/...                  │
                └──────────────────────────────────────────┘
                              ▲
                              │ git push/pull
                              │
   ┌─────────────────┐        │        ┌─────────────────┐
   │ Data GitHub repo │       │        │ Data GitHub repo │
   │  (study-001)     │       │        │  (study-002)     │
   │ Per-project      │       │        │ Per-project      │
   │ tables, manifest │       │        │ tables, manifest │
   └─────────────────┘        │        └─────────────────┘
```

### Storage Structure

**Governance Repository (git, on disk)**:
```
acme-gov/
├── README.md
├── projects/
│   ├── .gitkeep
│   ├── STUDY_001/
│   │   ├── dispatch.json             # Methods configuration (project-scoped)
│   │   ├── ref.json                  # Data location reference (project-scoped)
│   │   └── migration_history.json    # Audit trail of location changes
│   └── STUDY_002/
│       └── ...
└── .git/
```

**Data Repository (git, on disk — one per project)**:
```
study-001-data/
├── {table_name}/
│   ├── metadata.json             # Current metadata only
│   └── version_history.json      # Index: version -> SHA mappings
├── {set_name}/                    # A set: same shape, plus its payload
│   ├── set.json                  # The payload itself -- stable path, modified in place
│   ├── metadata.json
│   └── version_history.json
├── input_files/                   # Flat directory for source files (gitignored)
│   ├── customers.csv
│   └── orders.tsv
├── .datom/
│   ├── project.yaml              # Project configuration
│   └── manifest.json             # Repository catalog (project-scoped)
└── .gitignore
```

**A set's directory is a table's directory plus one file**, and the difference is where the content lives: a table's bytes are in storage only, while a set's payload is small, textual and diffable, so git carries it directly. In a `mode: product` repo the caller's own derivation code and `renv.lock` sit beside these directories and can be committed **in the same commit** as a set write (`include_paths`), which is what makes checking out a set version yield the data pointers plus what produced them.

**Note:** Contents of `input_files/` are gitignored. Only metadata tracked in git; actual data files stay local and sync to the data store as parquet. **`dispatch.json`, `ref.json`, and `migration_history.json` no longer live in the data repo** — they are owned by the governance repo at `projects/{project_name}/`.

**Cloud Storage — Governance Store**:
```
governance-bucket/
└── {optional_prefix}/
    └── datom/
        ├── .access/                          # Reserved for datomanager (do not touch)
        └── projects/
            ├── STUDY_001/
            │   ├── dispatch.json             # Mirrors gov repo
            │   ├── ref.json
            │   └── migration_history.json
            └── STUDY_002/
                └── ...
```

**Cloud Storage — Data Store** (per project):
```
data-bucket/
└── {optional_prefix}/
    └── datom/
        ├── .metadata/
        │   └── manifest.json          # Project manifest (mirrors data repo)
        ├── {table_name}/
        │   ├── {data_sha}.parquet     # Data files (content-addressed)
        │   └── .metadata/
        │       ├── metadata.json      # Current metadata
        │       ├── {metadata_sha}.json
        │       └── version_history.json
        └── {set_name}/
            ├── {data_sha}.json        # Set payloads (content-addressed)
            └── .metadata/
                ├── metadata.json
                ├── {metadata_sha}.json
                └── version_history.json
```

**One namespace, whatever the kind.** Storage keys are `{name}/...` for a table and a set alike, which is why a set and a table may not share a name: they would write the same objects and clobber each other. The payload's extension follows the kind -- `{data_sha}.parquet` or `{data_sha}.json` -- so a reader that knows an artifact's declared `kind` knows where its content is without probing.

**Local Filesystem Store** mirrors the cloud layout (same paths, on disk).

**Note:** Governance and data stores may be the same bucket+prefix or different ones. The two-store + two-repo split lets organizations keep routing/governance metadata centralized while per-project data and tables live in isolated buckets.

### Location Resolution

Data location is stored in `ref.json` in the governance repo at `projects/{project_name}/ref.json`. Resolution is **role-aware**:

```
datom_read(conn, "customers", ...)
        |
        v
1. Resolve ref.json from the governance store, for a developer as for a
   reader; a developer's governance clone only when storage cannot be read,
   with its own warning (writes then stop)
2. Take the whole location: current.type, root, prefix, region and endpoint
   (one record shape, `.datom_location_record()` / `.datom_location_same()`)
3. Read data from that location with the store's own credentials
```

**Post-migration**: `ref.json` may contain `previous` entries with sunset dates. The parser emits a deprecation warning when previous entries exist, alerting operators that old location cleanup is pending. No redirect chain — migration is a ref.json update + data copy + commit on the gov repo.

### Ref Resolution Lifecycle

Ref resolution runs at two points in the conn lifecycle:

**Conn time** (`datom_get_conn()` — both reader and developer roles, both backends):
1. Resolve `projects/{project_name}/ref.json` (role-aware: clone for developer, storage for reader).
2. Detect migration, comparing every location field (s3-credential-function, 0.3.0):
   - **Developer**: `ref.json` vs the clone's `project.yaml`, for every kind of store, a
     credentials-only one included. On a difference → pull the data repo, compare again; still
     different → **warn** (`datom_location_disagrees_at_connect`) and connect at `ref.json`'s
     location. Writes then stop until the three records agree (write time, below).
   - **Reader**: `ref.json` vs the store, only to decide whether the connection is rebuilt at
     `ref.json`'s location (with the store's keys or credential function) and whether to warn
     "data migrated".
   - A location from `ref.json` that is not standard AWS S3 (an endpoint, a local folder) gets a
     message at connect (`datom_location_from_governance`), and its address is checked as a
     store's is (`.datom_s3_check_address(source = "ref.json")`).
   - A developer's store is compared with `project.yaml` only when the store's own location is
     used (no governance, or `ref.json` unreadable).
3. Reachability check (`HeadBucket` for S3, `fs::dir_exists()` for local):
   - Reachable → proceed.
   - Unreachable + migrated → actionable error mentioning credentials/path after migration.
   - Unreachable + no migration → generic unreachable error.
4. **Ref failure at conn time is warn-only**: governance informs, it does not gate reads. If `ref.json` is unreadable, warn with details and proceed using `store$data` location. Data reachability is what gates access — not governance reachability.
5. **No governance component** → skip ref resolution entirely (backward compatible with pre-Phase 10 stores).

**Write time** (every write route, through `.datom_check_write_entry()`, before anything changes):
1. `.datom_check_location_agrees(conn)` re-reads `ref.json` from governance **storage** (no clone
   fallback) and the clone's `project.yaml`, and requires both to name the connection's location,
   on every field.
2. A disagreement stops the write (`datom_location_disagrees`), naming the fields, with two ways
   out: reconnect (pulls a real move), or approve a change made to `ref.json` alone with
   `datom_repo_set_data_store()`. So a change to governance alone cannot redirect a write.
3. `ref.json` unreadable stops the write (`datom_location_unverified`). No `conn$gov_root` → skip.
   Replaces `.datom_check_ref_current()`, which compared bucket and prefix on two routes only.

**Read time**: no ref re-check. Stale reads fail cleanly (404/403/missing file) → user rebuilds conn → self-healing. No silent corruption risk.

**Credentials vs location**: `ref.json` tells you *where* the data is, not *how to authenticate*. The user's `store$data` credentials are used against the ref-resolved location. For local backend, no credentials — just the path.

### Write Targeting: Data vs Governance

Every datom write is targeted at exactly one of the two repos. **Post gov-seam lift-out
(2026-06-20):** datom owns only data-side writes; gov-side writes (rows marked *datomanager*)
moved to the companion package.

| Operation                    | Data clone   | Gov clone    | Notes                                      |
|------------------------------|--------------|--------------|--------------------------------------------|
| `datom_write()`              | git + storage| —            | Tables, manifest, metadata.                |
| `datom_sync()` / batch       | git + storage| —            | Same as `datom_write()`, multi-table.      |
| `datom_init_repo()`          | git + storage| —            | Data-repo only; leaves the project a Solo_Project (no gov registration). |
| `datom_repo_attach_governance()` | git + storage| —        | Writes the data-side `governance.json` pointer (git canonical + storage mirror). Gov-repo registration is datomanager's `gov_attach()`. |
| `datom_repo_delete()`        | git (repo+clone)| —         | Deletes the data GitHub repo + local clone (not the caller-owned store root). |
| `datom_pull()`               | git only     | —            | Data clone only (no storage refresh — git is source of truth). Gov clone refresh is datomanager's `gov_pull()`. |
| `gov_sync_dispatch()` *(datomanager)* | —   | git + storage| Was `datom_sync_dispatch()`; data-only half retained as internal `.datom_sync_data_metadata()`. |
| `gov_init()` *(datomanager)* | —            | git + storage| Was `datom_init_gov()`. Creates the gov repo + skeleton. |
| `gov_decommission()` *(datomanager)* | git + storage| git + storage| Was `datom_decommission()`. Orchestrates `datom_repo_delete()` + `datom_storage_delete_prefix()`, then prunes gov. |

**Invariant**: data-side functions never touch the gov clone, and gov-side functions (now in
datomanager) never touch the data clone except through exported `datom_repo_*` / `datom_storage_*`
helpers. Tested via the data-side write purity audit.

---


## Metadata Schema

### metadata.json

Current state only — no history stored here:

```json
{
  "schema_version": 2,
  "kind": "table",
  "data_sha": "abc123...",
  "hash_algo": "datom-cv1",
  "version_algo": "datom-mv1",
  "parquet_sha": "9f10a2...",
  "table_type": "derived",
  "parents": [
    {"source": "med-mm-001", "table": "os_data", "version": "a3f8c1..."},
    {"source": "med-mm-002", "table": "os_data", "version": "b9e2d4..."}
  ],
  "source_lineage": [
    {"project": "raw-uploads", "table": "dm",  "version_sha": "d1e2f3..."},
    {"project": "raw-uploads", "table": "lb",  "version_sha": "a4b5c6..."},
    {"project": "med-mm-001", "table": "os_data", "version_sha": "a3f8c1..."}
  ],
  "size_bytes": 1048576,
  "nrow": 10000,
  "ncol": 15,
  "colnames": ["id", "name", "value"],
  "original_file_sha": "def456...",
  "original_format": "csv",
  "project": "STUDY_001",
  "created_at": "2024-01-15T10:30:00Z",
  "datom_version": "0.1.0",
  "custom": {
    "description": "Response table",
    "tags": ["Efficacy", "SDTM"]
  }
}
```

| Field | Description |
|-------|-------------|
| `schema_version` | Format of this document, so any build can say what shape it is holding. Absent means version 1, i.e. a document written before the field existed, which is tolerated and read as normal. A build meeting a **higher** number than it knows refuses the document and points at the upgrade, rather than reading a shape it does not understand and reporting the artifact as empty. Excluded from `metadata_sha`: a format bump must not re-mint a version for every artifact whose content stood still. Distinct from `datom_version`, which is provenance -- one format spans many releases, so neither field answers "which datom do I need?" on its own. |
| `kind` | Which kind of artifact this document describes: `"table"` here, `"set"` in a set's own document. **Identity** (participates in `metadata_sha`), so a table and a set can never share a version string. A document written before the field existed is read as `"table"`, which is what every such document described. It is not a parameter anywhere -- each builder stamps its own literal, because a table write and a set write reach different builders. |
| `data_sha` | Canonical `datom-cv1` hash of the table's **values** (not of the parquet file -- see "Table Identity = data_sha"). Doubles as the content address: `{table}/{data_sha}.parquet`. |
| `hash_algo` | Identity algorithm that produced `data_sha`. Always `"datom-cv1"` for tables written by this version. **Semantic** (participates in `metadata_sha`): a new algorithm is a new identity regime. |
| `version_algo` | The method that computes this document's version id: `"datom-mv1"`. Absent in a document written before 0.3.0. Not identity. See "datom Version = metadata_sha". |
| `parquet_sha` | SHA-256 of the stored parquet object's bytes. Integrity, **not** identity: verified on read before parsing; carried forward unchanged on a `metadata_only` write; reused (never overwritten) when a write reverts to content already in history. Excluded from `metadata_sha`, which is what allows `datom_write()` to set it after `metadata_sha` is computed. `null` for pre-`datom-cv1` metadata, in which case the read-time check is skipped rather than failed. |
| `column_hashes` | **Retired -- no longer written.** Per-column digests persisted by 0.1.1 and 0.1.2; still recognised so those files classify, and dropped when the document is next rebuilt. Never identity. See "No column index" under Table Identity for why it was removed. |
| `table_type` | `"imported"` (from source file via `datom_sync`) or `"derived"` (from data frame via `datom_write`) |
| `original_file_sha` | SHA-256 of the source file's bytes, for imported tables. Present in metadata **only when non-NULL** -- the derived path omits the field entirely rather than writing it as `null`. **Semantic** (participates in `metadata_sha`). Also recorded in the `version_history.json` entry and in `.datom/manifest.json`. |
| `parents` | Immediate parents only. For `"imported"` tables: always `null`. For `"derived"` tables: list of `{source, table, version, data_sha}` entries, or `null` if lineage not recorded. Each entry is a record produced by `datom_parent(conn, table, version)`: `source` = `conn$project_name` of the parent, `table` = table name, `version` = **metadata_sha** of the parent version, `data_sha` = authoritative content SHA of the parent's parquet file (resolved from the parent's own store at construction time). The metadata_sha is the direct S3 key for the parent's metadata snapshot: `{table}/.metadata/{version}.json`. Purpose: **traversal and retrieval** -- enables one-hop-at-a-time lineage walking and versioned reads without secondary lookups. See note below on the two-SHA design. |
| `source_lineage` | Transitive closure of all raw-source tables that contributed data to this table. A flat list of `{project, table, version_sha}` entries where `version_sha` is the **data_sha** (canonical content hash, which is also the storage address) of the raw source table. The data_sha is the direct S3 key for the source data: `{table}/{version_sha}.parquet`. Purpose: **content identity and permissioning** -- the data_sha is stable across metadata rewrites, making it the correct key for access policy registries. For `"imported"` tables: a single self-entry. For `"derived"` tables: **derived by `datom_write()` as the deduplicated union of the parents' captured `source_lineage` fields** via `datom_lineage_union()`; callers do not supply it. **Walker invariant**: tools that walk lineage must follow `parents`, never `source_lineage` -- `source_lineage` entries are terminal leaves and following them would infinite-loop on the self-entry. |
| `original_format` | Extension of the source file for an imported table (`"csv"`, `"parquet"`, ...). Present only when non-NULL. Recorded here as well as on the manifest row, which is what makes it survive a manifest rebuild -- it is otherwise the one fact a rebuild would lose. **Not identity**: classifying it as identity would have re-minted a version for every imported table in every repo, on content that had not moved. |
| `project` | The name of the project whose namespace this artifact was written into, read from the writing repo's own `.datom/project.yaml` rather than from a connection label -- two people can label the same repo differently, and a citation has to mean one thing. Present only when non-NULL. |
| `size_bytes` | Size of the parquet file in bytes |
| `nrow`, `ncol` | Table dimensions |
| `colnames` | Column names array |
| `created_at` | ISO timestamp of creation |
| `datom_version` | Version of datom that created this |
| `custom` | User-defined metadata (description, tags, etc.): plain values only, numbers kept exactly. Identity |

#### The Two-SHA Design: parents vs source_lineage

A derived table's metadata carries two different version identifiers for its parent tables. This is intentional -- they serve different workflows:

| Field | SHA type | Direct S3 key | Primary use case |
|-------|----------|---------------|------------------|
| `parents[].version` | metadata_sha | `{table}/.metadata/{sha}.json` | Traversal, versioned retrieval, lineage validation |
| `source_lineage[].version_sha` | data_sha | `{table}/{sha}.parquet` | Content identity, access policy checks |

**Why metadata_sha in `parents`**: The metadata snapshot file is keyed by metadata_sha. Traversal tools (e.g. `datom_get_lineage`, `datom_parent`) and versioned reads (`datom_read(version=...)`) need to open that file. Using metadata_sha avoids a secondary lookup -- one GET gives the full provenance record.

**Why data_sha in `source_lineage`**: Access policy registries (in datomanager) index permissions by `{project, table, data_sha}`. The data_sha is stable across metadata rewrites -- if the same raw bytes are re-ingested with a new message, the data_sha is unchanged and existing policy grants continue to apply without manual reauthorization. Using metadata_sha here would require re-granting access every time metadata changes, which is incorrect semantics.

**The `parents` bridge — `data_sha` added**: Recorded parent entries are now `{source, table, version, data_sha}`. The `data_sha` field bridges the two SHA types explicitly in the JSON: it is resolved from the parent's own store at `datom_parent()` construction time and makes the link between `parents[].version` (metadata_sha) and `source_lineage[].version_sha` (data_sha) self-documenting without a secondary lookup.

### {name}/set.json — a set's payload

A set's content is a JSON document of pointers plus labels. It is the file `data_sha` is computed over, and it is the only place a set's members and its user metadata live:

```json
{
  "tags": {
    "description": ["Q4 efficacy product"],
    "therapeutic_area": ["oncology"]
  },
  "members": [
    {
      "id": {"project": "study001", "name": "adsl", "kind": "table", "version": "aaa111..."},
      "tags": {"role": ["analysis"], "domain": ["ADaM"]}
    },
    {
      "id": {"project": "study001", "name": "dm", "kind": "table", "version": "bbb222..."}
    }
  ]
}
```

**The grammar is deliberately narrow.** Every value position is a string or an array of strings. There are no numbers, no booleans and no nulls anywhere: absence is spelled by omitting the field, which is why an untagged member has no `tags` key rather than an empty one. A member's `id` is the full four-part citation -- project, name, kind, version -- and the version is a `metadata_sha`, so a member pins one immutable version of one artifact. `tags` at either level are free-text labels; the set-level map describes the set, a member's map describes why that member is in it.

Two consequences of the grammar that surprise people, both of which are identity decisions from `datom-sv1` rather than storage details: the **same name may appear twice** at two different versions (a live table beside a deliberately frozen baseline), because the duplicate check keys on the whole `id`; and a member listed twice **identically** collapses to one entry silently, because a duplicate carries no information.

**Two paths, one payload, two addresses.** Git holds `{name}/set.json` at a stable path and modifies it in place, so git owns the history and a `git diff` between two versions is member-level. Storage holds the same bytes content-addressed at `{name}/{data_sha}.json`, so a reader with no clone can fetch an exact version. The git side is deliberately **not** content-addressed: every version would be a new file, and history would have to be read by listing filenames -- hand-maintaining what git already maintains.

**`document_sha` covers the bytes; `data_sha` covers the content.** The metadata document records the SHA-256 of the stored payload's bytes, and a read verifies it before parsing. It is not identity, and the two hashes catch different failures: `data_sha` answers "is this the same set", `document_sha` answers "are these the bytes that were stored". **A missing or empty `document_sha` is an error, not a skip** -- unlike `parquet_sha`, which tolerates absence because tables predate it, sets have recorded one since their first write, so the only document without one is a corrupt document.

The payload carries **no format number of its own**. It is pure content, and a format number in it would be content -- the declaration lives in the metadata document beside the hash that addresses the payload.

### metadata.json for a set

A set's per-artifact metadata is a collapsed version of a table's:

```json
{
  "schema_version": 2,
  "kind": "set",
  "data_sha": "5c9e21...",
  "hash_algo": "datom-sv1",
  "version_algo": "datom-mv1",
  "document_sha": "77af03...",
  "project": "STUDY_001",
  "created_at": "2024-01-15T10:30:00Z",
  "datom_version": "0.1.3"
}
```

Same meanings as the table document for every field it shares. What a table carries and a set **omits entirely** -- not writes as `null` -- is everything describing a rectangle (`nrow`, `ncol`, `colnames`), the provenance axis (`table_type`, `parents`, `source_lineage`), the stored-parquet facts (`parquet_sha`, `size_bytes`), and the user-metadata channel (`custom`). A set's members and its user metadata are both in the payload as labels, and no counter reads a set's byte size.

**Why no lineage on a set, ever.** A set is a citation, not a derivation: its members are recorded in the payload with their exact versions, and writing a set changes no member's lineage in either direction. Adding `parents` would claim a derivation relationship that does not exist and would make the same fact editable in two places.

**Omitted rather than nulled is a rule, not a preference.** `jsonlite` does not drop a `NULL` element, it writes `{}` -- so a field declared and left unpopulated passes a names-only check while carrying an empty object. That is why the write populates `document_sha` before the document is written, and why the tests assert on the written bytes rather than on the object in memory.

### version_history.json

Index mapping versions to data with full audit info. **metadata_sha serves as the datom version** — it uniquely identifies the (data, metadata) pair:

```json
[
  {
    "version": "xyz789...",
    "data_sha": "abc123...",
    "parquet_sha": "9f10a2...",
    "original_file_sha": "def456...",
    "timestamp": "2024-01-15T10:30:00Z",
    "author": "jane.doe@company.com",
    "commit_message": "Updated Q4 data",
    "commit_sha": "4f2a9c8..."
  }
]
```

| Field | Description |
|-------|-------------|
| `version` | metadata_sha — the datom version identifier. **Never appears twice** in a table's history (see the dedup guard below). |
| `data_sha` | Canonical `datom-cv1` content hash, which is also the storage address |
| `parquet_sha` | SHA-256 of the stored parquet object for this version. **Nullable** — absent for pre-`datom-cv1` entries. Powers version-pinned read integrity and the revert-to-older reuse scan (`.datom_lookup_history_parquet_sha()`), which is why the *history* must carry it and not only the current pointer. |
| `original_file_sha` | SHA-256 of the source file's bytes (CSV, TSV, etc.). **Nullable** — present for imported tables (`datom_sync`); absent for derived tables (`datom_write`). Enables ingest-side skip: `datom_sync_manifest()` compares each scanned file's SHA against the current value in `.datom/manifest.json`; a match reports `unchanged` and no parse, hash, upload, or commit occurs. The comparison is latest-only (not a scan of `version_history.json`), so a rollback to a previously-onboarded file re-imports it. Extending to a full-history lookup is proposed in #93. Since `datom-cv1` it is also recorded in `metadata.json` (semantic, so a new source file is a new version). |
| `timestamp` | ISO timestamp of creation |
| `author` | Git author (name or email) |
| `commit_message` | Descriptive message for this version |
| `notes` | Optional array of objects, each with a `text` string, shown by `datom_read()` for every entry on the data file read (see `datom_read()`). Not part of any identity; nothing in datom writes it yet, and a later write keeps it. |
| `commit_sha` | The commit that produced this version. **Present in the storage copy only** -- see below. **Derived, never authored**: no public verb accepts one. Nullable, for a version whose producing commit cannot be identified. |

**Note:** A single data_sha may appear with multiple versions if metadata was updated without data changes.

**Full-history dedup guard.** `.datom_write_metadata_local()` appends an entry only when its `metadata_sha` appears **nowhere** in the existing history (`purrr::some()`, O(history) with early exit); `metadata.json` (the current pointer) is written regardless. A latest-entry-only guard was insufficient: re-syncing an older file whose content matches produces a `metadata_sha` already present but not most-recent, which would append a duplicate `version` and make a later `datom_read(version = ...)` report the SHA as ambiguous. Guarantee: `version_history.json` never contains two entries with the same `version`.

**Note:** `data_sha` in each entry is the only cheap reverse-lookup path from a content address back to its version history (data_sha → all metadata_shas that reference it). Removing this field would make that direction O(n) over all metadata snapshots. Do not drop it.

#### `commit_sha`: why the two copies of this file differ on purpose

Every version records the commit that produced it, and **only the copy in storage carries it**. The clone's tracked copy cannot: that file is committed *inside* the commit that would name it, so a value written there would have to predict its own commit id. The asymmetry is therefore structural, not an oversight, and it is the right way round -- the field exists for the reader who has no clone, and a developer with one can always run `git log`.

**Derived, never authored.** No public verb accepts a `commit_sha`. The write path already holds the commit it just made and hands it over; anything missing is recomputed from git history by rehashing each committed `metadata.json` and taking the **oldest** commit whose content reproduces that version. Deriving is required rather than preferred: the reason an older build stripping the field is tolerable at all is that the value can always be worked out again, which is only true if something works it out. Three functions upload this file and all three go through one helper (`R/version-commit.R`) that keeps what storage already holds and derives only what is missing -- before that, the busiest of them uploaded the clone's copy wholesale, so the second ordinary write erased the first version's commit id.

**What it means, stated so it is not reported as a bug.** A version identifies content, not code. Refactor a build script, re-run it, get identical data, and nothing new is minted -- so the recorded commit still points at an earlier one that does not contain the code you just wrote. The field names a commit that provably produces that version, not every commit that could.

`datom_history()` surfaces it as a `commit_sha` column, because the stored copy exists for the reader with no clone and that verb is their only route to it. When a version's link genuinely cannot be recovered -- storage unreachable or its copy unparseable, and git unable to supply it either -- the write says which versions lost it rather than replacing the file in silence.

**Why the version itself is still `metadata_sha`, not the commit.** A data change necessarily changes the commit, but a commit change does not necessarily change the data, so the commit is a strictly finer identifier than content. Making it the version would mint a new one for a comment typo, which is precisely what a citable artifact must not do. The commit is recorded as provenance beside a content-derived version instead.

### ref.json

Always present at the governance store, created by `datom_init_repo()`. Stores the authoritative data location:

S3 backend:
```json
{
  "current": {
    "type": "s3",
    "root": "study-bucket",
    "prefix": "trial/",
    "region": "us-east-1"
  }
}
```
From 0.3.0 `current` may also carry `endpoint`, the address of an S3-compatible service;
`project.yaml`'s `storage.data` has the same fields. An older datom ignores it and goes to
standard AWS, which the writer floor below stops for writes but not for reads.

Local backend:
```json
{
  "current": {
    "type": "local",
    "root": "/data/storage",
    "prefix": null
  }
}
```

Post-migration, may contain `previous` entries:

```json
{
  "current": {
    "type": "s3",
    "root": "bucket-B",
    "prefix": "proj/",
    "region": "us-east-1"
  },
  "previous": [
    {
      "type": "s3",
      "root": "bucket-A",
      "prefix": "proj/",
      "region": "us-east-1",
      "sunset_date": "2025-01-01"
    }
  ]
}
```

`.datom_resolve_ref()` reads `ref.json` from the governance store and returns the `current` data location. When `previous` entries exist, it emits a deprecation warning.

---

### .datom/governance.json (data clone + data storage mirror)

Present when governance is attached to a project. **Post gov-seam lift-out:** written by
`datom_repo_attach_governance()` (the exported data-side helper that `datomanager::gov_attach()`
calls). It is no longer written by `datom_init_repo()` (now solo-only) or the removed
`datom_attach_gov()`. Removed on teardown via `datom_storage_delete_prefix()` (storage mirror)
+ `datom_repo_delete()` (the git copy vanishes with the repo).

**Two locations:**
- Git copy (canonical): `{data_clone}/.datom/governance.json`
- Storage mirror (derived): `{prefix}/datom/.metadata/governance.json` at the data store

The storage mirror allows readers who do not have the data clone to discover that governance is attached and find the governance store without being told explicitly.

**Schema:**
```json
{
  "gov_repo_url": "https://github.com/acme/datom-gov.git",
  "gov_storage": {
    "type": "s3",
    "root": "acme-gov",
    "prefix": null,
    "region": "us-east-1"
  },
  "attached_at": "2026-05-23T14:00:00Z"
}
```

**Invariants:**
- Never contains credentials, `gov_local_path`, or per-machine state.
- Git copy is canonical. The storage mirror is always derived from it (same write step as `manifest.json`).
- Deleted on teardown: storage mirror via `datom_storage_delete_prefix()`; git copy with the repo via `datom_repo_delete()` (governed teardown orchestrated by `datomanager::gov_decommission()`).
- `.datom_sync_governance_json(conn)` repairs a missing or stale storage mirror from the git copy.

**Discovery at connection time:**
- Developer path: reads from local git clone (`.datom_read_governance_json_local()`).
- Reader path: if no governance store is supplied, probes data storage mirror (`.datom_storage_read_governance_json()`). If present, warns that credentials-only data-first is stale-migration-prone and echoes `gov_repo_url`.

---

## Schema Evolution and Forward Compatibility

The guarantee this exists to protect: **code that worked once keeps working.** A pinned analysis must not stop reading a repo because somebody else upgraded datom.

This section is the contract as a user meets it -- what datom refuses, what it tolerates, and what it promises about a field it has never seen. The contributor-facing form of the same rules, written as instructions for whoever adds a field next, is in `.github/copilot-instructions.md` under the same heading. Both must move together.

### Reading and writing are separate guarantees, and only one survives an addition

An older **reader** never asks for a field it does not know, so a field added to a document is invisible to it. An older **writer** recomputes identity before writing, so any field it cannot account for makes it disagree with the recorded version -- which is why datom **refuses** such a writer rather than letting it mint versions on content that did not move. So "additive changes are free" is true only for readers, and the accepted cost is stated plainly: **a release that adds any field to a datom-owned document forces a fleet-wide writer upgrade**, cosmetic additions included. That is deliberate. Writes are infrequent and done by few people, and a false refusal costs one person an install while a miss costs corrupted data.

Nothing can be retrofitted into a build that is already installed and locked in an `renv.lock`, which is why a "converter for old readers" is not buildable -- the converter would have to ship inside the build that predates the change.

### The two refusal mechanisms, which are complementary and neither of which is sufficient alone

Describing either one on its own oversells it, so they are always described together.

| Change | Caught by |
|---|---|
| field added | **the vocabulary check** -- the format number does not move |
| field renamed | the vocabulary check, and the number too |
| field removed | **the number** -- the old name is still in an append-only vocabulary, so nothing looks unrecognised |
| type or meaning change | **the number** -- no new name appears |
| container restructured | **the number** -- no new name appears |
| policy block for a non-format reason | **the writer floor** only |

**The vocabulary check** inspects the top-level keys of each datom-owned document before writing and refuses if it meets one it cannot classify -- neither in the identity list nor on the documented excluded list. It is evidence-based, so it needs no configuration and no network, and `custom` is opaque and classified as a whole. It is the primary mechanism rather than the declared floor for one reason: **it cannot be forgotten.** A floor protects a repo only if somebody remembers to raise it.

**The vocabulary list is append-only, and that discipline is what the rest rests on.** Never stop recognising a name that has ever existed, including names no longer written; retire by marking, never by deleting. A build that forgets a name meets an *older* document, fails to classify a key it should know, and refuses it -- blocking the upgrade direction, which is the one direction that must always work.

**`schema_version` is the alarm, not the mechanism.** It exists for the case where a break could not be avoided. It is **stamped always** -- it costs nothing, because the field is in the identity exclusion set, so stamping mints no version -- and **incremented only when a change would break a reader**: renaming a field, moving it to a different parent, removing one, changing what it means or its type, restructuring a container. Adding a field is not a break, and incrementing on an addition refuses a reader that could have read the file perfectly well. Classify by effect on a reader, not by the shape of the edit.

### Which files may break, and which may never

| File | May break? | Why |
|---|---|---|
| `.metadata/manifest.json` | **yes**, with a hatch | **Derived.** Every fact in it also lives in per-artifact metadata or the storage listing, so a build that cannot read it can rebuild one. |
| `{name}/.metadata/metadata.json` | **never** | **Source of truth.** Nothing can rebuild it, and a legacy-shaped copy hashes differently from the recorded version, so a compatibility copy there would make older writers mint a version on every run. |

That difference is why the reader's response is per-file: a too-new **manifest** makes a reader warn and rebuild from storage; a too-new **per-artifact** document makes a reader refuse. Writers refuse in both cases. **The same evidence, opposite responses** -- reads limp, writes stop -- and it is not an inconsistency to be tidied away. A reader that limps still answers the question it was asked; a writer that limps produces a file nobody agreed on.

Do not freeze the manifest's number to "simplify" this: a frozen number cannot tell a truncated manifest from a future-shaped one, because both present with the expected key missing.

### Where a write is permitted at all, an unrecognised field survives it

A build that meets a top-level field it cannot place **preserves** it rather than rebuilding the document without it. This holds at four levels: per-artifact metadata, manifest entries, the manifest's top level, and version-history entries. The reason is information loss rather than version churn -- churn settles either way, because a build that deletes a field agrees with itself on its next run.

Two of the four need no code, because those documents are read, edited and written back rather than rebuilt from a field list. They are tested anyway: a refactor to rebuilding would end the guarantee without failing anything else.

**Only unplaceable fields are carried.** A field datom *does* know still disappears when the write does not set it -- which is what stops a stale "this came from a CSV" claim outliving the version it described.

**Classify a field when you start writing it, never earlier.** Classifying a name ahead of the code that produces it looks like tidy preparation and quietly costs the field its protection: carry-forward rescues only names a build cannot place, so a name already on a list is invisible to it. A document arriving from a newer datom with that field would then lose it on rewrite -- silently, if the name sits on the not-identity list, because no version moves to signal the loss.

### A refusal leaves no partial state

Every forward-compatibility check runs before any hashing, any local file write, and any commit. Aborting mid-pipeline would leave a half-finished write, which is worse than the disagreement being prevented.

### Enforcement begins at 0.2.0, and earlier writers cannot be stopped

Stated separately from the mechanisms, because "an older build writing into a newer repo" hides the distinction that matters: **0.1.0 to 0.1.2 have no schema check, no vocabulary check and no floor read, and none of the three can be added to a build that has shipped.** Every write-side refusal described above therefore binds builds from **0.2.0 forward only. For 0.1.0 to 0.1.2 the remedy is a release note, not engineering.** The one lever that would make them fail loudly -- relocating the manifest so their existing "could not read manifest" abort fires -- costs a storage-layout change and two filenames carried forever, which is not worth it for a population that is the team.

`schema_version` is the **contract** and `datom_version` is **provenance**, and one format spans many releases -- so neither field answers the only question a refusal message raises, which is *which datom do I need?* That mapping is published separately and is tracked in [#103](https://github.com/amashadihossein/datom/issues/103).
### The writer floor is set from 0.3.0
`min_writer_version` in `.datom/project.yaml` names the oldest datom a repo accepts writes from.
0.2.0 shipped the check; from 0.3.0 datom sets the field (s3-credential-function):
- **Fixed number**, `.datom_min_writer_version <- "0.3.0"`, raised only by the owner for a real
  incompatibility, with `DESCRIPTION`'s `Version` raised in the same change.
- **Raised only in a command's own commit**: `datom_init_repo()` writes it; `datom_write()`,
  `datom_write_set()` (and so `datom_sync()`) and `datom_repo_set_data_store()` raise an absent
  or lower floor; nothing lowers one. A write stopped after raising it and before its commit
  leaves the edit, which every pull puts back, saying so (`.datom_reset_floor_leftover()`).
- **Checked after a pull at the start of every command that commits or pushes**: the write
  routes, and now `datom_repo_set_data_store()`, `datom_repo_attach_governance()`,
  `datom_repo_commit()` and `datom_repo_push()` (`.datom_writer_floor_gate()`;
  `datom_repo_commit(push = FALSE)` without the pull). No re-check at the push: a write already
  running when the floor rises lands.
- **Who it stops**: 0.3.0 and later at their next command. 0.2.0 checks a copy taken at connect,
  in its writes only, so a session already connected keeps writing and its `datom_repo_*`
  commands are never stopped. 0.1.0 to 0.1.2 never read it. Readers are never checked.

---

## Store Objects

Store objects bundle storage configuration + credentials, replacing scattered `bucket`/`prefix`/`region` params and env-var conventions.

### `datom_store_s3()` — Component Constructor

```r
datom_store_s3(
  bucket,
  prefix = NULL,
  region = "us-east-1",
  access_key,
  secret_key,
  session_token = NULL,
  validate = TRUE,
  endpoint = NULL,
  credentials = NULL
)
```
Creates a single S3 storage component (used for governance or data). When `validate = TRUE`, runs `HeadBucket` to verify credentials and bucket access. Returns `datom_store_s3` S3 class with `type = "s3"`.

**Two credential forms** (s3-credential-function, 0.3.0): `credentials`, a function taking no
arguments and returning `access_key`, `secret_key`, and optionally `session_token` and
`expiration`; or the keys themselves. Never both, never neither
(`datom_store_credentials_form`).
- **Function form**: the store and the connection hold the function and an id, never a key. The
  keys and their expiry live only in `.datom_cred_registry`, an environment in the namespace,
  which no saved session or object writes. The function is first called by the bucket check
  (`validate = TRUE`) or the first request, and again before any request once 15 minutes or
  less are left. Its failure is `datom_credentials_failed`, an unusable result
  `datom_credentials_invalid`, both `datom_credentials_error`, and no handler rewords one
  (`.datom_pass_credentials()`, first line of every catch-all that can reach the function).
- **Keys form**: unchanged; held in the store and the connection.
- **One client accessor**: every request gets its client from `.datom_s3_get_client(conn)`, which
  for the function form builds one per request through `.datom_s3_client()`, the one place a
  paws client is built, with no expiry given to paws. Nothing else reads `conn$client`.
- **Nothing ambient**: requests are signed only with the store's credentials and sent only to an
  explicit address: `endpoint`, or `https://s3.<region>.amazonaws.com` for a standard region.
  `AWS_ENDPOINT_URL*` set with no endpoint, and a region with no standard address, stop the
  store (`.datom_s3_check_address()`). The endpoint moved here from `datom_get_conn()`.

### `datom_store_s3_creds()` — Credentials-Only S3 Component

```r
datom_store_s3_creds(
  access_key,
  secret_key,
  session_token = NULL,
  credentials = NULL
)
```
Takes the same two credential forms; the function is first called at the first request, since
there is no bucket to check. No `endpoint`: the whole location, endpoint included, comes from
`ref.json`.

An S3 component that carries credentials only -- no `bucket`, `prefix`, or `region`. The data location is resolved at connection time from `ref.json` in the governance store. Must be paired with a governance component in `datom_store()`.

Typical use: a reader connecting to a gov-attached project without needing to know the data bucket. The governance store holds the authoritative location in `ref.json`.

```r
store <- datom_store(
  governance = datom_store_s3(bucket = "acme-gov", ...),
  data       = datom_store_s3_creds(access_key = "...", secret_key = "...")
)
conn <- datom_get_conn(store = store, project_name = "my_study")
# conn$root / conn$prefix / conn$region populated from ref.json
```

Returns `datom_store_s3_creds` S3 class. `.datom_store_root()` returns NULL; `.datom_store_backend()` returns `"s3"`.

### `datom_store_local()` — Local Filesystem Component Constructor

```r
datom_store_local(
  path,
  prefix = NULL,
  validate = TRUE
)
```

Creates a local filesystem storage component. `path` is the root directory (analogous to S3 bucket). When `validate = TRUE`, checks that the directory exists and is writable. Returns `datom_store_local` S3 class with fields `$path` (normalized absolute path), `$prefix`, `$validated`.

No credentials needed — filesystem permissions are implicit.

Future backends (`datom_store_gcs()`, `datom_store_azure()`) will have their own constructors.

### `datom_store()` — Composite Constructor

```r
datom_store(
  governance,
  data,
  github_pat = NULL,
  data_repo_url = NULL,
  gov_repo_url = NULL,
  gov_local_path = NULL,
  github_org = NULL,
  validate = TRUE
)
```

Bundles governance + data store components with git config:
- `github_pat` present → `role = "developer"`; absent → `role = "reader"`
- `data_repo_url`: existing GitHub data repo URL (mutually exclusive with `create_repo` in `datom_init_repo()`)
- `gov_repo_url`: existing GitHub governance repo URL
- `gov_local_path`: override for local governance clone directory (default: `basename(gov_repo_url)` sibling of data repo)
- `github_org`: for org repo creation; NULL → personal repo
- When `validate = TRUE` and `github_pat` provided, validates PAT via `GET /user`

### `.datom_create_github_repo()` — GitHub Repo Creation

Creates GitHub repos via REST API (`httr2`). Safety: existing+empty → reuse, existing+content → abort before local side effects.

---

## API Reference

### Repository Management (Data Developers)

#### datom_init_gov() — RELOCATED to datomanager (gov-seam-liftout, 2026-06-20)

> Removed from datom. The gov-repo bootstrap is now `datomanager::gov_init()`. The signature
> and behaviour below are retained as the **port contract** the companion reimplements.

```r
datom_init_gov(
  gov_store,
  gov_repo_url = NULL,
  gov_local_path = NULL,
  create_repo = FALSE,
  repo_name = NULL,
  github_pat = NULL,
  github_org = NULL,
  private = TRUE
)
```

One-time bootstrap of the **governance repository** for an organization (or any group sharing a governance store). Run once per governance bucket; all subsequent `datom_init_repo()` calls reuse the resulting gov repo.

- `gov_store`: a single `datom_store_s3()` or `datom_store_local()` component (the governance side of `datom_store()`).
- `create_repo = TRUE`: provisions a new GitHub repo via REST API. Mutually exclusive with `gov_repo_url`.
- `gov_repo_url`: URL of an existing (empty) governance GitHub repo to adopt.
- `gov_local_path`: working directory for the gov clone. Defaults to `basename(repo_url)` next to the user's current directory.
- `private = TRUE`: governance repos default to private — they enumerate every project in the org.

Side effects:
1. Validates credentials and reachability of `gov_store`.
2. Creates GitHub repo (if `create_repo = TRUE`) or validates the existing one is empty.
3. `git2r::clone()` to `gov_local_path`, scaffolds `README.md` + `projects/.gitkeep`, commits, pushes.
4. Uploads the empty `projects/` skeleton to gov storage.

Returns: the gov repo URL (string), suitable to feed into `datom_store(gov_repo_url = ...)`.

#### datom_init_repo()

```r
datom_init_repo(
  path = ".",
  project_name,
  store,
  create_repo = FALSE,
  repo_name = project_name,
  max_file_size_gb = 1000,
  git_ignore = c(...),
  mode = NULL,
  set = NULL,
  publish_branch = "main",
  .force = FALSE
)
```

One-time setup for data developers. After the gov-seam lift-out, `datom_init_repo()`
initializes **only the data repo** and leaves the project a Solo_Project (no governance
attached). Governance is attached later via `datomanager::gov_attach()` (which calls
`datom_repo_attach_governance()` for the data-side pointer write).

- `store`: composite `datom_store()` with a data component (and optionally a governance
  component, which is **ignored for registration** — init never writes gov state).
- `create_repo = TRUE`: auto-creates the **data** GitHub repo via API from `repo_name` (normalized: lowercase, underscores -> hyphens).
- `repo_name`: defaults to `project_name`; allows custom GitHub repo name.
- **Validation-first**: all store/repo validation happens before any filesystem or git side effects.
- Creates data folder structure, initializes git with remote.
- Creates `.datom/project.yaml` with the data storage config (no governance coordinates).
- Creates `.datom/manifest.json` with `project_name` at the top level.
- `publish_branch` (#156, 0.3.0): the one branch whose work is written to storage. Checked by
  `.datom_is_branch_name()` before anything is created (git2r checks no name), recorded in
  `project.yaml`, and used for the clone (`git2r::init(branch = )`) and for a folder remote:
  one init creates is made on it, and an existing empty one has its HEAD pointed at it, so a
  fresh `datom_clone()` checks it out. "Empty" means no references, never `git2r::is_empty()`,
  which depends on HEAD's name.
- Pushes initial commit to the data git remote, then uploads manifest to data storage.
- **No gov interaction**: does not bootstrap a gov clone, does not write
  `projects/{name}/*.json`, does not write `.datom/governance.json`, performs no gov
  namespace check. A `store$governance` component, if present, is silently ignored for
  registration purposes.

Returns: Invisible TRUE on success. Cleans up the data clone on failure (best-effort).

#### datom_repo_attach_governance()

```r
datom_repo_attach_governance(conn, gov_repo_url, gov_store, message = NULL)
```

Added in the gov-seam lift-out (C4 gap-closer). Writes the **data-side** half of the
bidirectional governance pointer: `.datom/governance.json` in the data clone (git canonical),
commits + pushes the data repo, then mirrors to `{prefix}/datom/.metadata/governance.json` in
data storage (a failed mirror warns but does not abort — the git copy is canonical).

This is the only C4-compliant way for `datomanager::gov_attach()` to record the data->gov
pointer, since datomanager may mutate the data repo only through an exported `datom_repo_*`
helper. The gov-repo registration (writing `ref.json`/`dispatch.json` to the gov repo) is
datomanager's responsibility.

Guards (abort before any write): non-developer conn, NULL `conn$path`, empty/invalid
`gov_repo_url`, invalid `gov_store`, or a data clone missing `.datom/project.yaml`.

Returns: the data-repo commit SHA, invisibly.

#### datom_decommission() — RELOCATED to datomanager (gov-seam-liftout, 2026-06-20)

> Removed from datom. Solo-project data teardown is now `datom_repo_delete(conn, confirm)`
> (deletes the data GitHub repo + local clone). Governed teardown is
> `datomanager::gov_decommission()`, which orchestrates `datom_repo_delete()` +
> `datom_storage_delete_prefix()` then prunes gov. The signature below is the historical
> record / port contract.

```r
datom_decommission(
  conn,
  force = FALSE,
  delete_gov_clone = FALSE
)
```

Tears down a project. Removes the project's data (storage + GitHub data repo) and its governance footprint (`projects/{project_name}/` from gov clone + gov storage), then commits + pushes the gov repo. Idempotent on partial failure.

- `force = FALSE`: requires interactive confirmation.
- `delete_gov_clone = FALSE`: gov clone is shared across projects; defaults to leaving it in place. Set `TRUE` only when decommissioning the last project on the governance bucket.

Returns: Invisible list with `data_deleted`, `gov_pruned`, `data_repo_deleted` flags.

#### datom_get_conn()

```r
datom_get_conn(
  path = NULL,
  store = NULL,
  project_name = NULL,
  endpoint = NULL
)
```

Flexible connection for both developers and readers:

| Use case | Parameters |
|----------|------------|
| Developer (has repo) | `path = "my_project"` — reads from .datom/project.yaml; optional `store` for credentials |
| Reader (S3 only) | `store` + `project_name` — store provides everything |
| A package built on datom (e.g. a product layer) | `store` + `project_name` — programmatic setup |
| datomanager (access points) | `endpoint` — S3 access point URL overriding default endpoint |

`endpoint`: Optional S3 endpoint URL. When `NULL` (default), standard S3 is used. datomanager sets this to route reads through S3 access points for IAM enforcement. Stored in the returned `datom_conn` object and forwarded to all S3 operations.

- Validates store-provided credentials for the requested project
- Resolves data location from ref.json at governance store
- Auto-detects developer vs reader based on `datom_store()` role

Returns: Connection object (`datom_conn` S3 class)

#### datom_clone()

```r
datom_clone(path, store)
```

Clones an existing datom repository and returns a ready-to-use connection:
- `store`: composite `datom_store()` with `data_repo_url` and `github_pat`
- Wraps `git2r::clone()` + `datom_get_conn(path)`
- Validates the clone contains `.datom/project.yaml` (is a datom repo)
- Rejects non-empty target directories

Returns: `datom_conn` object (developer role)

#### datom_pull()

```r
datom_pull(conn)
```

Pulls latest git changes from remotes. Recommended at the start of each work session:
- Pulls **both** the data repo and the governance repo (`projects/{project_name}/` is what changes).
- Git is the source of truth — no storage refresh needed.
- Developer role only (readers have no git access).
- Reports commits pulled per repo and current branches.

Returns: Invisible list with `data` and `governance` sub-lists, each with `commits_pulled` (integer) and `branch` (string).

#### datom_repo_commit() / datom_repo_push() — Data Developers

```r
datom_repo_commit(conn, message, paths = NULL, push = TRUE)
datom_repo_push(conn)
```

The sanctioned way to put content datom does **not** own -- derivation code, a lockfile, build state -- into the data repo, so a downstream package need not import `git2r`. Developer role only.

**`paths = NULL` means what `git add .` means, which is the opposite of what datom's own writes do**, and that asymmetry is the point: a machine-moment commit fires when datom chose and must never sweep up work in progress, while a human-moment commit was asked for. Gitignored paths are still excluded.

- Commit is **idempotent** (a clean tree creates none, and that is not an error) and push is **convergent**. The no-op still pushes when the branch is ahead -- returning early there would let one failed push leave the remote behind for good.
- Two verbs rather than one, because "push what I already committed" must be spellable without risking a commit of whatever the tree happens to hold.
- With `paths = NULL` this **will** sweep in datom's own files if an earlier write failed after writing local metadata but before committing. Accepted rather than silently filtered: excluding them would make the argument lie, and it moves git ahead of storage, which is the safe direction. `datom_validate(fix = TRUE)` is the repair -- and for a **table** that repair restores both documents while the data gap remains, because git never holds parquet.

Returns: `datom_repo_commit()` invisibly, the commit SHA -- or `NULL` when no commit was created, whether or not a push happened. `datom_repo_push()` invisibly, `TRUE`.
Both work on any branch: they write no storage, so the publish-branch rule does not apply.

#### The publish branch (#156, 0.3.0) — Data Developers

Only work on the project's publish branch (`publish_branch` in `.datom/project.yaml`) is written
to storage. The check, `.datom_check_publish_branch()` (`R/publish-branch.R`), is the second step
of the shared write check (after the writer floor, before the format checks), so `datom_write()`,
`datom_write_set()` and `datom_sync()` run it at their door; `datom_validate(fix = TRUE)`,
`datom_repo_set_data_store()` and `datom_repo_attach_governance()` call it directly. Reads,
`datom_pull()` (its manifest-conflict step calls the floor and the format checks only),
`datom_repo_commit()`, `datom_repo_push()`, `datom_repo_switch()` and the storage tools never run
it. Refusals, each before any storage write or push:

| State | Class |
|---|---|
| HEAD on another branch | `datom_not_publish_branch` (fields `publish_branch`, `current_branch`), advising `datom_repo_switch(conn, "<publish branch>")` |
| no usable value (missing, not a valid name, no `project.yaml`): every repo made before 0.3.0 | `datom_no_publish_branch` (field `found`); never read as `"main"`, no migration |
| detached HEAD | `datom_detached_head`, the same advice |
| a branch with no commits yet | a plain stop, no advice (state made with git directly is not supported) |

The value is read from the clone on every check, never off the connection. The two repo commands
may first finish a pull's manifest-only merge (a local commit) before refusing. A later issue
(#166) lets a write off the publish branch go to that branch's own store; it must tell the
ordinary writes from the repair at this check.

#### datom_repo_switch() — Data Developers
```r
datom_repo_switch(conn, branch, create = FALSE)
```
Moves the clone to `branch`: a local one, one known only on the remote (it becomes a local branch
tracking it), or with `create = TRUE` a new one from the current commit. No fetch, no pull, no
state of its own. Every refusal comes before the checkout: an invalid name
(`datom_invalid_branch_name`), a merge in progress, a branch with no commits yet, `create = TRUE`
on a name that exists (`datom_branch_exists`), no such branch (`datom_branch_not_found`), a branch
checked out in another worktree (`datom_branch_in_worktree`), and files at risk
(`datom_switch_would_overwrite`): an uncommitted, untracked or ignored file the other branch would
replace, compared by path prefix both ways, and ignoring case for untracked and ignored files.
libgit2 overwrites an ignored file the target tracks without an error, which is why datom checks.
Already on the branch: a message, nothing else.

### Core Operations

#### datom_read() — All Users

```r
datom_read(
  conn,
  name,
  version = NULL,
  context = NULL,
  ...
)
```

Unified read function with routing via dispatch.json:
- `version`: metadata_sha (datom version) — if NULL, uses current
- `context`: runtime behavior selection (default: "default") (**Planned — not yet implemented.** Currently reads parquet directly; routing dispatch via `context` and `dispatch.json` will be added when downstream consumers exist.)
- Metadata always from S3 for readers
- Additional parameters in `...` forwarded to routed function

**Resolution:** version → lookup in version_history.json → get data_sha (+ the recorded `parquet_sha`) → fetch `{data_sha}.parquet` + `{version}.json`

**Notes** (#165, 0.3.0): after resolving the version and before the data read, it shows the notes
of every history entry with the read `data_sha` as one message of class `datom_version_note`
(`R/version-notes.R`). A note is an object with a `text` string in an entry's `notes` array. The
text is cleaned (it ends at its first U+0000; every `Cc` character and bidi control becomes a
space; U+0020 collapsed and trimmed), skipped when empty, not one string or not valid UTF-8, cut at
500 code points, deduplicated by printed line, at most 10 shown. Never a cli or glue template.
The rule is pinned for every reader by the shared reader cases `notes-shown` and
`notes-malformed`, whose README writes it out. Nothing in datom writes notes yet.

**Read-time integrity:** after download and **before** `arrow::read_parquet()`, the object's SHA-256 is compared to the resolved `parquet_sha`. A mismatch aborts naming the table, the key, and both hashes — the read never returns data it cannot vouch for. An absent/empty `parquet_sha` (pre-`datom-cv1` metadata) skips the check rather than failing it: a read-time grace, not a data migration.

Returns: Data frame or routed function result

#### datom_write() — Data Developers

```r
datom_write(
  conn,
  data = NULL,
  name = NULL,
  metadata = NULL,
  message = NULL,
  parents = NULL
)
```

Refused before anything changes: text R cannot turn into UTF-8, a column named `NA`, `NA` in a
parent or lineage field, and a `metadata` value that is not a plain one.

Flexible write operations:

| data | name | Behavior |
|------|------|----------|
| provided | provided | Normal write: data file → clone files → commit → push → publish (see "Write Ordering & Resilience") |
| NULL | provided | Publishes what is committed for one table (snapshot, history, `metadata.json`, then the manifest), pushing first when GitHub lacks the commit; commits nothing. datom's own files are not hand-edited: an uncommitted change to the table's files stops it. Custom metadata is changed with `datom_write(conn, data, name, metadata = )` |
| NULL | NULL | The repair, after a prompt (internal `.datom_sync_data_metadata()`, shared with `datom_validate(fix = TRUE)`; was `datom_sync_dispatch()` pre-lift-out) |

For normal writes:
- **Hash gate first**: `.datom_canonical_hash(data)` runs before any mutation, so an unhashable column aborts (naming every offender at once) with nothing written to git, storage, or the manifest.
- Change detection via metadata_sha comparison (byte-order-sorted fields)
- Handles: no-op (`none`), metadata-only update, or full update with storage upload
- **`parquet_sha` decision** (`.datom_resolve_parquet_sha()`): `metadata_only` carries the current `parquet_sha` forward and skips the upload; `full` whose `data_sha` already has a recorded `parquet_sha` in history reuses it and does **not** re-upload (a fresh serialization can differ byte-for-byte and would break that version's integrity pin); `full` otherwise uploads only if nothing is stored at the address (`.datom_storage_upload_absent()`) and records the hash of the bytes actually stored: the fresh bytes' when it uploaded, the stored file's when an earlier broken run had already stored one ("exists").
- The data file upload comes **first**, before any file in the clone changes (#155). It is content-addressed and never overwrites a stored file, so a write that stops anywhere leaves at worst a data file no version names. Until #155 it came after the push, and a break between the two left a pushed version whose reads failed for good, which no re-run could repair.
- `parents`: list of `list(source, table, version, data_sha)` entries recording immediate parent lineage. Records are produced by `datom_parent(conn, table, version)` — one conn per parent project — which resolves `data_sha` and `source_lineage` from the parent's own store. `datom_parent(conn, table, x = , tags = )` takes the version from a set instead: `version` and `x` are mutually exclusive, `table` may name several tables, the result is always a list, and each name resolves exactly as `datom_fetch_member()` resolves it (ambiguous stops listing candidates, narrowed by `tags`; a set-kind member stops, since a set is never a parent). `NULL` if lineage not recorded. `datom_sync()` never passes `parents` — imported tables always have `parents: null`.
- `source_lineage`: derived by `datom_write()` as the deduplicated union of the parents' captured `source_lineage` fields; there is no `source_lineage` argument to supply. For `datom_sync()`, auto-computed as a single self-entry (project, table, data_sha of the imported file).

Returns: List with deployment details

#### datom_get_parents() — All Users

```r
datom_get_parents(conn, name, version = NULL)
```

Reads the `parents` field from a table's metadata:
- `version`: metadata_sha of a specific version. If `NULL`, reads current metadata.
- Returns `NULL` for imported tables or derived tables with no recorded lineage.
- For versioned reads, fetches the `{version}.json` snapshot from S3.

Required by datomanager to walk lineage for access gate computation.

Returns: List of parent entries (each with `source`, `table`, `version`, `data_sha`), or `NULL`.

#### datom_get_lineage() — All Users

```r
datom_get_lineage(conn, name, version = NULL, depth = c("source", "parents"))
```

Reads lineage metadata for a table:
- `depth = "source"`: returns `source_lineage` (transitive closure of raw sources; flat list).
- `depth = "parents"`: returns `parents` (immediate parents only; same as `datom_get_parents()`).
- `version`: metadata_sha of a specific version. If `NULL`, reads current metadata.
- Returns `NULL` when the requested field is absent.

Returns: List of lineage entries, or `NULL`.

#### Recomputing lineage consistency (composable recipe) — Data Developers

There is no dedicated `datom_validate_lineage()` function. `datom_write()`
derives a derived table's `source_lineage` from the union of its parents'
lineages at write time, and lineage is version-pinned, so a recompute equals
the recorded value in normal operation. To audit consistency, compose the
existing reads plus `datom_lineage_union()`:

```r
# conn_c is scoped to the derived table's project.
parents <- datom_get_parents(conn_c, "c")

# Read each parent through a conn scoped to that parent's project.
parent_sls <- lapply(parents, function(p) {
  datom_get_lineage(conn_for(p$source), p$table,
                    version = p$version, depth = "source")
})

recomputed <- datom_lineage_union(parent_sls)
recorded   <- datom_get_lineage(conn_c, "c", depth = "source")
identical(recomputed, recorded)
```

Steps:

1. `datom_get_parents(conn, name)` returns each parent's `source`, `table`,
   `version`, and `data_sha` -- enough to select the parent's project
   connection and its pinned version.
2. For each parent, read its `source_lineage` with
   `datom_get_lineage(parent_conn, parent$table, version = parent$version,
   depth = "source")`, using a connection scoped to that parent's project
   (`parent$source`). This honors the one-connection-per-project model; no
   single connection reaches across project stores.
3. Union the parents' lineages with `datom_lineage_union()` (dedup by
   `{project, table, version_sha}`).
4. Compare the union to the derived table's recorded `source_lineage`
   (`datom_get_lineage(conn, name, depth = "source")`). Callers decide
   whether a difference is a warning or a hard stop.

#### datom_sync_dispatch() — RELOCATED to datomanager (gov-seam-liftout, 2026-06-20)

> Removed from datom. The gov-write half is now `datomanager::gov_sync_dispatch()`. The
> **data-side** half (mirror manifest + per-table metadata to the data store) was retained in
> datom as the internal `.datom_sync_data_metadata(conn, .confirm)`, called by
> `datom_validate(fix = TRUE)` and `datom_write(data = NULL, name = NULL)`. The signature and
> behaviour below are the historical record / port contract for the gov-write half.

```r
datom_sync_dispatch(conn, .confirm = TRUE)
```

Updates routing/governance metadata in storage to match the gov clone:
- Interactive confirmation required (set `.confirm = FALSE` for programmatic use).
- **Targets the governance repo + governance store only.** Pushes `projects/{project_name}/{dispatch,ref,migration_history}.json` from the gov clone to gov storage. Also commits + pushes the gov repo if there are uncommitted gov-side changes.
- Does **not** touch the data clone or data store. Use `datom_validate(fix = TRUE)` for data-side reconciliation.
- Used after external migration (aws cli, etc.) and `project.yaml` update.

```
# Warning: This will update routing metadata for all 147 tables.
# Current location: s3://bucket-B/proj/datom/
# Proceed? [y/N]
```

Returns: Summary of updated files

### Set Operations

A set is the second artifact kind (see "Set Identity = data_sha"). These verbs assemble one, write it, read it back, get at its members, and edit an existing one. **Only `datom_write_set()` writes anything** -- everything else either reads, or hands back an edited object for you to write when you choose.

#### datom_member() — All Users

```r
datom_member(conn, name, version, tags = NULL)
```

Declares one member: a pointer at an exact version of one artifact, plus optional labels. `version` accepts a prefix. The record it returns is the unit `datom_write_set()` accepts, and a hand-assembled list is **refused** with a message naming this function -- the record carries the four-part citation (`project`, `name`, `kind`, `version`), and the project and kind are resolved here rather than typed.

Returns: a member record -- `id` plus optional `tags`.

#### datom_assemble_set() / datom_add_member() — Data Developers

```r
datom_assemble_set(conn, name = NULL, tags = NULL)
datom_add_member(x, member, version = NULL, tags = NULL, conn = NULL)
```

The stepwise route, for a build script that discovers its inputs as it goes. **There is one kind of set in memory, a `datom_set`, and it holds no connection**: a connection may carry a credential, so it goes on each call that uses it. `datom_assemble_set()` returns an empty `datom_set` (no version, no members; `name` `NULL` unless given, resolved by the write; `project` from `conn`). `datom_add_member()` returns the set with one more member on it, so calls chain. `member` takes a name (looked up through `conn`, **required** for a name), a member record, or a link (neither needs `conn`). Nothing is hashed or written until the set reaches `datom_write_set(conn, x)`.

Every add is an edit, whether the set was assembled or read back, exactly like `datom_update_members()`: nothing is written (and the call says so), `version` / `data_sha` are emptied, an `add` row joins the edit log (so the write's default commit message says `add N members` -- including an assembled set's first write), and the new member gets a `$fetch` link. The list, structure, fetch and edit verbs take an assembled set as they take a read one.

Returns: the `datom_set`, one member longer (or unchanged, when an exact repeat was skipped).

#### datom_write_set() — Data Developers

```r
datom_write_set(conn, members, tags = NULL, name = NULL,
                message = NULL, include_paths = NULL)

# two call shapes, one widening on `members`:
datom_write_set(conn, list(m1, m2))   # a member list
datom_write_set(conn, x)              # a datom_set: assembled, read back, or edited
x |> datom_write_set(conn = conn)     # the same, piped; `x` binds to `members`
```

Writes a set, on the machinery a table write already uses: change detection on `data_sha`, one commit, git before storage.

- The repo must declare `mode: product` **and** name the set in `.datom/project.yaml`. One repo holds one set, so `name` is a cross-check rather than a free choice.
- **A `datom_set` is written into its own repo only.** Its name (when set) goes through the same check as `name`, so another repo's set stops with `datom_set_name_mismatch`; a `name` argument disagreeing with the set's own name stops with the same class; its project (when set) must equal `conn$project_name`, else `datom_set_project_mismatch`. The project check is what catches two product repos declaring the same set name. All before the first hash and every local write. A plain member list carries neither claim, which is the route for rebuilding another repo's members into this repo's set.
- **Identical content is a no-op** -- no commit, no version, no upload -- and that holds even when files listed in `include_paths` are dirty. The return says so, and a message names `datom_repo_commit()` for committing those files on their own.
- `include_paths` stages the caller's own paths into the **same** commit as the payload and its metadata, so checking out a set version yields the pointers plus what produced them. Four refusals fire above the first hash: a path outside the clone, a datom-owned path, a nonexistent path, and a **gitignored** path -- that last one because git would stage nothing and say nothing, leaving a version claiming a joint commit that omits exactly the file named.
- A set may not take the name of an existing table, or the reverse. The check reads the artifact's own metadata **in storage**, never the manifest row, which can lag behind a half-finished write.
- A set listing any version of itself is refused. That is a nonsense check rather than cycle detection: a member pins an immutable version that must already exist, so a set cannot contain itself.
- **Outputs must be built from the inputs the set pins.** For each member in the set's own project, the write reads its snapshot's recorded `parents`. A parent whose table the set pins at a different version, and not also at the parent's version, stops the write (`datom_set_parent_mismatch`, every mismatch listed). A parent the set does not list is not checked, and a table pinned twice (live beside a frozen baseline) passes if either pin matches. An unreadable snapshot stops the write (`datom_set_member_unreadable`); a too-new one keeps `datom_schema_unsupported`. Runs after member validation and before the first hash. This is what catches a refresh that moved the inputs and wrote the set without re-deriving the output.

Returns: invisibly, a list of `name`, `data_sha`, `metadata_sha` (the version), `member_count` (after normalisation), `action` (`"none"` or `"full"`) and `commit_sha`. There is no `"metadata_only"` outcome for a set: its metadata document carries nothing a caller can change independently of the payload.

#### datom_get_set() — All Users

```r
datom_get_set(conn, name, version = NULL)
```

Reads a set: **references and labels, no data at all**, which is why the verb is `get` rather than `read`. It needs access to the set's own project only, so a 50-member product is readable by someone entitled to none of its members. A storage-only connection with no clone is enough.

- `members` is a flat, **unnamed** list in payload order. Not name-keyed, deliberately: one artifact at two versions is a legal pair of members, two projects may both hold a `dm`, and R's `$` partial-matches -- so a name-keyed list would answer plausibly and wrongly.
- Each member carries `id`, its optional `tags`, and a callable `fetch`. **A link pins the version it was read at** -- a citation, not a subscription.
- Nesting resolves **one level**: a member that is itself a set comes back as a pointer and its payload is never read, so reading a set costs the same whatever sits beneath it.
- The stored payload is verified against the recorded `document_sha` **before it is parsed**. `data_sha` is not recomputed -- it is the address the payload was fetched from, so it would catch nothing the byte hash did not, and it would refuse a payload written by a newer datom.
- `version` can come back `NULL`: it is the version *recorded* in the history, and a truncated history records none. A manufactured version would be a wrong statement rather than a missing one.

Two reads of the same set are **not** `identical()`, because closures compare by environment. Compare `m[c("id", "tags")]`, or pass `ignore.environment = TRUE`.

Returns: a `datom_set` -- `name`, `project`, `version`, `data_sha`, `tags`, `members`.

#### Getting at one member — All Users

```r
datom_fetch_member(conn, x, member, tags = NULL, version = NULL)
datom_find_member(x, member, tags = NULL, version = NULL)
datom_list_members(x)
datom_structure_members(x, by, missing = "untagged")
```

Which route to reach for depends on what you want back:

| You want | Route |
|---|---|
| a member's **data** | `datom_fetch_member()`, or the member's own `$fetch(conn)` |
| one member's **facts by name**, refusing an ambiguous name | `datom_find_member(x, "dm")` |
| one member's **facts** -- its pin, its labels | the record itself: `x$members[[i]]$id$version` |
| **every** member's facts as a frame | `datom_list_members()` -- one row per member per label |
| members **grouped** by label | `datom_structure_members(x, by = "type")` |

`datom_fetch_member()` accepts the three shapes a caller actually holds -- a name, a member record, or a link -- and goes through the same code the member's own `$fetch` uses, so the two cannot drift. It is kind dispatch at the **member** level, which is the only level it belongs at: iterating members you cannot know each one's kind in advance, whereas at the top level you named one artifact you chose, which is why `datom_read()` and `datom_get_set()` stay separate verbs. Resolving a member in another project needs a connection scoped to **that** project.

**The trap worth knowing before writing a lookup by hand.** A name is not a unique key -- one artifact at two versions is a legal pair, a live cut beside a locked baseline -- and the obvious idiom goes **silently plural**:

```r
rows <- datom_list_members(x)
unique(rows$version[rows$name == "dm"])
#> "a7e6450429d2..." "d95a47e89aac..."     # two answers, no complaint
```

Narrow by label instead, which is what labels are for (`rows$key == "role" & rows$value == "current"`), or pass `tags` / `version` to `datom_fetch_member()`, which **refuses** an ambiguous name and lists the candidates rather than picking one. To get the record alone, with no connection and no storage read, use `datom_find_member()`, which refuses the same way.

#### datom_update_members() / datom_remove_members() — Data Developers

```r
datom_update_members(x, conn, member = NULL, tags = NULL,
                     version_from = NULL, version_to = NULL)
datom_remove_members(x, member = NULL, tags = NULL, version = NULL)
```

Editing a set that already exists. **Neither touches a stored document** -- they return the edited set and the write is yours to make -- so there is no confirmation prompt to answer and no half-applied state to recover from.

- `datom_update_members()` repoints members at whatever their own projects now call current: all of them, or the ones you name, or the ones carrying a label. It needs one connection per project its members live in, and the projects a set spans can be listed with no connection at all. **Labels travel with the pointer**: rebuilding a member by hand drops them, and labels are part of what the set records, so its identity would move for a reason nobody asked for. A refresh that finds nothing mints **no** version.
- `datom_remove_members()` takes **no connection**, because dropping a member only has to find a pointer the set already holds. A selection is **required**: asking to drop nothing in particular would mean dropping everything.
- What each refuses rather than doing quietly differs, and the asymmetry is deliberate. A member whose project has no supplied connection stops the whole update, because nobody can tell whether it moved. A member whose artifact no longer exists is reported and left pinned -- that version still reads, and refusing a whole refresh over one retired input is the wrong trade. A **name matching two members** is skipped by the update and refused by the removal: skipping a refresh leaves a valid pin behind, while skipping a removal silently does nothing at all.
- Both append to one shared edit log -- the `datom_edits` attribute on the returned object -- so a chained edit produces **one** commit message naming all of it (`repoint 1 member, drop 1 member`) with the detail in the body, rather than `Update {name}`.

Returns: `x` with the matching members repointed or dropped, and what changed appended to its `datom_edits` attribute. Both accept a `datom_set`, however it was made.

### Batch Operations (Data Developers)

#### datom_sync_manifest()

```r
datom_sync_manifest(conn, path = NULL, pattern = "*", sources = NULL)
```

**Two contexts, one verb; the repo decides which.** On a `mode: product` repo it previews the repo's set against source projects (see "Set sync on a product repo" below); `sources` is required there and `path` is refused. On an ordinary repo `sources` is refused and the file scan below runs unchanged.

Scans flat `input_files/` directory:
- No subdirectories allowed
- Computes `original_file_sha` of files in original format
- Checks against manifest (current SHAs) for fast no-op detection
- Only fetches version_history.json on mismatch
- Flags files outside the **ingestion allowlist** as `status = "unsupported_format"` up front, before the new/changed/unchanged comparison (a bad format is not actionable regardless of whether its bytes moved), and still processes allowlisted siblings

Returns: Manifest for review (columns `name`, `file`, `format`, `original_file_sha`, `status`)

#### datom_sync()

```r
datom_sync(conn, manifest, continue_on_error = TRUE,
           sources = NULL, tags = list(type = "input"), x = NULL)
```

On a `mode: product` repo it applies a set preview (see "Set sync on a product repo" below); `sources` is required there and a typed `continue_on_error` is refused. On an ordinary repo `sources`, `tags` and `x` are refused and file sync runs unchanged.

Processes new/changed files:
- One commit per table
- Manual conflict resolution on concurrent writes
- `unsupported_format` rows are reported as `result = "error"` carrying the allowlist recourse; the rest of the batch still processes

Returns: Updated manifest with results

**Ingestion allowlist.** `.datom_import_formats` (in `R/sync.R`) is the single source: `csv`, `tsv`, `txt`, `psv`, `parquet`, `sas7bdat`, `xpt`, `sav`, `zsav`, `por`, `dta`, `xls`, `xlsx`. Enforced in three places from that one constant -- `.datom_import_file()` gates on `tolower(format)` before touching the file, `datom_sync_manifest()` flags the row, and `datom_sync()` surfaces the recourse -- with the advice text itself single-sourced through `.datom_import_format_recourse()`.

Rationale: flat tabular only. A container format (`.rds`, `.json`, `.xml`) can deserialize to anything, including the list and exotic columns the table contract refuses, so refusing at the door keeps the failure legible instead of deferring it to a type error deep in the write.

**Escape-hatch tradeoff (a rule, not a footnote).** A user may always read an unsupported source themselves and pass the data frame to `datom_write()`. That table is then **derived**: it carries no `original_file_sha`, so input-file change detection does not apply to it. Converting the source to CSV/parquet once and letting `datom_sync()` onboard it is the way to keep file-level change detection.

#### Set sync on a product repo

```r
m <- datom_sync_manifest(conn, sources = list(conn_a, conn_b), pattern = "*")
x <- datom_sync(conn, m, sources = list(conn_a, conn_b))   # or a subset of m's rows
datom_write_set(conn, x)
```

Map what the sources hold, review it as a frame, apply it -- the shape file sync has, for a set. **Tables and sets in a source are treated alike**, so a set built from sets syncs the same way.

The preview reads the stored set and **one manifest per source**, nothing per artifact, and writes nothing. Columns `project`, `name`, `kind`, `version_from` (`NA` when new), `version_to`, `status`. One row per source artifact matching `pattern`: `new` (no member points at it; every row on a first version), `changed` / `unchanged`, or `ambiguous` (two members share it, e.g. live plus frozen baseline, so neither moves; `datom_update_members(member = , tags = )` moves one). Plus a row per member not compared: `excluded` (filtered by `pattern`) and `not_checked` (its project not passed). **Every member lands in exactly one place**: members of the repo's own project are outputs and get no row; a member whose artifact left its source is named in a warning and left pinned. **Never a removal.** It stops when `sources` includes the repo's own project, and when a source connection's label differs from the project name that source's manifest records.

Apply accepts **any row subset**, or a hand-built frame with the same columns, and trusts none of its facts. `new` rows add a member at `version_to` labelled with `tags`; `changed` rows repoint the member, **keeping its labels**; other statuses do nothing. It stops, before changing anything, when the set moved since the preview (a `changed` member is no longer at `version_from`, or a `new` artifact is already held -- rebuild the preview), when a row's `kind` or `project` disagrees with what it names, on duplicate rows, and on a row whose project has no connection. `x =` applies to a set in hand; omitted, the stored set is read, or an empty one used on a first version.

**Tables save on sync; a set saves on `datom_write_set()`.** Deliberate: a set is one document built from many rows, so the edit becomes one version, which the caller can inspect or add to first. Apply ends with the not-written line, and the edits ride on the set's edit log, so the write's default commit message names what was added and repointed. The write's provenance check then catches an output left underived after its inputs moved.

#### datom_check_hashable() — All Users

```r
datom_check_hashable(data)
```

Pre-flight check for the table contract. Maps every column through `.datom_hash_recourse()` and reports, per column, whether `datom_write()` can hash it and -- when it cannot -- exactly how to fix it. Pure: no conn, no store, no network (so its roxygen examples are runnable and R CMD check executes them).

Returns: invisibly, a data frame with `column`, `class`, `status` (`"ok"`/`"unsupported"`), `recourse` (`NA` when ok). Prints a cli success summary when clean, else one bullet per offender in the same `{.field name} ({.cls class}): recourse` shape as the `.datom_canonical_hash()` abort, so the checker and the write error read identically.

### Query Operations (Data Readers)

#### datom_list()

```r
datom_list(conn, pattern = NULL, include_versions = FALSE, short_hash = TRUE)
```

Lists available tables from S3 manifest.
- `short_hash`: If TRUE (default), truncates SHA columns to 8 characters for readability.

Returns: Data frame with table info

#### datom_summary()

```r
datom_summary(conn)
```

Compact, role-aware overview of a single project: name, role, backend/root/prefix, table count, total versions, last write time, and (developers only) the data git remote URL. Reads `.metadata/manifest.json` from the data store. Returns an S3 `datom_summary` object with a `print` method.

#### datom_projects()

```r
datom_projects(x)
```

Lists every project registered in the shared governance repo. Accepts a `datom_conn` (uses the local gov clone when present -- offline, fast) or a `datom_store` (lets a caller enumerate the portfolio before connecting to any one project). Reads `projects/*/ref.json`. Corrupt entries warn and skip. Returns a sorted data frame with `name`, `data_backend`, `data_root`, `data_prefix`, `registered_at`.

#### datom_history()

```r
datom_history(conn, name, n = 10, short_hash = FALSE)
```

Shows version history for a table including author and commit message.
- `short_hash`: If TRUE, truncates SHA columns to 8 characters for readability.
- `current`: TRUE on the version a read without `version` returns, taken from the stored `metadata.json`, which is read before the history. A write that goes back to earlier content adds no history entry, so this need not be the newest line; when it is older than the `n` shown, it is added below them. The label is the record's own version when every field is one this build knows and the history names it, otherwise the one entry carrying both the record's `data_sha` and `created_at`. NA on every line when neither settles it or the record cannot be read (a newer format also warns). `datom_list()` reads the manifest, which a write uploads last, so after a write that stopped just before it, `datom_list()` still names the earlier version until the write is run again.

Returns: Data frame with version details

### Status & Validation

#### datom_status() — All Users

```r
datom_status(conn)
```

Displays connection info, table count from S3 manifest, and (for developers) uncommitted git changes and input file sync state.

- **Connection summary**: project name, bucket, prefix, region, role
- **Table count**: read from S3 manifest
- **Git status** (developer only): uncommitted changes, current branch
- **Input files** (developer only): new, changed, and unchanged file counts vs manifest

Returns: Invisibly, a list with `connection`, `tables`, and optionally `git` and `input_files` status details.

#### datom_validate() — Data Developers

```r
datom_validate(conn, fix = FALSE)
```

Checks that git metadata matches S3 storage for all tables and repo-level files. Reports mismatches as a structured result.

- **Repo-level checks**: when gov is attached, `projects/{project_name}/{ref,dispatch,migration_history}.json` are read-checked in gov clone + gov storage (skipped for solo projects); `.datom/manifest.json` exists in data repo + data storage.
- **Per-artifact checks**: metadata.json, version_history.json, and the payload exist on data storage for each artifact tracked in git. The payload's address follows the artifact's declared `kind` -- `{data_sha}.parquet` for a table, `{data_sha}.json` for a set. A **set** is checked further: every member's pinned version exists in this project's storage (one level deep, cross-project members as well-formed pointers only) and the set records a `document_sha`. Statuses: `metadata_missing_s3`, `history_missing_s3`, `data_missing_s3`, `members_unresolvable`, `document_sha_missing`, `kind_unsupported`.
- `fix = TRUE`: attempts to repair inconsistencies by re-syncing **data-side** documents (manifest + each artifact's metadata, history and snapshots) to storage via the internal `.datom_sync_data_metadata(conn, .confirm = FALSE)`, which also **restores a set's payload** from the clone when storage has lost it -- only when the stored object is absent, only when the clone's bytes hash to the recorded `document_sha`, and never recomputing that hash. A table's parquet cannot be repaired this way and those tables are named in a warning. The same mechanism runs on `datom_write(conn)` with no `data` and no `name`. Gov-side repair is datomanager's responsibility (`gov_sync_dispatch()`).

Returns: List with `valid` (logical), `repo_files` (data frame), `tables` (data frame), `fixed` (logical).

#### datom_migrate() — Data Developers (Future)

```r
datom_migrate(conn_from, conn_to, tables, update_ref = TRUE)
```

**Not yet implemented.** Managed migration — see "Deferred to v2."

### Example Data

#### datom_example_data()

```r
datom_example_data(domain = c("dm", "ex", "lb", "ae", "vs"), cutoff_date = NULL)
```

Loads bundled clinical trial example data for use in examples and vignettes. The data simulates a Phase II study (STUDY-001) with 48 subjects across five SDTM-style domains.

- `domain`: `"dm"` (demographics), `"ex"` (exposure), `"lb"` (laboratory), `"ae"` (adverse events), or `"vs"` (vital signs, on the same subject/visit/date triples as `lb`)
- `data-raw/simulate_study_data.R` generates all five from one random stream, so **a new domain goes last** in the script: generating it earlier would shift every later draw and change tables whose values recorded vignette output depends on.
- `cutoff_date`: Optional `"YYYY-MM-DD"` to filter rows on or before this date, simulating a point-in-time EDC extract

Returns: Data frame.

#### datom_example_cutoffs()

```r
datom_example_cutoffs()
```

Returns a named character vector of monthly cutoff dates for STUDY-001, useful for simulating data evolution in examples.

Returns: Named character vector (`month_1` through `month_6`).

### Repository Validation

#### is_valid_datom_repo()

```r
is_valid_datom_repo(
  path,
  checks = c("all", "git", "datom", "renv"),
  verbose = FALSE
)
```

Validates datom repository structure. Used internally by datom functions, and by packages built on datom to check a repository before working in it.

| Check | Validates |
|-------|-----------|
| `git` | Git repository initialized |
| `datom` | `.datom/project.yaml`, `.datom/manifest.json` exist (gov files live in the governance repo, not here) |
| `renv` | `renv/` directory exists |

Returns: TRUE or FALSE

#### datom_repository_check()

```r
datom_repository_check(path)
```

Internal function returning detailed check results:

```r
list(
  git_initialized = TRUE/FALSE,
  datom_initialized = TRUE/FALSE,
  datom_routing = TRUE/FALSE,
  datom_manifest = TRUE/FALSE,
  renv_initialized = TRUE/FALSE
)
```

**Packages built on datom:** a package that adds its own content to the data repo (a product layer committing code and `renv.lock`, for instance) can build its own repository check on top of this one, so that a valid repository for that package is always a valid datom repository too.

---

## Storage Extension API

A small, stable, CRAN-committed extension API that exposes datom's existing
storage-dispatch mechanics to downstream package developers (primarily
datomanager). Functions are intentionally infrastructure-tier — intended for
package developers, not end users. Naming: `datom_storage_*` for byte-level
storage primitives; `datom_repo_*` for data-repo git operations.

Every call routes through the internal `.datom_storage_*()` dispatch layer
(`R/utils-storage.R`); no code in this API calls `.datom_s3_*()` or
`.datom_local_*()` directly.

### datom_storage_read_json()

```r
datom_storage_read_json(conn, key)
```

Reads one JSON document out of the project's namespace. `key` is **relative** to that namespace, and the validation is the substance of this verb rather than the read. Two failures differ in kind: a `..` segment or a leading `/` escapes the namespace on the local backend, where the key is pasted into a path; and a **full** key passed where a relative one belongs does not error at all today -- it resolves under `{prefix}/datom/{prefix}/datom/` and reads to the caller as a missing object rather than as a malformed key. The full-key case is detected by an exact `datom` path segment, which is safe rather than heuristic because `datom` is a reserved name.

An absent key aborts with one message on both backends, via an upfront existence probe -- S3 would otherwise name the full resolved key, which is exactly the transformation a confused caller got wrong. There is no role check, and that is pinned by a positive test so the family's policy-free symmetry cannot break silently.

Deliberately **not** folded into the internal key builders: those compose keys from parts that are already validated, so the check would be dead code there. The distinction is composed-from-parts versus supplied-whole-by-a-caller.

Returns: the parsed document.

### datom_storage_list()

```r
datom_storage_list(conn)
```

Returns the full storage keys of every object under the datom namespace for
`conn` (`{prefix}/datom/...`). Keys are in full storage-key form as returned
by the internal `.datom_storage_list_objects()` dispatch.

Returns: character vector (empty if namespace contains no objects).

### datom_storage_delete_prefix()

```r
datom_storage_delete_prefix(conn, prefix_key = NULL)
```

Deletes every object under `{prefix}/datom/{prefix_key}`. `prefix_key = NULL`
(default) deletes the entire datom namespace. A missing prefix is a no-op.

Returns: invisibly, a backend-specific count. For S3: number of objects
deleted (0L if empty). For local: `1L` if the directory was removed, `0L` if
not found.

### datom_storage_copy()

```r
datom_storage_copy(from_conn, to_conn)
```

Enumerates all objects under `from_conn`'s datom namespace and streams each
to `to_conn`'s namespace. Supports all four backend combinations:

| from | to | Mechanism |
|------|----|-----------|
| local | local | `fs::file_copy()` per object |
| local | S3 | read raw bytes + `put_object` |
| S3 | local | `get_object` + write to disk |
| S3 | S3 | stream bytes through memory (get then put) |

Server-side `copy_object` (same-region S3 optimisation) is reserved — issue
#46.

Policy-free primitive: does not update `project.yaml`, switch `ref.json`, or
touch governance. Solo-project relocation: combine with
`datom_repo_set_data_store()`. Governed-project migration: use
`datomanager::gov_migrate_data()`.

Returns: visible data frame with columns `key` (character, relative key after
`{prefix}/datom/`) and `bytes` (numeric). Zero-row data frame if source is
empty.

### datom_storage_verify()

```r
datom_storage_verify(from_conn, to_conn, keys = NULL, mode = c("structural", "content"))
```

Verifies that objects in `to_conn`'s namespace match their counterparts in
`from_conn`.

**`mode = "structural"` (default)**: confirms each destination object exists
and its byte size matches the source. One HEAD/stat per object — no byte
transfer. Catches truncated/missing objects (the dominant copy failure mode).

**`mode = "content"`**: re-reads destination bytes, recomputes SHA-256, and
compares against the source. Expensive (full re-download for remote backends).

`keys = NULL` verifies everything listed by `datom_storage_list(from_conn)`.
Passing an explicit vector verifies a subset (e.g. a sample or the output
`$key` column of `datom_storage_copy()`).

Destination missing/inaccessible is a soft failure (`ok = FALSE` in result,
no error thrown). Source missing is a hard error.

Returns: data frame with columns `key` (character), `ok` (logical), `issue`
(character, `NA` when ok). Zero-row data frame if `keys` is empty.

### datom_repo_set_data_store()

```r
datom_repo_set_data_store(conn, new_store, message = NULL)
```

Rewrites `storage.data` in `.datom/project.yaml` in the data clone to reflect
`new_store`, then commits and pushes the data repo.

**Read-modify-write contract**: reads the full existing `project.yaml`,
modifies **only** `storage.data` via `modifyList()`, then writes back.
Never reconstructs the file from conn fields — this preserves
`storage.governance` (permanent once written on governed projects) and any
other fields.

For governed projects: the authoritative address is `ref.json` in the gov
repo. This function is called by `datomanager::gov_migrate_data()` after the
ref switch (step 7), never before. datomanager does not touch the data repo
directly; it routes all data-repo writes through this helper.

Requires developer role and `conn$path` (local clone).

Returns: invisibly, the git commit SHA.

### datom_repo_delete()

```r
datom_repo_delete(conn, confirm, force_gov_attached = FALSE)
```

Deletes the data GitHub repository (via GitHub REST API) and removes the local
clone directory. The data-side teardown step.

**Solo projects**: use together with `datom_storage_delete_prefix()` for a
complete teardown.

**Governed projects**: use `datomanager::gov_decommission()` — that function
calls `datom_repo_delete(force_gov_attached = TRUE)` internally. Calling
`datom_repo_delete()` directly on a governed project without
`force_gov_attached = TRUE` is refused with a clear message.

`confirm` must equal `conn$project_name` exactly (no interactive prompts).

Each step (GitHub deletion, clone removal) is warn-and-continue on failure so
the other step still runs.

Returns: invisible `TRUE`.

---

## User Workflows

### Data Developer Workflow

```r
# Create store with credentials (e.g., from keyring or .Renviron)
store <- datom_store(
  governance = datom_store_s3(
    bucket = "org-governance",
    prefix = "project-alpha/",
    access_key = keyring::key_get("datom_gov_access_key"),
    secret_key = keyring::key_get("datom_gov_secret_key")
  ),
  data = datom_store_s3(
    bucket = "shared-bucket",
    prefix = "project-alpha/",
    access_key = keyring::key_get("datom_data_access_key"),
    secret_key = keyring::key_get("datom_data_secret_key")
  ),
  github_pat = keyring::key_get("github_pat")
)

# --- Bootstrap governance repo (one-time per organization / gov bucket) ---
gov_repo_url <- datom_init_gov(
  gov_store = store$governance,
  create_repo = TRUE,
  repo_name  = "acme-gov",
  github_pat = keyring::key_get("github_pat"),
  github_org = "acme"
)

# Re-build the store with gov_repo_url so subsequent calls find the gov repo
store <- datom_store(
  governance = store$governance,
  data = store$data,
  github_pat = keyring::key_get("github_pat"),
  gov_repo_url = gov_repo_url
)

# --- Lead developer: one-time project setup ---
datom_init_repo(
  path = "my_project",
  project_name = "CLINICAL_DATA",
  store = store,
  create_repo = TRUE  # auto-creates GitHub data repo
)

# --- All other developers: clone existing repo ---
conn <- datom_clone("my_project", store)

# --- Daily workflow ---
conn <- datom_get_conn("my_project")
datom_pull(conn)  # Always pull at session start

# Place source files in input_files/ (must be flat, no subdirectories)
manifest <- datom_sync_manifest(conn)
results <- datom_sync(conn, manifest)
```

### Local Backend Developer Workflow

```r
# Create store with local filesystem (no AWS credentials needed)
store <- datom_store(
  governance = datom_store_local(
    path = "/data/storage",
    prefix = "project-alpha/"
  ),
  data = datom_store_local(
    path = "/data/storage",
    prefix = "project-alpha/"
  ),
  github_pat = keyring::key_get("github_pat")
)

# Same workflow as S3 from here on
datom_init_repo(
  path = "my_project",
  project_name = "LOCAL_DATA",
  store = store,
  create_repo = TRUE
)

conn <- datom_get_conn("my_project", store = store)
datom_pull(conn)
```

### Data Reader Workflow

```r
# Reader store — no github_pat
store <- datom_store(
  governance = datom_store_s3(
    bucket = "org-governance",
    prefix = "project-alpha/",
    access_key = Sys.getenv("GOV_ACCESS_KEY"),
    secret_key = Sys.getenv("GOV_SECRET_KEY")
  ),
  data = datom_store_s3(
    bucket = "shared-bucket",
    prefix = "project-alpha/",
    access_key = Sys.getenv("DATA_ACCESS_KEY"),
    secret_key = Sys.getenv("DATA_SECRET_KEY")
  )
)

# Connect (reader role — no git)
conn <- datom_get_conn(
  store = store,
  project_name = "CLINICAL_DATA"
)

# List available tables
tables <- datom_list(conn)

# Read data (version = metadata_sha)
data <- datom_read(conn, "customers", version = "xyz789")
```

### Migration Workflow

```r
# 1. Copy data externally (aws cli, console, etc.)
#    aws s3 sync s3://bucket-A/proj/ s3://bucket-B/proj/

# 2. Update ref.json to point to new data location
#    (add previous entry for old location with sunset date)

# 3. Update project.yaml with new bucket
conn <- datom_get_conn("my_project")

# 4. Sync dispatch to new location (interactive confirmation)
datom_sync_dispatch(conn)
```

### Data Product Integration

```r
# R data product closure
dp$input$customers <- function(context = NULL, ...) {
  datom_read(
    "customers",
    version = "xyz789",
    context = context,
    ...
  )
}
```

```python
# Python equivalent
class DataProduct:
    def customers(self, context=None, **kwargs):
        return datom_read(
            "customers",
            version="xyz789",
            context=context,
            **kwargs
        )
```

---

## Data Flow

### Write Operation (Data Developers)

```
┌─────────────────────────────────────────────────────────────────┐
│ 1. Compute data_sha (parquet) and original_file_sha (source)   │
│ 2. Sort metadata fields alphabetically, compute metadata_sha   │
│ 3. Check if matches HEAD → no-op if yes                        │
│ 4. Check version_history for existing SHAs (deduplication)     │
│ 5. Determine update type and execute                           │
│ 6. Commit and push to git (author from git config)             │
│ 7. Upload to S3 (if new data)                                  │
│ 8. Sync metadata to S3 for data reader access                  │
│ 9. Update state tracking for operation integrity               │
└─────────────────────────────────────────────────────────────────┘
```

### Read Operation (All Users)

```
┌─────────────────────────────────────────────────────────────────┐
│ 1. Resolve data location from ref.json (governance store)     │
│ 2. Read version_history.json from data store S3               │
│ 3. Lookup version (metadata_sha) → get data_sha                │
│ 4. Get dispatch method from dispatch.json                     │
│ 5. Download {data_sha}.parquet and {version}.json from S3      │
│ 6. Apply context-specific processing via dispatch              │
└─────────────────────────────────────────────────────────────────┘
```

### Write Ordering & Resilience

Rewritten for #155 (spec `.kiro/specs/interrupted-commands/`). The earlier text claimed that re-runs
were idempotent and re-uploads safe. Neither held: a write broken between its push and its data
upload left a pushed version whose reads failed for good, and a re-run skipped the upload because
the clone's history already named the hash.

**The order of a write**, tables and sets alike:

1. The data file (a table's parquet, a set's payload) goes into storage only if nothing is stored at
   its key: `.datom_storage_upload_absent()` (S3 `IfNoneMatch = "*"` with `ChecksumSHA256`; locally a
   temporary copy hard-linked into place). The version records the hash of the bytes actually
   stored.
2. The clone's files: `metadata.json`, `version_history.json` (a set's `set.json` too) and the
   manifest row.
3. Commit.
4. Push, which pulls first.
5. Publish, through the one publish path `.datom_publish_artifacts()`: the version snapshot, the
   history, then `metadata.json` last.
6. The manifest, last, and only if every artifact's documents went up.

A version **exists** once GitHub has its commit, and is **published** once its metadata and the
manifest in storage name it; readers see published versions only. A data file no commit names is
invisible to readers. **The pointer goes last at every level**: the file a reader or a re-run treats
as "current" is uploaded after everything it points at. **Every publish pushes first**, so storage
never names a version GitHub lacks.

**No state of its own.** A command works out how far an earlier run got from git and storage, never
from a separate record (see "Integrity state tracking" under Deferred).

**Heal** (`R/heal.R`), run in one place per route after the refusal checks and before change
detection:

- the merge check: a merge in progress stops the command, except that a conflict only in
  `.datom/manifest.json` is rebuilt from the artifacts' own files and the merge finished;
- heal's reset: datom's own files left uncommitted are put back to the last commit, for the
  artifacts the command writes again; another artifact's stop the command, naming
  `datom_validate(fix = TRUE)`;
- the command's own pull (merge only when behind; confirmed caught up; a failed fetch stops);
- heal's publish: a version of the command's own that is committed but not published is pushed and
  published; another artifact's stops the command, and so does a stored version this clone's history
  lacks.

Unfinished work found before its commit is reset; found after it, finished. A write does this only
for what it writes. Heal acts only when certain: a check that is unsure stops with a way out.

| Command | A re-run after a break |
|---|---|
| `datom_write()`, `datom_write_set()` | Before the commit: reset, then written again. From the commit on: heal's publish finishes it, and the write reports `none` with no second commit |
| `datom_write(conn, name =)` | Publishes what is committed for that table; commits nothing |
| `datom_sync()` | Heals and pulls once for the batch, then writes each table; stops after a table whose failed write had changed the clone. The same call, with the same preview, finishes |
| `datom_validate(fix = TRUE)`, `datom_write(conn)` | The repair: heal every artifact, pull, put back a set's missing payload, push, publish every artifact, then the manifest |
| `datom_repo_commit()`, `datom_repo_attach_governance()`, `datom_repo_set_data_store()` | Never commit a datom write that stopped before its commit; with `datom_repo_push()`, name the datom versions they push without publishing |
| `datom_init_repo()` | Before its push: rolled back, and a re-run starts afresh. After it: the stop names `datom_get_conn()` then `datom_validate(conn, fix = TRUE)` |

The datom-sets spec's invariant I5 ("a set write that fails at git leaves no orphaned payload") no
longer holds: the payload goes first, so a set write that stops before its commit can leave a payload
no version names (#155, decision D1). The residual failure modes are listed in
`dev/engineering-notes.md`.

### Change Detection

- `metadata_sha` computed from byte-order-sorted (`method = "radix"`) semantic fields
- Single comparison detects any change
- Enables efficient updates and deduplication
- `original_file_sha` is recorded in both `version_history.json` and `metadata.json` (since `datom-cv1`). It is semantic, so a re-export of identical content under a new file SHA classifies as `metadata_only`: a new version is recorded, the provenance is updated, and the parquet is **not** re-uploaded.
- Ingest-side skip (file level). `datom_sync_manifest()` compares each scanned file's `original_file_sha` against the single current value for that table in `.datom/manifest.json`; a match reports `unchanged` and `datom_sync()` never calls `.datom_import_file()`, so no parse, no `data_sha`, no upload, no commit. Because the manifest is committed to git, this also covers a second developer who pulls and re-scans the same file — they do not re-parse it. Limit: the comparison is latest-only, not a scan of every `original_file_sha` in `version_history.json`, so a rollback to a previously-onboarded file re-imports it. Extending this to a full-history lookup is tracked in #93.
- Change detection reads the **stored** `metadata.json`, which a publish uploads last, so a version whose publish broke partway is never taken as published; since #155 heal's publish finishes such a version before change detection runs

### Conflict Resolution

**Pull before anything changes** (#155): every write command pulls at its start, before change
detection and before the data file upload, and its push pulls again. No command writes to the git
remote or to storage before it has pulled, except `datom_init_repo()`'s first push to a new, empty
remote. A failed fetch stops the command before anything changes. (`.datom_check_git_current()`, which
`datom_sync()` used to run, is deleted: the sync's own pull replaces it.)

**Conflict handling**:
- A conflict only in `.datom/manifest.json`, the usual one when two clones write different tables
  (every write rewrites its `updated_at` and `summary`), is resolved by datom: it rebuilds the file
  from the artifacts' own files and commits the merge.
- Any other conflict stops the command with the files in conflict and, for each conflicted artifact,
  `git checkout MERGE_HEAD -- ...` naming all its datom files; the user resolves their own files,
  `git add`s them and re-runs. Every later datom command repeats the message until the merge is
  finished.
- A merge datom did not start (of a local branch, say) is never finished unasked: every command stops
  until `datom_pull(conn, finish_merge = TRUE)` or `git merge --abort`.
- No automatic merge of concurrent updates to the same artifact.

---

## Project Configuration

### Credential Handling

Credentials are explicit runtime inputs. datom does not treat environment variables as its internal credential contract and never persists secrets as project state. Users may retrieve secret values from `keyring`, standard environment variables, CI secret stores, or another mechanism, then pass those values into store constructors.

Storage credentials are provided via `datom_store_s3()` objects and passed directly to `paws.storage::s3()` clients. Each `datom_conn` holds `client` (data store S3 client) and `gov_client` (governance store S3 client) created from the store's credentials. GitHub credentials are provided via `datom_store(github_pat = ...)` for developer workflows; helpers may fall back to `GITHUB_PAT` or `GITHUB_TOKEN` only when no explicit PAT was supplied.

Secrets are never written to `project.yaml`, metadata JSON, manifests, `ref.json`, `dispatch.json`, git remotes, logs, or unmasked print output.

### .datom/project.yaml

```yaml
project_name: clinical_data
project_description: Shared data repository for analytics
created_at: 2024-01-15
datom_version: 0.1.0

# This file's own format, stamped at init (see below -- it is not the repo's
# schema_version, and it does not move when that one does)
schema_version: 1

# Optional. Present only in a product repo, and then both keys together
mode: product
set: q4-efficacy-product

# Optional. The lowest datom this repo accepts writes from
min_writer_version: 0.1.3
# The one branch whose work is written to storage (from 0.3.0; set at init).
# Absent in a repo made before 0.3.0, which then takes no writes from 0.3.0
publish_branch: main

# Two-component storage configuration
storage:
  governance:
    type: s3
    bucket: org-governance
    prefix: clinical-data/
    region: us-east-1
  data:
    type: s3
    bucket: study-bucket
    prefix: project-alpha/
    region: us-east-1

# Git remotes
repos:
  data:
    remote_url: https://github.com/org/clinical-data.git
  governance:
    remote_url: https://github.com/org/acme-gov.git
    local_path: /path/to/acme-gov

# Sync configuration
sync:
  continue_on_error: true
  parallel_uploads: 4

# Computational environment
renv: false  # renv integration deferred — see Deferred to v2
```

Local backend project.yaml:
```yaml
storage:
  governance:
    type: local
    root: /data/storage
    prefix: project-alpha/
  data:
    type: local
    root: /data/storage
    prefix: project-alpha/
```

**Secrets are never persisted.** The `type` field drives backend dispatch. The two-component structure (governance + data) allows routing files and data files to target different buckets/prefixes.

**This file carries settings a writer must obey, so it declares its own format.** `schema_version` here is the config's number and **nothing else's** -- it is not the repo-wide number stamped into manifests and per-artifact metadata, and it deliberately stays put when that one moves. The point is that an upgrade elsewhere can never refuse a config whose shape never changed. Every site that parses this file checks the number before reading a field out of it, and there are several: opening a connection, the re-read after a migration pull, the set-write gates, and the verb that repoints the data store. An **absent** number means version 1, so no existing repo changes behaviour, and an **unrecognised key is still tolerated** -- this is a hand-edited file, and refusing a key somebody added is not datom's business. That tolerance is the clause a later tidy-up is most likely to break by extending the machine-document vocabulary check to this file; the vocabulary check applies to documents datom writes and owns, never to this one.

| Field | Meaning |
|---|---|
| `schema_version` | The format of **this file**, stamped from the moment the repo is created. Absent means 1. A number above what the build knows stops the read and names the file. |
| `mode` | `product` marks a repo that owns exactly one set and may hold the caller's own code and lockfile. Absent means an ordinary data repo, which is why no `mode: standard` line is ever written -- nothing would consult it. |
| `set` | The name of the set a product repo owns. Written only alongside `mode`, and required with it: one repo holds one set, so the name is the repo's declaration rather than an argument at write time. |
| `min_writer_version` | The lowest datom this repo accepts writes from, compared against the running build before anything is hashed or written. Absent means no floor. A malformed value is refused rather than read as "no floor", because the failure directions are not symmetric. |
| `datom_version` | Provenance -- which datom created the repo. **Never gated on**, because it moves on every harmless upgrade. |

### projects/{project_name}/dispatch.json (governance repo)

Lives in the **governance repository** at `projects/{project_name}/dispatch.json` and mirrored to gov storage at the same key. Routes `datom_read()` to the appropriate language-specific function per context.

```json
{
  "methods": {
    "r": {
      "default": "datom::datom_read"
    },
    "python": {
      "default": "datom.read"
    }
  }
}
```

### .datom/manifest.json

```json
{
  "schema_version": 2,
  "project_name": "STUDY_001",
  "updated_at": "2024-01-15T10:30:00Z",
  "artifacts": {
    "customers": {
      "kind": "table",
      "current_version": "xyz789...",
      "current_data_sha": "abc123...",
      "original_file_sha": "def456...",
      "original_format": "csv",
      "last_updated": "2024-01-15T10:30:00Z",
      "size_bytes": 1048576,
      "version_count": 15
    }
  },
  "summary": {
    "total_tables": 2,
    "total_size_bytes": 3145728,
    "total_versions": 23,
    "total_sets": 0
  }
}
```

**One namespace, typed by `kind`.** Every artifact lives under `artifacts`, keyed by
name, and each entry says what kind of artifact it is. Not two sibling nodes: storage
keys are `{name}/...` regardless of kind, so a set and a table sharing a name would
write the same objects and clobber each other. One namespace makes that a key
collision in a single list rather than an illegal state something has to guard.

The `summary` counters keep the meanings they have always had -- `total_tables`,
`total_size_bytes` and `total_versions` all cover tables only -- and `total_sets` is
the new counter beside them.

**`schema_version` is the format of the file, and a manifest written before it
existed carries none.** An absent field means version 1: the artifact list under
`tables` and no `kind` on any entry. datom converts such a document to the current
shape as it reads it, in memory, and leaves the file alone; a write converts the file
itself and then stamps the version it reached. So a repo is never half in one shape
and half in the other.

**The guarantee runs one way only, and it is worth being exact about which.** A
**newer** build reads an **older** repo -- that is what the conversion buys, and it is
why no manual migration exists. The reverse does not hold across this rename: once
anyone writes, the manifest declares v2, and a build predating the change looks for the
artifact list under a key that is no longer there. It reports an empty repo and does
**not** error. Reading a known table still works, because the data path never touches
the manifest, so what is lost is discovery rather than access. That asymmetry is the
whole reason the format number was introduced first: from here on a build that meets a
document too new for it says so instead of reporting nothing, and the write side refuses
outright rather than producing a file for a shape nobody agreed on.

**A write that converts a manifest says so**, naming what collaborators on an older
datom will see until they upgrade. Conversion is one-way for everyone sharing the repo,
and `datom_validate(fix = TRUE)` reaches it while reading as a repair, so an
unannounced flip would be a silent degradation of somebody else's install.

**Design rationale**: The "current" fields per table enable sync optimization. When `datom_sync_manifest()` runs, it compares local file SHAs against manifest. Only on mismatch does it fetch the full `version_history.json`. For repos with 100-300 tables, this avoids hundreds of S3 GETs on unchanged re-runs.

### projects/{project_name}/migration_history.json (governance repo)

Lives in the **governance repository** at `projects/{project_name}/migration_history.json` and mirrored to gov storage. Records location changes for the project:

```json
[
  {
    "from": "s3://bucket-A/proj/datom/",
    "to": "s3://bucket-B/proj/datom/",
    "migrated_at": "2024-06-01T00:00:00Z",
    "reason": "Bucket consolidation"
  }
]
```

Documentary only — does not drive runtime behavior.

---

## Implementation Details

### Environment Validation

- Credentials validated via store objects (`datom_store_s3()` runs `HeadBucket`)
- `datom_store(github_pat = ...)` determines developer vs reader role
- No env var naming conventions inside datom -- credentials are passed directly via store objects

### Project Structure Validation

- Verify `.datom/`, `.git/`, and `manifest.json` exist
- Validate `input_files/` is flat (no subdirectories)
- Called internally by all operations

### Dispatch Implementation

```r
datom_read <- function(name, version = NULL, context = NULL, conn = NULL, ...) {

  if (is.null(context)) context <- "default"

  # Read dispatch.json from S3 metadata
  dispatch_info <- .get_dispatch_from_s3(conn)

  # Get R method for the specified context
  r_methods <- dispatch_info$methods$r
  if (!context %in% names(r_methods)) {
    stop("Context '", context, "' not found for R")
  }

  func_name <- r_methods[[context]]
  func <- eval(parse(text = func_name))

  # Call with R conventions, forwarding extra parameters
  func(conn, name, version, ...)
}
```

### Storage Abstraction Layer

Business logic calls generic `.datom_storage_*()` functions that dispatch to backend-specific implementations based on `conn$backend`:

| Generic Function | S3 Implementation | Local Implementation | Purpose |
|---|---|---|---|
| `.datom_storage_upload()` | `.datom_s3_upload()` | `.datom_local_upload()` | Upload file to storage |
| `.datom_storage_download()` | `.datom_s3_download()` | `.datom_local_download()` | Download file from storage |
| `.datom_storage_exists()` | `.datom_s3_exists()` | `.datom_local_exists()` | Check if key exists |
| `.datom_storage_read_json()` | `.datom_s3_read_json()` | `.datom_local_read_json()` | Read JSON from storage |
| `.datom_storage_write_json()` | `.datom_s3_write_json()` | `.datom_local_write_json()` | Write JSON to storage |

The dispatch layer lives in `R/utils-storage.R`. Each function takes a `conn` (or governance sub-connection via `.datom_gov_conn()`) and a storage key. The `backend` field on `conn` determines which implementation is called via `switch(conn$backend, s3 = ..., local = ...)`.

Local backend functions live in `R/utils-local.R` and use `fs::` for all filesystem operations. Storage keys are resolved to full paths via `.datom_local_path(conn, key)` = `fs::path(conn$root, .datom_build_storage_key(conn$prefix, key))`.

Adding a new backend (e.g., GCS, Azure) requires:
1. Creating a new store constructor
2. Implementing the 5 backend functions
3. Adding a `switch()` case in each dispatch function
```

### Governance Repository Contract

> **GOV_SEAM lift-out (datom side) completed 2026-06-20** (spec `gov-seam-liftout`).
> The governance **write** surface has been removed from datom and now lives in the
> companion package `datomanager`. datom retains all gov **reads** and the data-side
> teardown/attachment helpers. The seam is no longer a set of in-datom helpers tagged
> `# GOV_SEAM:` — it is now the package boundary itself. The inventory below is retained as
> the **port contract** the companion reimplements (behaviour-equivalent, with its own
> git2r + storage IO; see `dev/datomanager_scope.md`). The pre-removal helper bodies are
> recoverable from git history at the commit before the `gov-seam-liftout` merge.
>
> **Removed from datom** (5 exports + 9 internal write helpers):
> `datom_init_gov()`, `datom_attach_gov()`, `datom_decommission()`, `datom_sync_dispatch()`,
> `datom_pull_gov()`; `.datom_gov_commit/push/pull`, `.datom_gov_write_dispatch/write_ref`,
> `.datom_gov_register_project/unregister_project`, `.datom_gov_record_migration`,
> `.datom_gov_destroy`.
>
> **Retained in datom:** the six gov-**read** helpers (`.datom_gov_clone_exists/open/init`,
> `.datom_gov_validate_remote`, `.datom_gov_list_projects`, `.datom_gov_project_path`), the
> `R/ref.R` resolvers, `datom_projects()` and `datom_pull()` (now data-repo-only).
>
> **Added in datom:** `datom_repo_attach_governance()` (exported; the C4-compliant data-side
> `governance.json` write that `datomanager::gov_attach()` calls) and the internal
> `.datom_sync_data_metadata()` (the data-only half split out of the old
> `datom_sync_dispatch()`; called by `datom_validate(fix=TRUE)` and `datom_write(NULL,NULL)`).
>
> The remainder of this section documents the **port contract** (what datomanager must
> preserve), not datom's current surface.

The governance repository is a port surface. Before the lift-out, datom owned both gov and
data writes behind a tagged seam in `R/utils-gov.R`. The companion package (`datomanager`)
now owns governance write operations. See `dev/datomanager_scope.md` for the full scope.

**Gov-read helpers stay in datom** (`.datom_resolve_ref()`, `.datom_resolve_ref_from_clone()`,
`.datom_gov_list_projects()`, dispatch reads) — datom always needs to read gov regardless of
who writes it.

**Port contract — write operations the companion reimplements:**

| Operation | Purpose |
|---|---|
| clone/open gov repo | Clone or open the gov repo at `gov_local_path`; validate remote URL on existing dirs. |
| commit | Stage + commit on the gov clone. |
| push | Push gov clone to remote (pull-before-push). |
| pull | Fetch + fast-forward gov clone. |
| write dispatch | Write `projects/{name}/dispatch.json` to gov clone + storage. |
| write ref | Write `projects/{name}/ref.json` to gov clone + storage. |
| register project | Create `projects/{name}/` folder + initial files; commit + push. |
| unregister project | Remove `projects/{name}/`; commit + push. |
| record migration | Append to `projects/{name}/migration_history.json`; commit + push. |
| destroy gov | Tear down whole gov repo + storage. Refuses if registered projects exist unless forced. |

**Commit message conventions (gov repo).** Stable contract — readers/auditors can grep history; the companion package must preserve these strings:

| Operation | Message format |
|---|---|
| `register_project` | `Register project {name}` |
| `unregister_project` | `Unregister project {name}` |
| `write_dispatch` | `Update dispatch for {name}` |
| `write_ref` | `Update ref for {name}` |
| `record_migration` | `Record migration for {name}: {summary}` |

**File initialization.** `.datom_gov_register_project()` creates `projects/{name}/` with three files: `dispatch.json` (default methods), `ref.json` (current data location), and `migration_history.json` (initialized as empty `[]`; appended to by `.datom_gov_record_migration()`).

**Migration ordering.** Migration events are prepended (most-recent-first) so the head of `migration_history.json` is the active record.

**Decommission scope matrix.** Three distinct teardown operations exist; their scopes do not overlap (post-lift-out ownership shown):

| Operation | Scope | Caller | Implementation |
|---|---|---|---|
| **Data-repo delete** | one project's data repo + clone | datom public API | `datom_repo_delete(conn, confirm = "{name}")` (guards governed projects unless `force_gov_attached = TRUE`) |
| **Project decommission** | one governed project (data + gov) | datomanager | `gov_decommission()` — orchestrates `datom_repo_delete()` + `datom_storage_delete_prefix()`, then prunes gov |
| **Gov decommission** | whole gov repo + storage | datomanager | gov-destroy (companion-owned; was datom's sandbox-only `.datom_gov_destroy()`) |
| **Sandbox teardown** | dev playground | `dev/dev-sandbox.R` | `sandbox_down(env, scope = ...)` (solo path uses `datom_repo_delete()`; gov path now requires datomanager) |

**Concurrency.** Two developers writing gov state for the same project simultaneously could conflict on push. The gov-write layer (now in datomanager) relies on git's standard pull-before-push discipline; explicit lock mechanism deferred (see Deferred to v2).

**Future companion package.** The companion package will own:
- The full gov lifecycle (init, register, unregister, destroy) as user-facing functions.
- CODEOWNERS automation on `projects/{name}/` for self-serve project ownership without a platform-team gatekeeper.
- Access-point provisioning (works with `datomanager` for IAM-enforced reads).
- Concurrency primitives if needed (advisory locks on `projects/{name}/`).

datom will remain a client: reading gov state freely, writing only via the seam helpers — which the companion will replace with thin shims that delegate to its own implementations. **Do not** introduce a plugin/registry mechanism inside datom for this; the seam contract + tagged helpers are sufficient and avoid premature abstraction.

---

## Performance & Security

### Performance Optimizations

**Implemented:**
- Use HEAD requests for existence checks
- Hash original files to avoid re-reading
- Skip unchanged files via `original_file_sha` comparison
- Manifest current SHAs avoid version_history.json fetches for unchanged tables

**Planned — not yet implemented:**
- Enforce `max_file_size_gb` from project.yaml (config exists, enforcement not wired)
- Parallelize multi-file operations (`parallel_uploads` in project.yaml, not yet used)

### Security Considerations

- Never store credentials in files
- Accept secrets explicitly through store constructors; callers may source them from keyrings, standard environment variables, CI secret stores, or other runtime mechanisms
- Use explicit secrets before env-var fallback when both are available
- S3 metadata is read-only for data readers
- Validate all paths for traversal attacks
- Respect configured file size limits (**Planned** — `max_file_size_gb` stored in project.yaml but not enforced at runtime)

### Connection Architecture

- `datom_conn` S3 class wraps project_name, root, prefix, region, client, gov_client, path, role, endpoint, backend, and the governance-scoped fields (`gov_root`, `gov_prefix`, `gov_region`, `gov_backend`, `gov_local_path`), plus `data_repo_url`, `github_pat`, `github_api_url`
- **Twelve-field interface contract (C6)** — present on every conn (solo or governed; gov-scoped fields MAY be NULL on solo): `gov_local_path`, `gov_root`, `gov_prefix`, `gov_region`, `gov_backend`, `gov_client`, `github_pat`, `project_name`, `backend`, `root`, `prefix`, `region`. This is the surface `datomanager` reads; keep it stable.
- `gov_backend`: governance storage backend (`"s3"` or `"local"`), set from the governance store component **independent of the data backend**. `.datom_conn_for(conn, "gov")` resolves gov-scoped storage dispatch from `gov_backend` (NOT `conn$backend`), so mixed-backend projects (e.g. data on S3, gov on local) route each scope correctly. NULL on solo projects.
- `root`: storage root — S3 bucket name or local directory path (was `bucket` pre-Phase 12)
- `client`: S3 client for data store (NULL for local backend); `gov_client`: S3 client for governance store (NULL for local)
- `backend`: storage backend type (`"s3"` or `"local"`), used by `.datom_storage_*()` dispatch
- Two modes: **developer** (has local repo path + git) and **reader** (S3 only, no local repo)
- Role derived from composite store: `github_pat` present → developer; absent → reader
- `datom_get_conn(path = ...)` reads two-component `.datom/project.yaml` (developer path)
- `datom_get_conn(store = ..., project_name = ...)` builds connection from store (reader path)
- Credentials passed directly to `paws.storage::s3()` — no env var bridge
- `endpoint`: optional S3 endpoint override stored in conn; when set, all `.datom_s3_*` calls route through it. Used by datomanager to enforce S3 access point routing.
- datom writes no git identity into a repo's config: `datom_init_repo()`, `datom_clone()` and the gov clone set only `http.followRedirects`. Every commit and pull merge gets an explicit signature from `.datom_git_signature()`, resolved at that moment: git's own identity when complete, otherwise each missing half (a name or email that is not valid UTF-8 counts as missing) replaced by the placeholder `datom <datom@noreply>`, with a note once per R session. The version-history `author` is the same signature. Before resolving, it removes from the repo's own config any key older datom saved with exactly the placeholder value (each key independently) and says so; a real identity is left alone (#131)

### Dependency Strategy

- `paws.storage` (Imports): S3 operations (HeadBucket validation, S3 reads/writes) — lightweight, avoids pulling full `paws`. Note: `sts` is NOT in `paws.storage` (it's in `paws.security.identity`); validation uses HeadBucket only.
- `httr2` (Imports): GitHub REST API (repo creation, PAT validation)
- `git2r` (Imports, >= 0.33.0): git operations. Installed with datom; a storage-only reader runs none of them. `.datom_check_git2r()` still checks for it, and for the minimum version, at runtime

---

## Supported File Formats

Via `rio::import`: CSV, TSV, Excel, SAS, Parquet, SPSS, Stata, etc.

All stored as parquet regardless of input format.

**Optimized for**: Clinical/scientific datasets that are wide (many columns) but not excessively large (typically MB to low GB range), enabling quick fetching and efficient versioning.

---

## Validation & Testing

### Validation Requirements

**Initialization (Data Developers)**:
- Store-provided storage credentials and `github_pat`
- GitHub PAT permissions and remote access
- S3 bucket existence and write permissions
- Git identity is not required: a missing `user.name` or `user.email` falls back to the placeholder at commit time (see Connection Architecture above)
- Validate prefix doesn't conflict with existing data

**Connection**:
- Data developers: Validates git + S3 access (`github_pat` present on store)
- Data readers: Validates S3 read access only
- Auto-detects user type based on `datom_store()` role
- Resolves data location from ref.json at governance store

**Operations**:
- Project structure check before all operations
- Input files directory must be flat (no subdirectories)
- File format support via rio::import
- Valid datom names (filesystem safe)
- File size check against configured limit
- Metadata sync verification after deployment

### Testing Coverage

- **Unit**: SHA computation (sorting optional, OFF by default for data; alphabetical for metadata), dispatch, metadata operations, ref.json resolution
- **Integration**: Full workflow, S3 metadata access, sync verification, migration scenarios
- **Edge cases**: Network failures, corrupt files, missing metadata, concurrent writes, ref.json migration warnings

---

## Extensibility

### Future Extensions via Routing

| Extension | Package | Description |
|-----------|---------|-------------|
| Access Control | datom_auth | Role-based table access, row/column filtering |
| Performance | datom_cache | Local caching layer |
| Sampling | datom_utils | Read subsets of large tables |
| Multi-language | datom (Python) | Python implementation |

### Storage Backend Extensibility

- **Implemented**: AWS S3 (via `paws.storage`) and local filesystem (`datom_store_local()` via `fs`)
- **Planned**: Google Cloud Storage, Azure Blob Storage
- Architecture uses `.datom_storage_*()` dispatch layer keyed on `conn$backend`; adding a backend requires implementing 5 functions + a store constructor

### Query Interface Extensibility

The routing layer supports future queryable backends (Iceberg, S3 Tables, DuckDB):

```json
{
  "methods": {
    "r": {
      "default": "datom::datom_read",
      "query": "datom_query::read_filtered"
    }
  }
}
```

```r
# Future: query with filters instead of fetching full table
datom_read(conn, "customers", 
          version = "xyz789", 
          context = "query", 
          filter = "age > 30",
          columns = c("id", "name"),
          limit = 100)
```

All `...` params forwarded to routed function — enables API calls, SQL queries, or filtered reads without changing the core interface.

### Deferred to v2

- Table-level routing overrides (repo-level only for v1)
- Managed migration via `datom_migrate()` (manual external copy for v1)
- Queryable backends (Iceberg, S3 Tables)
- **Integrity state tracking** (`.datom/state/` directory with per-operation JSON): **decided against in #155.** A record of each write in progress would be one more file to keep right, and a crash can leave it wrong; the marks each step already leaves in git and storage (an uncommitted file, a commit GitHub lacks, a manifest row storage lacks) say how far an earlier run got, so a command works them out instead (see "Write Ordering & Resilience"). State tracking could still add value for debugging or audit at scale. Reference schema if revisited:

  ```json
  {
    "operation_id": "op_12345",
    "table": "customers",
    "data_sha_at_commit": "abc123",
    "data_sha_before_s3": "abc123",
    "data_sha_after_s3": "abc123",
    "integrity_hash": "sha256(data + metadata)",
    "stage": "completed",
    "timestamp": "2024-01-15T10:30:00Z"
  }
  ```
- ~~**Git commit SHA in version_history.json**~~ -- **SHIPPED**, as `commit_sha` on each entry in the **storage copy only**; see "`commit_sha`: why the two copies of this file differ on purpose" above. The two approaches recorded here were *local + storage enrichment* (preferred at the time) and *storage-only enrichment* (dismissed as fragile, because deleting the stored file would lose every commit link with no way back). What shipped is the second one plus the recovery the first was preferred for: the value is **re-derived from git history** by rehashing each committed `metadata.json`, so a lost stored copy is rebuildable and the clone's tracked file never has to be dirtied. Enriching the tracked copy turned out to be impossible rather than merely awkward -- that file is committed inside the commit that would name it -- which is what settled the choice.

- **Session metadata caching**: Could reduce S3 GETs for repeated reads within a session. Requires careful invalidation design — deferred until the trade-offs are well understood.
- **renv integration** in `datom_init_repo()`: Currently deferred; `renv` field in project.yaml defaults to `false`.
- **Gov repo concurrency primitives**: Two developers running `datom_sync_dispatch()` simultaneously rely on git pull-before-push to resolve. Advisory locks on `projects/{name}/` (e.g., a short-lived lock file committed and removed) deferred until contention is observed.
- **CODEOWNERS automation on `projects/{name}/`**: Self-serve project ownership without a platform-team gatekeeper. Will live in the future governance companion package, not datom.
- **Companion governance package** (`datomanager`): Will own the full gov lifecycle (init, register, unregister, destroy) and data migration as user-facing functions, replacing datom's `# GOV_SEAM:` helpers with thin shims. The seam contract (helper inventory + commit message conventions, see "Governance Repository Contract") is the port surface to preserve. Do not introduce a plugin/registry mechanism inside datom for this -- the tagged seam is sufficient. Scope: `dev/datomanager_scope.md`.
- **`datom_migrate_data()`**: Managed migration (data copy + ref.json update + `.datom_gov_record_migration()` invocation in one atomic operation). Deferred; today migration is manual (external `aws s3 sync` + `datom_sync_dispatch()`).

### Multi-Developer Collaboration (Implemented)

Team workflows are fully supported:

- **S3 namespace safety check** in `datom_init_repo()`: Verifies target S3 namespace is unoccupied before writing. `.force = TRUE` overrides for intentional takeover.
- **`project_name` in manifest.json**: Enables namespace collision detection. `datom_validate()` cross-checks manifest's `project_name` against `conn$project_name`.
- **`datom_pull()`**: Git pull (fetch + merge). Git is the source of truth for all metadata.
- **`datom_clone()`**: Wraps `git2r::clone()` + `datom_get_conn()` — the recommended way for teammates to join a repo.
- **Pull-before-push discipline**: `.datom_git_push()` auto-pulls before pushing. `.datom_check_git_current()` detects stale state at `datom_sync()` entry.
- **Vignettes**: the *Get Started* / *Scale Up* / *Govern* article track walks the team workflow end-to-end (start at *Getting Started*; the *Second Engineer Joins* article covers pull-before-push and conflict recovery). *Credentials in Practice* is the credentials reference.

---

## Key Differences from the pins-based daapr Approach

daapr (dpbuild, dpdeploy, dpi) keeps using pins and runs in parallel with datom; this table compares the two designs, it is not a migration plan.


| Aspect | Current (pins) | datom |
|--------|---------------|------|
| Metadata source | Storage-native | Git-first |
| Storage format | RDS (R lists) | Parquet (language-agnostic) |
| Versioning | pins versioning | Content-addressable (SHA) |
| Reader access | Needs pins | S3-only access |
| Cross-language | R only | R + Python planned |
| Configuration | Package-specific | Standard env vars |
| Read interface | Package-specific | Unified with routing |
| Location | Stored in metadata | Explicit via ref.json at governance store |
| Migration | Manual | ref.json update + data copy |

---

## Summary

datom provides robust data versioning optimized for clinical data science workflows where reproducibility is paramount. Designed for analytical environments with many evolving tables (50-100+), datom makes version tracking seamless for datasets that are large in breadth but manageable in size.

**Key architectural decisions**:

1. Single read function (`datom_read()`) with routing for all access patterns
2. **datom version = metadata_sha**: uniquely identifies (data, metadata) pair
3. **Direct credential passing**: Store objects provide credentials directly to S3 clients — no env var indirection
4. Multi-language support via routing layer (R first, Python planned)
5. Storage agnostic design (S3 + local filesystem, extensible via `.datom_storage_*()` dispatch)
6. Optimized for clinical/scientific workflows with many tables
7. One repository per project with optional bucket prefix support
8. Version ids computed from values (`datom-mv1`), with keys in byte order
9. Manual conflict resolution for rare concurrent write scenarios
10. Explicit data location via ref.json at governance store
11. project.yaml authoritative; dispatch.json and S3 metadata derived
12. Two-store architecture: governance (dispatch, ref, migration history) and data (manifest, tables)

This architecture keeps datom focused on core versioning while providing clear extension points for enterprise features. datom is the foundational layer for reproducible analytical workflows; packages built on it (a product layer, datomanager for governance) add the rest.
