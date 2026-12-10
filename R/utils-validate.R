# Internal validation helpers

# Reserved names that cannot be used as table names
.datom_reserved_names <- c(
  ".metadata", ".datom", "input_files", "datom",
  ".git", ".gitignore", "renv"
)

# The artifact kinds this build understands. A manifest entry, a per-artifact
# metadata document, and a set member all declare one of these, and a value
# outside the list is refused rather than tolerated -- an artifact nothing can
# classify is one a reader cannot know how to resolve.
#
# APPEND-ONLY, for the same reason the write-side field vocabularies are: a
# build that stopped recognising a kind would refuse an OLDER document, which
# blocks the upgrade direction.
.datom_artifact_kinds <- c("table", "set")


#' Validate a datom Table Name
#'
#' Checks that a table name is filesystem-safe and S3-safe. Returns the
#' name invisibly on success, errors with a clear message on failure.
#'
#' @param name Character string to validate as a table name.
#' @return Invisible `name` on success.
#' @keywords internal
.datom_validate_name <- function(name) {
  if (!is.character(name) || length(name) != 1L || is.na(name)) {
    cli::cli_abort("{.arg name} must be a single non-NA character string.")
  }

  if (!nzchar(name)) {
    cli::cli_abort("{.arg name} must not be empty.")
  }

  if (nchar(name) > 128L) {
    cli::cli_abort(
      "{.arg name} must be 128 characters or fewer (got {nchar(name)})."
    )
  }

  if (!grepl("^[a-zA-Z]", name)) {
    cli::cli_abort(
      "{.arg name} must start with a letter. Got: {.val {name}}"
    )
  }

  if (!grepl("^[a-zA-Z][a-zA-Z0-9_ ()-]*$", name)) {
    cli::cli_abort(
      "{.arg name} may only contain letters, numbers, underscores, hyphens, spaces, and parentheses. Got: {.val {name}}"
    )
  }

  name_lower <- tolower(name)
  if (name_lower %in% .datom_reserved_names) {
    cli::cli_abort(
      "{.val {name}} is a reserved name and cannot be used as a table name."
    )
  }

  invisible(name)
}


#' Validate a SHA-Like Input (Version / data_sha)
#'
#' Ensures a user-supplied SHA-like string is 6-64 lowercase hex characters.
#' Used to guard values that get spliced into a storage key (`{table}/{sha}`)
#' -- on the local backend an unvalidated value like `"../../x"` would escape
#' the namespace via `fs::path()`. The 6-char minimum still covers the short
#' prefixes `.datom_resolve_version()` intentionally accepts.
#'
#' @param x Value to validate.
#' @param arg Name of the calling argument, used in the error message.
#' @return Invisible `x` on success. Aborts with class `datom_invalid_sha`
#'   otherwise.
#' @keywords internal
.datom_validate_sha <- function(x, arg = "version") {
  if (!is.character(x) || length(x) != 1L || is.na(x) ||
      !grepl("^[0-9a-f]{6,64}$", x)) {
    cli::cli_abort(
      "{.arg {arg}} must be 6-64 lowercase hex characters.",
      class = "datom_invalid_sha"
    )
  }
  invisible(x)
}


