# Internal helpers for SHA computation, metadata operations, and lineage validation


#' Validate source_lineage Field Structure
#'
#' Checks that `source_lineage` is either NULL or a list of entries each
#' containing the fields `project`, `table`, and `version_sha`. Extra fields are
#' allowed. Every field of an entry, an extra one included, has a name that is
#' not empty, not `NA` and not used twice, and holds one non-empty string that
#' is not `NA`. Aborts with a cli error pointing to the first invalid entry.
#'
#' @param x Value to validate.
#' @return Invisibly TRUE if valid.
#' @keywords internal
.datom_validate_source_lineage <- function(x) {
  if (is.null(x)) return(invisible(TRUE))

  if (!is.list(x) || (length(x) > 0L && !is.null(names(x)))) {
    cli::cli_abort(
      "{.arg source_lineage} must be a list of entry lists, not a named list."
    )
  }

  required_fields <- c("project", "table", "version_sha")

  for (i in seq_along(x)) {
    entry <- x[[i]]
    if (!is.list(entry)) {
      cli::cli_abort(
        "Entry {i} of {.arg source_lineage} must be a list, not {.cls {class(entry)}}."
      )
    }
    missing <- setdiff(required_fields, names(entry))
    if (length(missing) > 0L) {
      cli::cli_abort(
        "Entry {i} of {.arg source_lineage} is missing required field{?s}: {.val {missing}}."
      )
    }
    # jsonlite renames a field with no name, or with another's, so the file
    # would not hold what was given.
    nms <- names(entry)
    unnamed <- which(is.na(nms) | !nzchar(nms))
    if (length(unnamed) > 0L) {
      cli::cli_abort(
        "Entry {i} of {.arg source_lineage}: field {unnamed[[1L]]} has no name."
      )
    }
    if (anyDuplicated(nms) > 0L) {
      field <- .datom_readable(nms[[anyDuplicated(nms)]])
      cli::cli_abort(
        "Entry {i} of {.arg source_lineage}: field {.field {field}} is named \\
         more than once."
      )
    }
    # Every field is stored and is part of the version id, the extra ones
    # included, so each is held to the same rule.
    for (k in seq_along(entry)) {
      name <- nms[[k]]
      field <- .datom_readable(name)
      val <- entry[[k]]
      if (!is.character(val) || length(val) != 1L || is.na(val) || !nzchar(val)) {
        cli::cli_abort(
          "Entry {i} of {.arg source_lineage}: field {.field {field}} must be a non-empty string."
        )
      }
      if (any(.datom_text_lost(name)) || any(.datom_text_lost(val))) {
        cli::cli_abort(
          c(
            "Entry {i} of {.arg source_lineage}: field {.field {field}} holds \\
             text R cannot turn into UTF-8.",
            "i" = .datom_text_way_out()
          ),
          class = "datom_text_not_utf8"
        )
      }
    }
  }

  invisible(TRUE)
}


#' Validate parents Field Structure
#'
#' Checks that `parents` is either NULL or a list of entries each
#' containing non-empty string fields `source`, `table`, `version`, and
#' `data_sha`, none of them `NA`. WHERE an entry carries a non-NULL, non-empty
#' `source_lineage` field, it is validated via
#' `.datom_validate_source_lineage()`. Aborts with a cli error pointing to
#' the first invalid entry.
#'
#' @param x Value to validate.
#' @return Invisibly TRUE if valid.
#' @keywords internal
.datom_validate_parents <- function(x) {
  if (is.null(x)) return(invisible(TRUE))

  # Parents are meant to come from datom_parent(); every failure points there
  # as the remedy, so a raw list lacking data_sha gets a friendly message in
  # the same single validation pass.
  remedy <- paste0(
    "Declare parents with {.fn datom_parent} so each carries a ",
    "resolved {.field data_sha}."
  )

  if (!is.list(x) || (length(x) > 0L && !is.null(names(x)))) {
    cli::cli_abort(c(
      "{.arg parents} must be a list of entry lists, not a named list.",
      "i" = remedy
    ))
  }

  required_fields <- c("source", "table", "version", "data_sha")

  for (i in seq_along(x)) {
    entry <- x[[i]]
    if (!is.list(entry)) {
      cli::cli_abort(c(
        paste0("Entry {i} of {.arg parents} must be a list, not ",
               "{.cls {class(entry)}}."),
        "i" = remedy
      ))
    }
    missing <- setdiff(required_fields, names(entry))
    if (length(missing) > 0L) {
      cli::cli_abort(c(
        paste0("Entry {i} of {.arg parents} is missing ",
               "required field{?s}: {.val {missing}}."),
        "i" = remedy
      ))
    }
    for (field in required_fields) {
      val <- entry[[field]]
      if (!is.character(val) || length(val) != 1L || is.na(val) || !nzchar(val)) {
        cli::cli_abort(c(
          paste0("Entry {i} of {.arg parents}: field ",
                 "{.field {field}} must be a non-empty string."),
          "i" = remedy
        ))
      }
      if (any(.datom_text_lost(val))) {
        cli::cli_abort(
          c(
            "Entry {i} of {.arg parents}: field {.field {field}} holds text R \\
             cannot turn into UTF-8.",
            "i" = .datom_text_way_out()
          ),
          class = "datom_text_not_utf8"
        )
      }
    }
    lineage <- entry$source_lineage
    if (!is.null(lineage) && length(lineage) > 0L) {
      .datom_validate_source_lineage(lineage)
    }
  }

  invisible(TRUE)
}


