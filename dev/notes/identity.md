# Engineering notes: identity

Version identity: how table versions (cv1) and set versions (sv1) are hashed. Read before touching the hashing code.
Loaded when `hashable.R`, `hashable-set.R` or `utils-sha.R` is open (`.kiro/steering/notes-identity.md`). Every note, and where it lives: `dev/engineering-notes.md`.

### `writeBin()` on text converts to the session's encoding

`writeBin(x, raw())` on a character vector converts each string to the session's encoding before
writing it, unless `useBytes = TRUE`. In a session without a UTF-8 locale an accented value became
`caf<U+00E9>` on its way into `data_sha`, although it was marked UTF-8 and the stored Parquet held
it correctly. `charToRaw(enc2utf8(x))` does not convert, so column names, factor labels read
through it and `datom-sv1` were right. Anything hashed or stored takes the bytes as they are.
Found by writing the same table in a UTF-8 and a `C` session and comparing the ids (#169).

### datom-mv1: the version id, from values

A metadata document that names `version_algo: "datom-mv1"` is hashed from its parsed values
(`R/hashable-metadata.R`); one with no `version_algo` by the earlier JSON-text recipe
(`.datom_metadata_sha_from_fields()`), which stays unchanged.

- `dev/datom_mv1_reference.R` states the byte rules, and
  `tests/testthat/fixtures/mv1_vectors.json` pins 35 ids. Neither is edited: a mismatch is a bug
  in the package. A different id for the same values is a new method with a new name, and
  raises the writer floor.
- The encoder takes a document in memory as well as parsed, so both must give one id: a vector of
  length other than one is an array, a named vector is a programming error, and `colnames` alone
  turns a lone string into a list of one. A classed or named scalar is refused, which is why
  parent and lineage values are made plain strings before they are recorded.
- Anything that computes an id over a stored document must parse it with
  `simplifyVector = FALSE`: otherwise `["a"]` becomes `"a"`, another id.

### A radix sort compares a Latin-1 string by its Latin-1 bytes

`order(method = "radix")` and `sort(method = "radix")` do not convert to UTF-8 first. A string
marked Latin-1 (e-acute, one byte `e9`) sorts after a UTF-8 e-circumflex (`c3 aa`); written in
UTF-8 it sorts before it. Call `enc2utf8()` on the keys before ordering anything that is hashed or
stored in that order, as `.datom_record_parents()` does. Text all in one encoding orders the same
either way, so a test needs both marks in one collection.

`datom-sv1` did not convert before 0.3.0, so a set whose tags mixed the two marks got another
`data_sha` than the same set read back. `.datom_sv1_strset()`, `.datom_sv1_map()`, the reference
script and the tag tidy steps in `set.R` now do. The tidy steps matter as much as the hash: they
decide the order in the file, and one `data_sha` must have one spelling there.

### datom-cv1 identity (issue #72, landed pre-0.1.0)

Harvested from the spec's work-handoff at completion. The *design* lives in
`dev/datom_specification.md` ("The Three SHAs", "Table Identity = data_sha") and
`vignette("design-version-shas")`; these are the implementation traps.

- **`dev/datom_cv1_reference.R` is the byte-layout single source of truth**, not
  `.datom_canonical_hash()`. It is standalone base R + `digest`, Rbuildignored, pure ASCII, and
  running it prints the goldens (numeric `050d620a...`, mixed `47c94f30...`) and passes 30/30
  self-tests. The package implementation must stay byte-identical to it; the Property 11 parity
  test in `test-utils-sha.R` enforces that and skips when `dev/` is absent -- which means it
  skips under `R CMD check`, i.e. in **every** matrix job. That gap is now covered by
  `.github/workflows/cv1-reference-parity.yaml`, which runs the same file from the source tree
  (where `dev/` exists) on x86_64 AND arm64 and fails if anything skips. If parity ever reddens,
  fix the package, not the reference.
- **Base R's decimal->double conversion is not correctly rounded, and the variable is
  `long double` WIDTH, not architecture.** `R_strtod5()` (`src/main/util.c`) accumulates digits
  into an `LDOUBLE` accumulator and scales by a power of ten; `LDOUBLE` is `long double` unless
  the build lacks it. So: x86_64 (80-bit x87) and aarch64-**Linux**/s390x/riscv64 (128-bit quad)
  agree with correct rounding on everything tested, while **Apple-silicon macOS**, 32-bit ARM, and
  any `--disable-long-double` build (**CRAN's noLD check flavour**) deviate. Linux and macOS on
  the same arm64 chip therefore land on *opposite* sides -- do not reason about this as
  "ARM vs Intel". Detect the local build with `.Machine$sizeof.longdouble` (`8` = no extra
  precision; this workspace reports 8). Accepted R behaviour, not a bug: CRAN maintains noLD
  precisely because results differ, and `?NumericConstants` promises only grammar, never correct
  rounding.
  - **The rule for when it deviates**: whenever `mantissa * 10^expn` cannot be produced by a
    single correctly-rounded operation at the platform's `LDOUBLE` precision -- the accumulated
    mantissa exceeds the significand, or `10^|expn|` is not exactly representable. `10^22` is the
    largest exactly-representable power of ten in a double, `10^23` the first that is not (both
    verified locally), which is exactly why a bare `1e-23` is the first one-digit value to drift
    here.
  - **There is NO fast/exact path keyed on digit count.** `strtod_EXACT_CLAUSE` in the R sources
    is a `> 2^53-1` accuracy-loss guard active only when the caller passes `exact`
    (`type.convert(numerals=)`), not a rounding shortcut. `0.1` and `1e15` come out exact
    *emergently* -- one rounding instead of two. An earlier revision of this note implied a fast
    path; that was a misreading.
  - **x86_64 is a de facto reference, not a provable one.** Clinger (PLDI 1990) proves no
    fixed-precision parser can be correctly rounded for all decimals; correctness needs guard bits
    plus a bignum fallback, which `R_strtod` lacks. Ground truth is a bignum parser -- CPython's
    `float()` (David Gay) or `fast_float`.
  - **Measured here** (arm64 macOS, `sizeof.longdouble == 8`): swept 3792 decimal strings (six
    mantissas x exponents -330..308) against exact rational arithmetic -- 3057 disagreed and R was
    the farther-from-true side in **every one**, never the reverse, never a tie. First drift by
    mantissa: `1` at `e=-23`, `1.5` at `e=-22`, `2.718281828459045` at `e=-11`,
    `3.14159265358979` and `9.87654321098765` at `e=-9`. Reproduce with throwaway scripts: R dumps
    `writeBin()` bits per string, then compare against `struct.pack("<d", float(s))` and
    adjudicate with `fractions.Fraction`. **That is a measuring instrument, not a second
    implementation of the hash** -- Task 1.9's rule (the standalone R reference is the single
    golden source; never bootstrap goldens from another language) is untouched, because nothing
    in the measurement computes a golden.
  - **Reader guidance**: `read.csv`/`scan` share `R_strtod` (same exposure).
    `data.table::fread` has its own parser that is *also* not correctly rounded and whose errors
    **differ** from base R's (`data.table` issue #4461) -- it is not a fix. `arrow`'s CSV reader
    uses `fast_float` (correctly rounded, platform-independent) and parquet stores the doubles
    themselves, so arrow/parquet is the portable path. `readr`/`vroom` is unverified.
  - **Exact literals without a dependency**: C99 hex floats, documented in `?NumericConstants`.
    Verified locally: `0x1.999999999999ap-4` is bit-identical to `0.1`, `0x1.fcp+996` is a large
    value with no base-10 rounding. Usable in fixtures where a decimal literal would not be safe.
- **Never put a many-digit or extreme-exponent decimal literal in a golden fixture -- it makes the
  golden architecture-dependent.** `1e300` in the numeric golden fixture passed on arm64 macOS
  and failed on x86_64 Linux + Windows with the same wrong hash, because R's `R_strtod`
  accumulates extreme-exponent decimals in a `long double`: 80-bit extended on x86_64 (correctly
  rounded) but 64-bit on Apple arm64, which lands `1e300` **4 ULP** off. The encoder was
  innocent -- the divergence happens in the parser, before any datom code runs. Build extreme
  magnitudes parse-exactly instead: powers of two (`2^999`, verified zero-mantissa) or
  `.Machine$double.xmax` / `double.xmin` (IEEE-754 fixed constants). Small-exponent decimals
  like `0.1` take the exact fast path and are portable, so they can stay. Related trap: on arm64
  `2^999` does **not** survive `as.numeric(sprintf("%.17g", 2^999))` -- the round-trip goes back
  through the same broken path -- so never regenerate a fixture value via text.
- **Debugging a cross-platform hash mismatch: pin the payload bytes, not just the hash.** A
  golden-hash failure says "something differs"; it took an exhaustive single-byte search
  (96 x 255), a +/-3 ULP search, and a set of structural hypotheses to *fail* to find the cause
  locally, because the real difference was 4 ULP across two slots at once. What settled it was
  running a standalone probe on the other architecture that printed the parser's bit patterns
  per value, then the payload, then each intermediate digest -- the first diverging line names
  the stage. The "golden numeric fixture is parse-exact" test now pins those payload bytes
  permanently, so the next occurrence reports which value moved instead of only that the hash
  did.
- **`R/hashable.R` detection order is load-bearing.** `.datom_column_kind()` dispatches in a
  fixed order and reordering it silently changes hashes. In `.datom_hash_recourse()`, the
  `POSIXlt`, `sfc`, and nested-data-frame checks are deliberately hoisted **above** the generic
  list rules -- all three are lists underneath, so below the generic rule their specific (more
  useful) recourse would be unreachable. Do not "tidy" them back down.
- **cli dot-literal, concrete instance**: splice the allowlist as
  `{.val {(.datom_import_formats)}}`. Without the inner parens cli reads the leading dot as a
  style name and the message breaks. The design doc's message block omits the parens; they are
  required.
- **`.datom_import_format_recourse()` returns rendered plain text** (via `cli::format_inline()`),
  which is what lets the identical string land in a cli abort bullet AND in the `error` cell of
  the manifest data frame with no markup drift. Keep it markup-free.
- **`data_sha` recompute formula** -- lifted verbatim from `.datom_canonical_hash()`; copy it,
  do not paraphrase, or an assertion drifts from the implementation. Lives in the
  "`.datom_canonical_hash` returns data_sha only" test in `test-utils-sha.R`. The per-column
  digests come from `.datom_col_digest()` directly, since they are no longer returned or stored:

  ```r
  shas   <- vapply(names(df), function(n) .datom_col_digest(n, df[[n]]),
                   character(1), USE.NAMES = FALSE)
  header <- c(charToRaw("datom-cv1"),
              writeBin(as.double(c(nrow, ncol)), raw(), size = 8L, endian = "little"))
  recompute <- digest::digest(c(header, charToRaw(paste(shas, collapse = ""))),
                              algo = "sha256", serialize = FALSE)
  ```

  `writeBin()` over a length-2 vector is one call, i.e. `f64le(nrow) || f64le(ncol)`. If this
  assertion ever reddens, the byte layout changed -- fix the code, not the test.
- **Token-precise scanning for a `*_sha` rename sweep.** `grep -v "original_file_sha"` filters
  whole *lines*, so it hides a bare token sharing a line with a legitimate one (e.g.
  `customers = list(original_file_sha = file_sha)`). macOS BSD `grep` has no `-P`, so use perl:
  `perl -ne 'print if /(?<!original_)(?<!parquet_)\bfile_sha\b/'`. And `\bfile_sha\b` alone is
  still not enough: `_` is a word character, so it does **not** match inside
  `.datom_compute_file_sha` or `tbl_file_sha`. Rename functions first, then sweep bare tokens,
  then scan the function-name forms separately.
- **`devtools::document()` handles renamed internal helpers by itself.** roxygen2 tracks the
  pages it generated and deletes the stale `.Rd` on rename -- no `git rm` needed. (An earlier
  note claimed otherwise; verified false by running it.)
- **Test fakes avoid new Suggests**: `hms` / `ITime` / `integer64` columns are faked with
  `structure(..., class = ...)`, and the same trick renders the vignette's `sf`/`units`/`zoo`
  recourse rows -- dispatch is on the class tag, so a bare structure is enough.
- **The `metadata_sha` goldens are now builder-derived, and the old hand-written one carried a field
  datom never writes.** `59f1f1d9...` pinned a fixture containing a `name` key -- which no builder
  emits, since `metadata.json` is written as exactly the object `.datom_build_metadata()` produced
  (the `name` in `datom_write()` is its return value) -- and lacking `colnames`, which every builder
  emits. Under allowlist selection that hash changed while **no stored identity moved**, so the
  fixture was reused for the property that changed it: an unknown extra field is ignored, pinned at
  the no-`name` value `cce751b3...`. The load-bearing goldens are now
  `builder-derived metadata_sha goldens are stable`, built through the real builder with and without
  its conditional fields. Lesson worth carrying: **a pinned identity fixture must be a document the
  package can actually write**, or it pins the behaviour of a shape that does not exist. (Superseded
  instruction: "keep that fixture as-is or the golden needs re-deriving".)
- **An acceptance gate can have a legitimate false positive; scope the gate, do not edit the
  source.** `grep -rn "as.data.frame" R/utils-sha.R` will never be empty: the one hit is the
  roxygen line documenting the invariant ("no `as.data.frame()` or coercion, and never invokes
  arrow"). The gate's intent is that no *executable* coercion exists, which the comment asserts.
  Pipe through `grep -vE ":[0-9]+:[[:space:]]*#"` and record the documented match. Deleting the
  comment to satisfy a literal grep would delete the statement of the invariant.

### datom-sv1 set identity (issue #89, spec `.kiro/specs/datom-sets/`)

The set-content hash. Design lives in the spec (`requirements.md` R2, `design.md` 7); these are the
implementation traps.

- **`dev/datom_sv1_reference.R` is the normative byte layout**, exactly as
  `dev/datom_cv1_reference.R` is for tables: standalone (base R + `digest`), Rbuildignored, ASCII,
  self-testing, and it prints the goldens. `R/hashable-set.R` must stay byte-identical to it. The
  parity test in `test-hashable-set.R` skips when `dev/` is absent -- i.e. under **every**
  `R CMD check` job -- so `.github/workflows/cv1-reference-parity.yaml` (which covers cv1 **and**
  sv1 despite its name) is what actually enforces parity, from the source tree, on x86_64 and arm64.
  **The goldens are published, so the encoding is frozen**: a failing golden means the code drifted,
  and a deliberate change is a `datom-sv2` bump with a new `hash_algo`, not an edit.
- **sv1 shares NO primitive with cv1 -- do not reach for `.datom_encode_numeric()`.** There are no
  numbers in a set payload and no length prefixes anywhere (every intermediate is a fixed 32 bytes,
  so `h("a")||h("b")` at 64 bytes cannot collide with `h("ab")` at 32). The only common ground is
  `digest::digest(..., algo = "sha256", serialize = FALSE)`.
- **A NAMED list in a value position must be refused, and this is the trap worth remembering.**
  Element-wise, `list(b = "c")` and `list("c")` are indistinguishable -- both are a one-element list
  holding one string -- so an encoder that checks only elements hashes `{"a": {"b": "c"}}`
  *identically* to `{"a": ["c"]}`. The inner key then sits outside identity, and two different
  payloads share one `data_sha` and therefore one storage address. The guard is
  `is.list(v) && !is.null(names(v))` in `.datom_sv1_as_strings()`. Same reasoning drives the other
  two refusals: an unexpected field at the payload root or in a member record aborts rather than
  being ignored, because an ignored field is content that never enters identity.
- **Intermediates are raw 32-byte vectors, not hex.** Hex appears in exactly two places, both named
  by the spec: the member-digest collation key and the final `data_sha`. Byte order and lowercase-hex
  C-locale order agree, so `order(hex, method = "radix")` and sorting the raw bytes give the same
  result -- but keep the hex spelling, since that is what the specification pins.
- **`is.na()` on a closure warns instead of answering**, so the `NA` refusal sits *after* the
  type gate, with one exception hoisted above it: an all-`NA` **logical** (a bare `NA`) is caught
  first so it gets the "omit the field instead" advice rather than a type error. A
  `tags = list(t = mean)` fixture is what surfaced this, against a suite held at WARN 0.
- **Both empty spellings must agree**: `strset(list())` == `strset(character(0))` == `h(0x02)`, and
  `map(list())` == `map(NULL)` == `h(0x03)`. `[]` and `{}` are the parsed-JSON forms, and write/read
  agreement depends on the R and parsed spellings hashing equal. The encoder must not lean on
  "an empty tag value is dropped upstream" -- that is exactly how an encoder breaks silently the day
  the upstream rule moves. (That upstream rule was itself stated two ways for a while: the spec said
  both "refused by validation" and "the key is dropped". The tidy wins; corrected 2026-09-10.)
- **Where the encoder stops.** It refuses only what it cannot encode without losing content. Grammar
  enforcement with user-facing recourse -- which key is wrong, what types are allowed, whether two
  members share an `id` with conflicting tags -- belongs to `.datom_validate_members()` and
  `datom_write_set()`, the only places that see a whole payload and the caller's intent.
- **Sorting is `method = "radix"` everywhere**, i.e. C-locale byte order, for the same
  locale-independence reason `.datom_compute_metadata_sha()` uses it. No Unicode normalization is
  applied anywhere in the identity path: NFC and NFD are different tags, deliberately, because
  normalization tables are versioned Unicode data. The bytes sorted are the ones the string is
  marked with, so sv1 converts first (see "A radix sort compares a Latin-1 string by its Latin-1
  bytes" above).