#' Validate a Caller-Supplied Relative Storage Key
#'
#' Guards a whole key string that a caller composed, as opposed to one datom
#' built itself from validated parts. The internal key builders in
#' `R/utils-path.R` need no such check: `.datom_validate_name()` admits only
#' `[a-zA-Z0-9_ ()-]` and `.datom_validate_sha()` only hex, so their output
#' cannot contain a `..` segment or a `datom/` segment. A key arriving through
#' a public export has had no such filtering.
#'
#' Two distinct failures are caught:
#'
#' * **Traversal / shape.** A `..` segment or a leading `/` escapes the datom
#'   namespace on the local backend, where the key is pasted into a path and
#'   resolved by the filesystem (`.datom_local_path()`). This applies to reads
#'   as much as to writes -- reading `../../secrets.json` is exactly the sort
#'   of probe the guard sweep in #74 existed to close.
#' * **A full key passed where a relative one belongs.** The two key shapes are
#'   documented at the top of `R/utils-path.R`; mixing them does not error
#'   today, it resolves under `{prefix}/datom/{prefix}/datom/...` and finds
#'   nothing, which reads to the caller as a missing object rather than a
#'   malformed key. A `datom` path segment is the detectable form, and it can
#'   never occur in a legitimate relative key because `datom` is a reserved
#'   artifact name (`.datom_reserved_names`).
#'
#' @param key Value to validate as a relative storage key.
#' @param arg Name of the calling argument, used in the error message.
#' @return Invisible `key` on success. Aborts otherwise.
#' @keywords internal
.datom_validate_rel_key <- function(key, arg = "key") {
  if (!is.character(key) || length(key) != 1L || is.na(key)) {
    cli::cli_abort("{.arg {arg}} must be a single non-NA character string.")
  }

  if (!nzchar(key)) {
    cli::cli_abort("{.arg {arg}} must not be empty.")
  }

  if (grepl("^/", key)) {
    cli::cli_abort(
      c(
        "{.arg {arg}} must be a relative storage key, not an absolute path.",
        "x" = "Got: {.val {key}}",
        "i" = "Drop the leading {.val /}: keys are resolved under the datom namespace."
      )
    )
  }

  segments <- strsplit(key, "/", fixed = TRUE)[[1]]

  if (any(segments == "..")) {
    cli::cli_abort(
      c(
        "{.arg {arg}} must not contain a {.val ..} path segment.",
        "x" = "Got: {.val {key}}",
        "i" = "Keys are confined to this project's datom namespace."
      )
    )
  }

  if (any(segments == "datom")) {
    cli::cli_abort(
      c(
        "{.arg {arg}} looks like a full storage key, not a relative one.",
        "x" = "Got: {.val {key}}",
        "i" = "Relative keys start after {.val {{prefix}}/datom/} -- e.g. {.val dm/.metadata/metadata.json}, not {.val proj/datom/dm/.metadata/metadata.json}.",
        "i" = "Passing a full key resolves under {.val {{prefix}}/datom/{{prefix}}/datom/} and finds nothing."
      )
    )
  }

  invisible(key)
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
          "x" = conditionMessage(e),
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

# --- Repo schema version contract ---------------------------------------------

#' Which datom release reads which data format
#'
#' Every manifest and metadata file datom writes records a format number, in a
#' field called `schema_version`. If a repo was written in a format your datom
#' does not know, datom stops and asks you to upgrade. This page says which
#' release you need.
#'
#' @section Format versions:
#'
#' | Format (`schema_version`) | Written by | Read by |
#' |---|---|---|
#' | 1 | every release before 0.2.0 (these files carry no `schema_version` field; a missing field means 1) | all releases |
#' | 2 | 0.2.0 and later | 0.2.0 and later |
#'
#' @section When the number changes:
#'
#' * The number moves only for a change that would break an older reader: a
#'   field renamed, removed, or given a different meaning or type, or a file
#'   restructured. It never moves for an added field, so new rows are rare.
#' * A row is added to the table above each time it moves.
#' * The `datom_version` field in a file records which release wrote it, not
#'   which release is needed to read it.
#' * Releases before 0.2.0 do not check the number at all, so instead of
#'   stopping on a format-2 repo they show it as empty.
#' * `.datom/project.yaml` carries its own format number. Every release so far
#'   writes and reads it as 1.
#'
#' @name datom_schema
NULL

# Highest repo schema version this build of datom can read.
#
# v1 is every repo written before the artifact namespace existed: those files
# carry no `schema_version` field at all, and an absent field means v1.
#
# When this number moves, add a row to the table in `?datom_schema` above.
.datom_supported_schema <- 2L

#' Upgrade Hint for a Refusal Message
#'
#' The cli bullets every "this build is too old" message carries, kept in one
#' place so the wording cannot drift between sites: CRAN first, GitHub for a
#' development build. Holds no glue variables, so it is safe to splice into any
#' caller's `cli_abort()` or `cli_warn()`.
#'
#' @param schema_pointer If `TRUE` (default), add a line pointing at
#'   `?datom_schema`. `FALSE` for a refusal that is not about a data format
#'   (the writer floor), where that page would not answer the question.
#' @return A named character vector of cli bullets.
#' @keywords internal
.datom_upgrade_bullets <- function(schema_pointer = TRUE) {
  c(
    "i" = "Upgrade with {.code install.packages(\"datom\")}, or \\
           {.code remotes::install_github(\"amashadihossein/datom\")} for a \\
           development build.",
    if (schema_pointer) {
      c("i" = "See {.code ?datom_schema} for which datom version reads this repo.")
    }
  )
}

# Highest `.datom/project.yaml` format this build can read.
#
# Its OWN number, deliberately, rather than the shared ceiling above. The shared
# ceiling works while every document on it is machine-written by one build in one
# operation; `project.yaml` is written once at init and then hand-edited for
# years, so its shape moves on its own clock. Keeping it separate means this stays
# 1L through every manifest or metadata bump and moves only when the config's own
# shape breaks -- and, more to the point, it means there are no false refusals.
# The config check runs while a developer connection is built, so a build one
# version behind on the shared ceiling would lose the whole developer path,
# including reads that would have worked, on a file whose shape never changed.
#
# The hole this leaves is a FORGOTTEN bump: a shape change shipped with the number
# unmoved is silently misread by an older build. `test-conn.R` closes it with a
# test that fails when the key set `datom_init_repo()` writes changes without this
# constant changing. That test forces a DECISION, not a bump -- an addition is
# reader-safe, so extending the expected key set and leaving this at 1L is often
# the right answer.
.datom_project_schema <- 1L

#' Check a Document's Declared Schema Version
#'
#' Reader-side compatibility check for one metadata or manifest document.
#' Called wherever such a document enters datom from storage or from the local
#' clone, so that a repo written by a *newer* datom fails with an actionable
#' message instead of degrading silently -- an older reader would otherwise
#' find none of the fields it expects and report an empty repo.
#'
#' The check is deliberately asymmetric:
#'
#' * **Newer than this build** -- abort, pointing at the upgrade. Continuing
#'   would mean interpreting a format this build does not know.
#' * **Absent** -- treated as v1 and tolerated, so every repo written before
#'   `schema_version` existed keeps working unchanged.
#' * **Equal or older** -- proceed.
#'
#' A present-but-unusable value (a string, a fraction, `NA`, a vector) aborts
#' as a corrupt document rather than being coerced. Coercion here would compare
#' garbage against the supported version and could silently read as
#' "supported"; and in R a comparison against `NA` propagates into `if()` as an
#' opaque "missing value where TRUE/FALSE needed" error rather than anything a
#' user can act on.
#'
#' Both aborts carry a condition class so every call site is provably the same
#' failure: `datom_schema_unsupported` for a too-new document,
#' `datom_schema_invalid` for an unusable value.
#'
#' @param meta Parsed document (a named list). A non-list or `NULL` is treated
#'   as carrying no `schema_version`, i.e. v1.
#' @param source Path or key of the document, used in the message so the user
#'   knows which file is too new.
#' @param operation What the caller was about to do -- `"read"` (default) or
#'   `"write"`. It only selects a word in the refusal message. An argument with
#'   a default rather than a required one, so that every existing call site and
#'   the message text they assert on are unchanged: without it a refused write
#'   said the format was one "this build cannot read", which is the wrong verb
#'   for a write that was stopped at the door.
#' @param supported Highest version this caller can interpret, defaulting to the
#'   repo-wide `.datom_supported_schema`. It feeds the comparison **and** the
#'   message, so a refusal never says "supports up to v2" while refusing a v2
#'   file.
#'
#'   The rule that predicts an override, so a future caller can derive it rather
#'   than remember it: a document **datom writes** takes the repo-wide ceiling; a
#'   document that outlives the build that created it and is then **edited by
#'   hand** gets its own. The shared number holds while every document on it is
#'   machine-written by one build in one operation. `.datom/project.yaml` is not
#'   -- it is stamped once at init and hand-edited afterwards -- so it carries
#'   `.datom_project_schema` and is checked through
#'   [.datom_check_project_schema()], which is where that pairing lives.
#' @return Invisible resolved schema version as an integer. Aborts otherwise.
#' @keywords internal
.datom_check_schema_version <- function(meta, source, operation = c("read", "write"),
                                        supported = .datom_supported_schema) {
  operation <- match.arg(operation)
  declared <- if (is.list(meta)) meta[["schema_version"]] else NULL

  if (is.null(declared)) return(invisible(1L))

  usable <- length(declared) == 1L && is.numeric(declared) &&
    !is.na(declared) && declared >= 1 && declared == trunc(declared)

  if (!usable) {
    cli::cli_abort(
      c(
        "{.field schema_version} in {.val {source}} is not a usable schema version.",
        "x" = "Got: {.val {declared}}",
        "i" = "Expected a single whole number, e.g. {.val {2L}}.",
        "i" = "The document may be corrupt or hand-edited."
      ),
      class = "datom_schema_invalid"
    )
  }

  declared <- as.integer(declared)

  if (declared > supported) {
    cli::cli_abort(
      c(
        "This repo uses datom schema v{declared}, which this build cannot {operation}.",
        "x" = "Declared by {.val {source}}.",
        "x" = "Installed datom {utils::packageVersion('datom')} supports up to v{supported}.",
        .datom_upgrade_bullets()
      ),
      class = "datom_schema_unsupported"
    )
  }

  invisible(declared)
}


#' Check `project.yaml`'s Declared Format
#'
#' The same reader-side check every other datom-owned document gets, pinned to
#' the config file's own ceiling (`.datom_project_schema`) rather than the
#' repo-wide one. Absent means v1, which is every repo written so far, so no
#' existing repo changes behaviour.
#'
#' **Why the file needs a declared format at all.** `project.yaml` carries fields
#' a writer must *obey*, not merely fields it may read: `min_writer_version`
#' already, and `mode` / `set` for a product repo. A build that does not
#' recognise such a field walks past it and acts as though the repo had never
#' asked for anything -- so the file needs a way to say "this repo needs a newer
#' datom", and a number is that way.
#'
#' **A number here, a vocabulary check there, and the two are not
#' interchangeable.** The vocabulary check that guards the manifest and
#' per-artifact metadata draws its power from those documents being
#' machine-written: an unrecognised key there *is* evidence a newer datom wrote
#' it. `project.yaml` is hand-edited -- storage migrations, prefixes,
#' descriptions, private notes -- so an unrecognised key is as likely a typo, and
#' refusing on one would block every write in the repo until somebody found it.
#' Never point the vocabulary check at this file; an unrecognised key here stays
#' tolerated, and there is a test that says so.
#'
#' **This wrapper exists so the pairing of file and ceiling cannot be forgotten.**
#' A bare `supported =` argument at each call site is the same shape as the
#' artifact-kind predicate that was written out at four sites and lost a
#' tolerance at one of them. Callers pass the parsed config; the ceiling is not
#' theirs to choose.
#'
#' @param cfg Parsed `project.yaml` (a named list).
#' @param source Path of the config file, named in the refusal message.
#' @param operation What the caller was about to do. `"read"` (the default) is
#'   what connection construction passes -- opening a connection is neither a
#'   read nor a write, and "this build cannot read" is literally true of the
#'   config file. `"write"` is for the set-write gates, which read this file to
#'   decide whether a write may proceed.
#' @return Invisible resolved version as an integer. Aborts otherwise.
#' @keywords internal
.datom_check_project_schema <- function(cfg, source,
                                        operation = c("read", "write")) {
  .datom_check_schema_version(
    cfg,
    source = source,
    operation = match.arg(operation),
    supported = .datom_project_schema
  )
}

# The write-side half of the schema contract used to live here as
# `.datom_check_write_schema()`, which read the clone's manifest itself and
# checked nothing else. It is now one step of `.datom_check_write_entry()` in
# `R/forward-compat.R`, alongside the floor, the reachable-shape refusal and the
# vocabulary check -- one sequence rather than four doors, because they all have
# to happen at the same moment: before any hashing, any local file write and any
# commit.

#' Is a Value a Single Non-Empty, Non-Missing String?
#'
#' The field test used by the member validator. Deliberately **stricter than
#' `.datom_validate_parents()`'s equivalent**, which accepts `NA_character_`:
#' that value is character, has length 1, and `nzchar(NA_character_)` is `TRUE`,
#' so the obvious three-part test lets it through. A missing value in a member's
#' `id` would be spliced into a storage key or written into a citable payload,
#' so it is refused here.
#'
#' @param x Value to test.
#' @return `TRUE` or `FALSE`.
#' @keywords internal
.datom_is_text_scalar <- function(x) {
  is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
}

#' Drop Tag Keys Whose Value Is Empty
#'
#' The one tidy rule this file owns: a key that points at nothing is removed,
#' because a tag with no values is spelled by omitting the key. Note this is
#' about a tag *value*, not about a member having no tags at all -- a member with
#' no tags is the ordinary case and is simply accepted. Nothing is lost here --
#' an empty value states no fact -- and leaving it in would be worse than
#' cosmetic:
#' a present key with an empty value hashes differently from an absent key, so
#' the same fact would mint two different `data_sha` values.
#'
#' Covers both empty spellings R produces. `character(0)` is the documented one;
#' `NULL` is what an absent value looks like when a tag map is composed
#' programmatically (`list(domain = f())` where `f()` returned nothing), and it
#' means exactly the same thing. Note the encoder still refuses a `NULL` value,
#' and must: there it arrives from a parsed file rather than from a caller, so
#' there is no caller intent to tidy toward.
#'
#' Full canonicalization -- sorting keys, sorting and deduplicating values,
#' unboxing single values, ordering members -- is **not** done here. It belongs
#' to the set write, so that canonical form has exactly one implementation.
#'
#' @param tags A named list, or `NULL`.
#' @return `tags` with empty-valued keys removed; `NULL` unchanged. A
#'   non-list is returned untouched, so the validator reports the type rather
#'   than this function failing on it.
#' @keywords internal
.datom_drop_empty_tags <- function(tags) {
  if (is.null(tags) || !is.list(tags) || length(tags) == 0L) return(tags)

  empty <- vapply(tags, function(v) length(v) == 0L, logical(1L))
  if (!any(empty)) return(tags)

  tags[!empty]
}

#' Validate a Tag Map
#'
#' The tag grammar, in one place, shared by [datom_member()] (its `tags`
#' argument), the member validator (each member's `tags`), and the set write
#' (set-level `tags`). A tag map is a named list whose values are UTF-8 strings
#' or arrays of them -- no numbers, booleans, `null`, or nesting.
#'
#' Per-value type checking delegates to `.datom_sv1_as_strings()`, the same
#' coercion the hash encoder uses, rather than restating its rules. That is
#' deliberate: two copies of "what counts as text here" would eventually
#' disagree, and the encoder's messages already name the offending key and the
#' allowed types. What this function adds on top is the **empty-label** refusal,
#' which the encoder does not make -- there, `""` hashes as an ordinary label.
#'
#' An empty value is **not** refused, because it is a tidy case rather than an
#' error: call [.datom_drop_empty_tags()] first, which every caller does.
#'
#' @param tags A named list, or `NULL` (no tags).
#' @param what Label used in error messages, e.g. `"tags"` or
#'   `"members[[2]]$tags"`.
#' @param remedy Optional `cli` bullet appended to every abort.
#' @return Invisibly `TRUE`.
#' @keywords internal
.datom_validate_tag_map <- function(tags, what = "tags", remedy = NULL) {
  if (is.null(tags)) return(invisible(TRUE))

  bullets <- function(...) {
    msg <- c(...)
    if (!is.null(remedy)) msg <- c(msg, "i" = remedy)
    msg
  }

  if (!is.list(tags) || (length(tags) > 0L && is.null(names(tags)))) {
    cli::cli_abort(bullets(
      paste0("{.field {what}} must be a named list, not ",
             "{.cls {class(tags)}}."),
      "i" = "For example: {.code list(type = \"output\")}."
    ))
  }
  if (length(tags) == 0L) return(invisible(TRUE))

  keys <- names(tags)
  if (any(is.na(keys)) || !all(nzchar(keys))) {
    cli::cli_abort(bullets(
      "Every key in {.field {what}} must be a non-empty name.",
      "i" = "An unnamed or blank key has no meaning as a tag."
    ))
  }
  if (anyDuplicated(keys) > 0L) {
    dup <- unique(keys[duplicated(keys)])
    cli::cli_abort(bullets(
      "{.field {what}} has {length(dup)} duplicate key{?s}: {.val {dup}}.",
      "i" = paste0("Give one key several labels instead, e.g. ",
                   "{.code list(domain = c(\"safety\", \"efficacy\"))}.")
    ))
  }

  for (k in keys) {
    label <- paste0(what, "$", k)
    vals <- .datom_sv1_as_strings(tags[[k]], label)
    if (length(vals) > 0L && !all(nzchar(vals))) {
      cli::cli_abort(bullets(
        "{.field {label}} contains an empty label.",
        "i" = paste0("A zero-length string is a label with no name -- almost ",
                     "always an accident. To mean {.emph no value here}, omit ",
                     "the key; to mean {.emph no tags at all}, omit tags.")
      ))
    }
  }

  invisible(TRUE)
}

#' Classify a Git Repo Address
#'
#' Sorts a data repo address into the kinds datom treats differently, using
#' git's own rules for telling a path from a URL:
#'
#' - `"folder"`: a `file://` URL or a plain path -- relative, absolute, a
#'   Windows drive path (`C:\...`, `C:/...`: a single letter before the colon
#'   is a drive, as in git) or a UNC share (`\\server\share`, `//server/share`).
#' - `"https"`: an `https://` URL.
#' - `"ssh"`: an `ssh://` (or `git+ssh://`, `ssh+git://`) URL, or the scp-like
#'   form `user@host:path` / `host:path`, which git reads as SSH whenever a
#'   colon comes before the first slash.
#' - `"other"`: any other `scheme://` URL (`http://`, `git://`, ...).
#'
#' Pure string work: no network and no file system, so a reader-only session
#' (no git2r) can call it.
#'
#' @param url A single non-empty string.
#' @return One of `"folder"`, `"https"`, `"ssh"`, `"other"`.
#' @keywords internal
.datom_git_address_kind <- function(url) {
  if (grepl("^file://", url, ignore.case = TRUE)) return("folder")
  if (grepl("^https://", url, ignore.case = TRUE)) return("https")
  if (grepl("^(ssh|git\\+ssh|ssh\\+git)://", url, ignore.case = TRUE)) return("ssh")
  if (grepl("^[A-Za-z][A-Za-z0-9+.-]*://", url)) return("other")
  # Before the scp-like test: "C:\data" has a colon before any slash.
  if (grepl("^[A-Za-z]:", url)) return("folder")
  if (grepl("^\\\\\\\\|^//", url)) return("folder")
  if (grepl("^[^/\\\\]+:", url)) return("ssh")
  "folder"
}

#' Refuse a Repo Address datom Cannot Write Through
#'
#' The address half of the writer rule in [datom_store()]: a folder needs no
#' credential, an `https://` address needs `github_pat`, and every other kind
#' is refused. Runs before any token check, clone, write or push.
#'
#' SSH is refused with or without a token: pushing over SSH would use the keys
#' of the user's SSH agent, which is datom finding a credential on its own.
#' Support for an explicitly supplied SSH key belongs to pluggable git hosts,
#' and lifting this refusal then breaks no caller.
#'
#' @param url The repo address, or `NULL`.
#' @param pat The GitHub token, or `NULL`.
#' @param arg Argument name used in messages.
#' @return Invisible `TRUE`; aborts otherwise.
#' @keywords internal
.datom_check_repo_address <- function(url, pat, arg = "data_repo_url") {
  if (is.null(url)) return(invisible(TRUE))

  kind <- .datom_git_address_kind(url)

  if (kind == "folder") return(invisible(TRUE))

  if (kind == "https") {
    if (!is.null(pat)) return(invisible(TRUE))
    cli::cli_abort(c(
      "{.arg {arg}} {.val {url}} is a web address, which needs {.arg github_pat}.",
      "i" = "Pass {.arg github_pat} to write to it.",
      "i" = "To write without a token, use a folder address instead: the path to a bare git repo.",
      "i" = "To read only, leave {.arg {arg}} out."
    ))
  }

  if (kind == "ssh") {
    cli::cli_abort(c(
      "SSH repo addresses are not supported yet: {.val {url}}.",
      "i" = "Use an {.code https://} address with {.arg github_pat}, or a folder address.",
      "i" = "datom does not push with your SSH agent's keys, because it never picks up a credential on its own."
    ))
  }

  cli::cli_abort(c(
    "{.arg {arg}} {.val {url}} is not an address datom can write to.",
    "i" = "Use an {.code https://} address with {.arg github_pat}, or a folder address.",
    "i" = "datom sends a token only over {.code https://}."
  ))
}