# Internal helpers for SHA computation and metadata operations


#' Encode a Numeric Payload for Canonical Hashing
#'
#' The single shared numeric encoder used by the `num`, `date`, `time`, and
#' `drtn` column kinds of `datom-cv1`. Produces a fixed, platform-independent
#' byte sequence: IEEE-754 doubles written little-endian regardless of host
#' endianness, with three canonicalizations so that logically-equal values
#' encode identically:
#'
#' * Every `NaN` payload (e.g. `0/0`, a signalling NaN, a negative NaN) is
#'   folded to the pinned canonical quiet `NaN` bit pattern
#'   `0x7ff8000000000000` (see `.datom_nan_canonical`).
#' * `-0.0` is converted to `+0.0`.
#' * `NA_real_` is preserved as its own distinct bit pattern -- it is a
#'   specific `NaN` payload in R (high word `0x7ff00000`, low word `1954`),
#'   fixed by R itself and therefore portable, and is deliberately *not*
#'   folded into the canonical `NaN`, so `NA_real_` and `NaN` encode
#'   differently.
#'
#' No rounding is applied: doubles are encoded bit-exact.
#'
#' **Why the canonical `NaN` is written as bytes, not assigned as a value.**
#' Assigning R's `NaN` (`d[nan_idx] <- NaN`) folds NaN *payloads* but inherits
#' the host's NaN *sign bit*: R's `NaN` is `0x7ff8...` on macOS/arm64 and
#' `0xfff8...` on Linux/x86_64, because it comes from a C-level `0.0/0.0`.
#' That made `data_sha` platform-dependent for any table containing a `NaN` --
#' caught by the CI golden matrix (the macOS job passed, the Linux job did
#' not). Splicing the pinned bytes in directly removes the host from the
#' equation, which is the whole premise of a canonical hash.
#'
#' @param x A vector coercible to double (logical, integer, double, or the
#'   numeric payload of a Date/POSIXct/difftime column).
#' @return A raw vector of `8 * length(x)` bytes.
#' @keywords internal
.datom_encode_numeric <- function(x) {
  d <- as.double(x)

  # Every true NaN (is.nan() is FALSE for NA_real_) is replaced byte-wise with
  # the pinned canonical pattern AFTER writeBin, below. Assigning R's NaN here
  # would leave the host's NaN sign bit in the output -- see the note in this
  # function's documentation.
  nan_idx <- which(is.nan(d))

  # Normalise negative zero to positive zero. `d == 0` is TRUE for both -0
  # and +0 and NA for NA/NaN, so which() drops the missing entries.
  zero_idx <- which(d == 0)
  if (length(zero_idx) > 0L) d[zero_idx] <- 0

  out <- writeBin(d, raw(), size = 8L, endian = "little")

  # Splice the pinned canonical NaN over every NaN slot. Each double occupies
  # 8 bytes, so element i owns out[(8i - 7):(8i)].
  if (length(nan_idx) > 0L) {
    slots <- rep((nan_idx - 1L) * 8L, each = 8L) + seq_len(8L)
    out[slots] <- .datom_nan_canonical
  }

  out
}


# The canonical quiet NaN of `datom-cv1`: IEEE-754 0x7ff8000000000000 written
# little-endian. Pinned as bytes rather than derived from R's `NaN` because
# R's NaN sign bit is host-dependent (0x7ff8... on macOS/arm64, 0xfff8... on
# Linux/x86_64), which would make data_sha platform-dependent for any table
# containing a NaN. The positive quiet NaN is chosen because it is the IEEE-754
# preferred form -- and because it is what the existing goldens already encode,
# so pinning it here fixes the divergent platforms without re-deriving them.
.datom_nan_canonical <- as.raw(c(0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf8, 0x7f))


#' Encode a Character Payload for Canonical Hashing
#'
#' The character encoder for the `chr` column kind (character and factor
#' columns). Emits a one-byte-per-row NA mask (`0x01` where `is.na()`,
#' `0x00` otherwise) followed by each value re-encoded to UTF-8 via
#' `enc2utf8()` and NUL-terminated. The leading mask makes `NA` and the
#' empty string `""` distinguishable (both have an empty value section, but
#' `NA` sets its mask byte). No Unicode normalization is applied, so NFC and
#' NFD forms of the same text encode differently (a documented, benign
#' limitation).
#'
#' @param x A vector coercible to character (character or factor).
#' @return A raw vector: `length(x)` mask bytes followed by the
#'   NUL-terminated UTF-8 value bytes.
#' @keywords internal
.datom_encode_character <- function(x) {
  x <- as.character(x)
  na <- is.na(x)

  mask <- as.raw(ifelse(na, 1L, 0L))

  # NA values contribute an empty value section (just their NUL terminator);
  # the mask byte is what distinguishes them from "".
  vals <- x
  vals[na] <- ""
  vals <- enc2utf8(vals)

  # writeBin() on a character vector writes each element as a C string: its
  # bytes followed by a terminating NUL. useBytes keeps them the UTF-8 bytes:
  # without it, writeBin() converts to the session's encoding first, and a
  # session without a UTF-8 locale hashes "caf<U+00E9>" for an accented value.
  c(mask, writeBin(vals, raw(), useBytes = TRUE))
}


#' Compute a Single Column's datom-cv1 Digest
#'
#' Encodes one column to its per-column SHA-256 hex digest for `datom-cv1`,
#' as `sha256( utf8(tag) || utf8(colname) || 0x00 || payload )`. The tag is
#' the kind returned by [.datom_column_kind()] and the payload is produced by
#' the shared encoders. Labelled columns strip their class and attributes and
#' re-dispatch on the bare underlying vector, so value labels never enter
#' identity.
#'
#' @param name Column name (used verbatim, UTF-8, in the digest input).
#' @param x The column vector.
#' @return A 64-character SHA-256 hex string.
#' @keywords internal
.datom_col_digest <- function(name, x) {
  # Labelled columns strip class + attributes and re-dispatch on the bare
  # underlying vector (labels are metadata, not identity).
  if (inherits(x, c("haven_labelled", "labelled", "labelled_spss"))) {
    stripped <- x
    attributes(stripped) <- NULL
    return(.datom_col_digest(name, stripped))
  }

  kind <- .datom_column_kind(x)
  if (is.null(kind)) {
    # Unreachable: the all-offenders pre-scan in .datom_canonical_hash() has
    # already rejected any column .datom_column_kind() cannot classify.
    cli::cli_abort(
      "Column {.field {name}} reached the encoder unclassified.",
      .internal = TRUE
    )
  }

  payload <- switch(
    kind,
    i64  = writeBin(unclass(x), raw(), size = 8L, endian = "little"),
    chr  = .datom_encode_character(x),
    date = .datom_encode_numeric(unclass(x)),
    time = .datom_encode_numeric(unclass(x)),
    drtn = {
      # difftime carries its units attr; ITime is seconds-of-day, encoded as
      # difftime-secs so ITime and hms of the same clock times hash equal.
      units <- if (inherits(x, "ITime")) "secs" else attr(x, "units")
      c(.datom_encode_numeric(unclass(x)), as.raw(0L),
        charToRaw(enc2utf8(units)))
    },
    num  = .datom_encode_numeric(x)
  )

  digest::digest(
    c(charToRaw(kind), charToRaw(enc2utf8(name)), as.raw(0L), payload),
    algo = "sha256", serialize = FALSE
  )
}


#' Compute the datom-cv1 Canonical Content Hash
#'
#' The I/O-free identity engine for `datom-cv1`. Computes `data_sha` from the
#' in-memory logical values only -- no parquet write, no CSV, no temp files,
#' no `as.data.frame()` or coercion, and never invokes arrow. Columns are read
#' via `data[[i]]` / `names(data)` and dimensions via `nrow()` / `ncol()`, so
#' two frames with equal values hash identically regardless of container class
#' (tibble vs data.frame vs grouped_df), row names, or arrow version.
#'
#' Before encoding, every column is scanned through [.datom_hash_recourse()];
#' if any are unsupported the function aborts **once**, listing every offender
#' with its class and canonical recourse. This fires during `data_sha`
#' computation (step 1 of [datom_write()]), before any git or storage
#' mutation, so a refusal leaves no partial state.
#'
#' The final hash is
#' `sha256( "datom-cv1" || f64le(nrow) || f64le(ncol) || concat(col_digest_hex...) )`.
#'
#' The per-column digests are an intermediate only and are never returned or
#' persisted. A per-column digest lets anyone holding metadata confirm a guess
#' about one column's values, and metadata is meant to describe a table's shape
#' without revealing its values.
#'
#' @param data A data frame with at least one row and one column.
#' @return A list with `data_sha` (character).
#' @keywords internal
.datom_canonical_hash <- function(data) {
  if (!is.data.frame(data)) {
    cli::cli_abort("{.arg data} must be a data frame.")
  }
  if (nrow(data) == 0L || ncol(data) == 0L) {
    cli::cli_abort("{.arg data} must have at least one row and one column.")
  }

  nms <- names(data)

  # All-offenders pre-scan: identify every unsupported column before encoding
  # anything, so a refusal names all offenders at once and leaves no state.
  recourse <- .datom_table_recourse(data)
  offenders <- which(!vapply(recourse, is.null, logical(1)))
  if (length(offenders) > 0L) {
    n <- length(offenders)
    bullets <- vapply(offenders, function(i) {
      .datom_column_bullet(nms[[i]], .datom_class_label(data[[i]]), recourse[[i]])
    }, character(1L))
    names(bullets) <- rep("x", n)
    text <- any(.datom_text_lost(nms)) ||
      any(vapply(data[offenders], function(x) any(.datom_text_lost(x)),
                 logical(1)))
    cli::cli_abort(
      c(
        "Cannot compute {.field data_sha}: {n} column{?s} {?is/are} not hashable.",
        bullets,
        "i" = paste0(
          "Run {.run datom_check_hashable(data)} or see ",
          "{.code vignette('design-version-shas')} -- ",
          "\"The datom table contract\"."
        )
      ),
      class = if (text) "datom_text_not_utf8"
    )
  }

  # Per-column digests: the input to data_sha, and deliberately nothing else.
  col_hex <- vapply(
    seq_along(data),
    function(i) .datom_col_digest(nms[[i]], data[[i]]),
    character(1L)
  )

  header <- c(
    charToRaw("datom-cv1"),
    writeBin(as.double(c(nrow(data), ncol(data))), raw(),
             size = 8L, endian = "little")
  )
  data_sha <- digest::digest(
    c(header, charToRaw(paste(col_hex, collapse = ""))),
    algo = "sha256", serialize = FALSE
  )

  list(data_sha = data_sha)
}


#' Compute the datom-cv1 Content Hash of a Data Frame
#'
#' Thin wrapper over [.datom_canonical_hash()] returning only the scalar
#' `data_sha`. Preserves the scalar-string contract for callers that need
#' just the content hash (for example the `datom_sync()` self-lineage entry).
#' Row and column order are significant; there is no sort option.
#'
#' @param data Data frame to hash.
#' @return Character SHA-256 `data_sha`.
#' @keywords internal
.datom_compute_data_sha <- function(data) {
  .datom_canonical_hash(data)$data_sha
}


# --- Metadata identity: which fields define a version -------------------------

# The fields hashed into `metadata_sha`. Selection is by ALLOWLIST: a field named
# here is identity, and any other key in the document is ignored. Seeded with
# exactly the fields the previous exclusion-based selection hashed, so every
# version identity ever recorded is byte-identical under it.
#
# WHY AN ALLOWLIST. Hashing everything-except-a-list cannot be
# forward-compatible: a build that has never heard of a field cannot know it was
# meant to ignore it, so it folds the field into the hash, disagrees with the
# recorded version, and reports a change on content that did not move -- on every
# run, not once. Adding any bookkeeping field to a metadata document would
# therefore cost every older build a spurious version forever. Two things this
# buys, stated precisely because a looser claim was made when it was first
# proposed: readers compute correct identities, and a repo does not accumulate
# spurious versions. It does NOT keep older writers working -- a writer
# recomputes identity, so a content-bearing addition still disagrees with it, and
# that is refused on separate grounds.
#
# THE FAILURE DIRECTION TO WATCH. An allowlist fails the OPPOSITE way from an
# exclusion list, and it is the more dangerous way if untested: a new field left
# unclassified is silently EXCLUDED, so identity quietly stops responding to real
# content. Whenever a metadata builder gains a field, classify it -- here if it is
# content, in `.datom_metadata_excluded_fields` if it is not. The classification
# test in `test-utils-sha.R` derives the field inventory from the builders
# themselves, so it fails until you do.
#
# Conditionally present fields are marked below. Absence is spelled by omitting
# the key (never by a NULL or an empty value), so an absent field simply
# contributes nothing to the hash. The vector itself is in byte order for
# readability; ordering is immaterial, since the fields are sorted before hashing.
#
#   data_sha          always       the content identity itself
#   hash_algo         always       a new algorithm is a new identity regime
#   kind              always       table or set. In identity so that a table and a
#                                  set can never share a version: without it, two
#                                  artifacts of different kinds whose remaining
#                                  hashed fields agreed would mint the same
#                                  version. The cost was known and accepted when
#                                  the field was introduced -- a rebuilt table
#                                  document hashes differently from the recorded
#                                  one, so the next write of every existing table
#                                  mints one extra version on unchanged content.
#                                  Bounded and in the safe direction: same
#                                  content, same `data_sha`, same storage address,
#                                  nothing re-uploaded.
#   table_type        always       imported vs derived (tables only)
#   nrow, ncol        always       declared dimensions
#   colnames          always       declared column names, in order
#   original_file_sha conditional  imported tables only -- a new source file is a
#                                  new version of the table's provenance
#   parents           conditional  declared lineage edges
#   source_lineage    conditional  the transitive source union
#   custom            conditional  user metadata, opaque and hashed as a whole
.datom_metadata_identity_fields <- c(
  "colnames", "custom", "data_sha", "hash_algo", "kind", "ncol", "nrow",
  "original_file_sha", "parents", "source_lineage", "table_type"
)


# The method new documents name for their version id (`version_algo`). Changing
# it changes the id every new write records, so it raises the writer floor
# (`.datom_min_writer_version`).
.datom_version_algo <- "datom-mv1"

# Fields datom knows about and deliberately does NOT hash, so that identical
# semantic content produces the same SHA regardless of when or how it was
# serialized. Being listed here is a classification, not an oversight -- which is
# what lets the classification test tell "decided against" apart from "nobody
# looked".
#
#   created_at, datom_version    write-time provenance
#   parquet_sha, size_bytes      stored-object byte facts: both drift with the
#                                arrow version for identical logical content
#   document_sha                 the same kind of fact for a stored JSON payload
#   column_hashes                RETIRED: no longer written. Files from datom
#                                0.1.1 and 0.1.2 carry it -- one digest per
#                                column -- and it stays on this list so those
#                                files keep classifying. Forgetting the name
#                                would make the write-side vocabulary check refuse
#                                every such repo, and would make the carry-forward
#                                of unrecognised fields copy the old version's
#                                digests onto new data. Kept here, it is placed
#                                and therefore dropped when the document is next
#                                rebuilt. It was never identity. Dropped because a
#                                per-column digest lets anyone holding metadata
#                                confirm a guess about a column's values.
#   original_format              which file extension an imported table came from.
#                                Its sibling `original_file_sha` IS identity, so
#                                the symmetric-looking choice here is identity
#                                too -- and it is the wrong one. This field is
#                                being persisted into metadata for the first time
#                                by a build that already wrote it onto the
#                                manifest row, so in identity it would re-mint a
#                                version for every imported table in every repo,
#                                on content that did not move. The extension also
#                                says nothing about the data that `data_sha` does
#                                not already fix.
#   schema_version               a property of the container format, not of the
#                                content -- in identity, a format bump would
#                                re-mint a new version for every artifact in every
#                                repo while its content stood still
#   project                      which project's namespace this artifact was
#                                written into. Recorded so that a citation of the
#                                artifact rests on the repo's own declaration
#                                rather than on a label somebody typed into a
#                                reader connection. NOT identity, and the reason
#                                is not cost: identical bytes written into two
#                                projects SHOULD share a version, which is what
#                                content addressing is for, and a fetch through
#                                the wrong connection that returned identical
#                                bytes returned the right bytes. What was wrong
#                                in that case was the citation, not the identity.
#                                So no existing artifact mints a version when this
#                                field arrives -- unlike `kind`, which did, and
#                                which this looks exactly like from the shape of
#                                the edit alone.
#   version_algo                 the name of the method that turns the identity
#                                fields into the id, not content: a document is
#                                hashed by the method it names. A new method
#                                moves the ids by itself.
.datom_metadata_excluded_fields <- c(
  "column_hashes", "created_at", "datom_version", "document_sha",
  "original_format", "parquet_sha", "project", "schema_version", "size_bytes",
  "version_algo"
)


#' Compute SHA-256 of Metadata (the datom Version)
#'
#' Hashes the fields named in `.datom_metadata_identity_fields` and ignores
#' every other key in the document. See that constant for the field-by-field
#' classification, for why selection is an allowlist rather than an exclusion
#' list, and for the obligation that comes with adding a field to a builder.
#'
#' The method is the one the document names in `version_algo`. Every document
#' datom writes names `datom-mv1`, which hashes the values themselves
#' (`.datom_mv1_id()`). A document with no `version_algo` was written before it
#' and is hashed as it was then, over a JSON canonical form. Any other name is
#' refused. Each method gives one id for a document in memory and as a JSON
#' reader gives it back.
#'
#' @param metadata Named list of metadata fields. An unrecognised field is
#'   **ignored, not refused** -- that is what lets this build read a document
#'   written by a newer datom without reporting a change on content that did not
#'   move. Refusing such a document is a separate, write-side concern.
#' @return Character SHA-256 hash. Aborts with class `datom_version_algo_unknown`
#'   for a method this build does not know.
#' @keywords internal
.datom_compute_metadata_sha <- function(metadata) {
  if (!is.list(metadata) || is.null(names(metadata))) {
    cli::cli_abort("{.arg metadata} must be a named list.")
  }

  identity_fields <- intersect(
    names(metadata), .datom_metadata_identity_fields
  )

  fields <- metadata[identity_fields]

  algo <- metadata[["version_algo"]]
  if (is.null(algo)) return(.datom_metadata_sha_from_fields(fields))
  if (identical(algo, .datom_version_algo)) return(.datom_mv1_id(fields))
  .datom_stop_version_algo_unknown(algo)
}


#' Hash an Already-Selected Set of Metadata Fields
#'
#' The canonical-form half of `metadata_sha` for a document with no
#' `version_algo`, split from field selection so that each half is testable on
#' its own: this function decides how a chosen set of fields becomes bytes and
#' knows nothing about which fields are identity. Kept unchanged, so that a
#' version recorded before `datom-mv1` is still the one computed.
#'
#' Sorts field names by C-locale byte order (`method = "radix"`) before hashing
#' so the result is deterministic regardless of field insertion order **and**
#' regardless of the host's `LC_COLLATE` (default collation sorts differ between
#' `C` and e.g. `en_US.UTF-8`, which would otherwise make the same metadata hash
#' differently on different machines). Sorting here rather than relying on the
#' declared order of `.datom_metadata_identity_fields` is deliberate: it means
#' hash stability does not depend on how that constant happens to be written, so
#' re-ordering it for readability cannot silently change every recorded version.
#'
#' @param fields Named list of fields to hash, already filtered to the identity
#'   set by [.datom_compute_metadata_sha()].
#' @return Character SHA-256 hash.
#' @keywords internal
.datom_metadata_sha_from_fields <- function(fields) {
  sorted_fields <- fields[sort(names(fields), method = "radix")]

  # JSON canonical form: type-agnostic (integer/double, vector/list all
  # serialise identically), so in-memory and S3-round-tripped metadata
  # always produce the same hash.
  canonical <- jsonlite::toJSON(sorted_fields, auto_unbox = TRUE)
  digest::digest(canonical, algo = "sha256", serialize = FALSE)
}


#' Compute SHA-256 of an Input File's Raw Bytes
#'
#' Answers "have this input artifact's bytes changed?". This is the
#' `original_file_sha` of the three-SHA identity model -- distinct from
#' `data_sha` (canonical logical content) and `parquet_sha` (stored bytes).
#'
#' @param path Path to file.
#' @return Character SHA-256 hash.
#' @keywords internal
.datom_compute_original_file_sha <- function(path) {
  path <- fs::path_abs(path)

  if (!fs::file_exists(path)) {
    cli::cli_abort("File not found: {.path {path}}")
  }

  digest::digest(file = path, algo = "sha256")
}


#' Abbreviate SHA Hash
#'
#' Truncates a SHA-256 hash to a short prefix for display. Accepts
#' character vectors; `NA` values pass through unchanged.
#'
#' @param sha Character vector of SHA hashes.
#' @param n Number of characters to keep. Default 8.
#' @return Character vector of abbreviated hashes.
#' @keywords internal
.datom_abbreviate_sha <- function(sha, n = 8L) {
  if (!is.character(sha)) return(sha)
  ifelse(is.na(sha), NA_character_, substr(sha, 1L, n))
}

#' Resolve One Parent Record From Its Versioned Snapshot
#'
#' The body of [datom_parent()] for one table at one named version, shared by
#' both of its routes so a parent declared by version and one declared from a
#' set are read, checked and shaped by the same code.
#'
#' @param conn A `datom_conn` scoped to the parent's project.
#' @param table Parent table name.
#' @param version Parent version.
#' @return One parent record.
#' @keywords internal
.datom_parent_record <- function(conn, table, version) {

  .datom_validate_name(table)

  if (!is.character(version) || length(version) != 1L ||
      is.na(version) || !nzchar(version)) {
    cli::cli_abort("{.arg version} must be a single non-empty string.")
  }
  # version is spliced into a storage key; reject path-traversal / non-hex.
  .datom_validate_sha(version, arg = "version")

  key <- .datom_artifact_snapshot_key(table, version)

  snap <- tryCatch(
    .datom_storage_read_json(conn, key),
    error = function(e) {
      .datom_pass_credentials(e)
      cli::cli_abort(c(
        paste0("Parent {.val {table}@{version}} not found in ",
               "project {.val {conn$project_name}}."),
        "i" = "Underlying error: {conditionMessage(e)}"
      ))
    }
  )

  # Refuse a snapshot written by a build whose format this one does not know,
  # before reading anything out of it. Both fields taken below are durable: the
  # `data_sha` becomes a storage address and the `source_lineage` is unioned
  # into the lineage of whatever table declares this parent, so a half-understood
  # document is copied forward rather than merely misread once.
  #
  # Deliberately OUTSIDE the handler above, which would otherwise reword the
  # refusal as "parent not found". Same pairing as `datom_member()` and
  # `.datom_rebuild_manifest_entry()`.
  .datom_check_schema_version(snap, key)

  data_sha <- snap$data_sha %||% ""
  if (!is.character(data_sha) || length(data_sha) != 1L ||
      is.na(data_sha) || !nzchar(data_sha)) {
    cli::cli_abort(c(
      paste0("Parent snapshot for {.val {table}@{version}} is ",
             "missing {.field data_sha}."),
      "i" = paste0("The snapshot at {.val {key}} in project ",
                   "{.val {conn$project_name}} has no {.field data_sha}.")
    ))
  }

  source_lineage <- snap$source_lineage %||% NULL

  list(
    # NOT `conn$project_name`. The same one-line defect a member had, and worse
    # here: `parents` is part of the declaring table's identity, so an unverified
    # label read off a reader connection would change a VERSION rather than only a
    # citation. See `.datom_declared_project()`.
    source         = .datom_declared_project(conn, snap, "parent"),
    table          = table,
    version        = version,
    data_sha       = data_sha,
    source_lineage = source_lineage
  )
}

# --- S3 namespace safety -------------------------------------------------------

#' Check Whether a Storage Namespace is Free
#'
#' Checks for the existence of `.metadata/manifest.json` in the target
#' namespace. If found, the namespace is occupied by an existing datom project
#' and this aborts with `datom_namespace_occupied`, naming the occupying project
#' when it can be read.
#'
#' Checks for the object first (cheap) and only reads the manifest when the
#' namespace is occupied, to extract the project name for the error message.
#'
#' **A store this connection cannot reach means *unknown*, and unknown fails
#' closed.** It used to warn and continue, which was not a deferral of the check
#' but a silent removal of it: `datom_init_repo()` went on to push the git repo and
#' then aborted at the manifest upload, and the recovery it pointed at performs no
#' occupancy check of any kind. So the tolerance never produced a working offline
#' init -- storage is required to finish one -- and its only reachable effect was
#' getting past this check, with the outcome being a manifest written over another
#' project's. Refusing here instead names the real problem at the moment it is
#' known, rather than surfacing later as an unrelated upload failure.
#'
#' There is no `.force` advice in that refusal, deliberately: `.force` skips this
#' check but not the manifest upload, so it cannot rescue an init without storage
#' either. Offering it would be advice that does not work.
#'
#' **The tolerated-failure detection lives here, around the one call that touches
#' storage**, rather than in a handler wrapping this whole function -- which is
#' what the caller used to do. That shape had two defects worth not
#' reintroducing: it recognised the occupied refusal by **matching its message
#' text**, so rewording the message would have quietly downgraded a refusal to a
#' warning; and it swallowed anything it could not recognise, so any abort added to
#' this function later would have been downgraded too, with nothing failing to say
#' so.
#'
#' **The condition classes are what callers dispatch on** -- never the message.
#'
#' @param conn A `datom_conn` object (typically a temporary conn built by
#'   `datom_init_repo()` before the repo is fully initialised).
#' @param overridable Whether the caller honours `.force` as a way past an
#'   occupied namespace. `TRUE` (the default) adds that route to the refusal's
#'   recourse; `FALSE` says the override does not apply and why.
#'
#'   **It exists because this function cannot know its caller's policy, which is
#'   the same reason the backend label is an argument's worth of work rather than
#'   a constant.** A product repo is checked with no opt-out, so a static
#'   "pass `.force = TRUE` to override" bullet sent exactly those users into a
#'   flag that changes nothing -- a message routing somebody in a circle, which is
#'   the failure this function's own backend-neutral wording was fixed for one
#'   commit earlier.
#' @return Invisible `TRUE` when the namespace is free. Aborts with class
#'   `datom_namespace_occupied` when it is occupied, or
#'   `datom_namespace_unverified` when the store could not be reached.
#' @keywords internal
.datom_check_namespace_free <- function(conn, overridable = TRUE) {
  label <- .datom_backend_label(conn)

  occupied <- tryCatch(
    .datom_storage_exists(conn, ".metadata/manifest.json"),
    error = function(e) {
      .datom_pass_credentials(e)
      cli::cli_abort(
        c(
          "Could not check whether the {label} namespace is already in use.",
          "x" = "{conditionMessage(e)}",
          "i" = "Refusing rather than assuming it is free: another project's \\
                 manifest would be overwritten, and nothing downstream checks \\
                 again.",
          "i" = "Fix the cause (credentials, connectivity, permissions) and retry."
        ),
        class = "datom_namespace_unverified"
      )
    }
  )

  if (!occupied) return(invisible(TRUE))

  # Namespace is occupied — try to read the project name for a helpful message

  existing_project <- tryCatch({
    manifest <- .datom_storage_read_json(conn, ".metadata/manifest.json")
    manifest$project_name %||% "<unknown>"
  }, error = function(e) {
    .datom_pass_credentials(e)
    "<unreadable>"
  })

  # Backend-neutral: an `s3://` scheme in front of a filesystem path, or advice to
  # change a bucket the user does not have, is a confidently wrong message.
  location <- paste0(
    if (identical(conn$backend %||% "s3", "s3")) "s3://" else "",
    conn$root, "/",
    if (!is.null(conn$prefix)) paste0(gsub("/+$", "", conn$prefix), "/") else "",
    "datom/"
  )

  cli::cli_abort(
    c(
      "{label} namespace is already occupied by project {.val {existing_project}}.",
      "x" = "Location: {.val {location}}",
      "i" = "Each datom project must use a unique namespace (location + prefix).",
      "i" = if (isTRUE(overridable)) {
        "Use a different {.arg prefix} or location, or pass \\
         {.code .force = TRUE} to override."
      } else {
        "Use a different {.arg prefix} or location. There is no override here: \\
         a whole namespace is what teardown and prefix-delete operate on, so \\
         sharing one means deleting this project can delete the other's data."
      }
    ),
    class = "datom_namespace_occupied"
  )
}
