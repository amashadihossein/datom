# --- Shared manifest access ----------------------------------------------------


#' The Artifacts Present in the Local Clone
#'
#' A top-level folder is a datom artifact when **the manifest names it** (as
#' committed in HEAD, or in the working tree), or when **its `metadata.json`
#' parses and declares a datom `hash_algo`** (`datom-cv1` for a table,
#' `datom-sv1` for a set). The second rule catches an artifact's first write
#' broken before its manifest row, and keeps the answer independent of the
#' manifest when the manifest is the document under suspicion.
#'
#' A folder that merely holds a `metadata.json` is not enough: a joint repo can
#' carry a user's own `app/metadata.json`, and heal's reset would then discard
#' its edits, the repair would publish it, and the format check would refuse a
#' write over the user's own fields.
#'
#' Its callers must agree, so they all ask here: heal's reset ([.datom_heal()])
#' puts back exactly these artifacts' files, the repair publishes exactly these,
#' [datom_validate()] checks exactly these, the format check at a write's door
#' and after a merge reads exactly these documents, and the push commands' note
#' names only these.
#'
#' The directory filter is the pre-existing one: dotfiles out, plus the fixed
#' list of non-artifact directories a joint repo carries (`R/`, `tests/`,
#' `renv/`, and so on). It saves reading their files; the two rules above are
#' what decide.
#'
#' @param conn A `datom_conn` object with a local path.
#' @return Character vector of artifact names, possibly empty.
#' @keywords internal
.datom_clone_artifact_names <- function(conn) {
  if (is.null(conn$path) || !nzchar(conn$path)) return(character())
  if (!fs::dir_exists(conn$path)) return(character())

  dirs <- fs::dir_ls(conn$path, type = "directory")
  dirs <- dirs[!grepl("^\\.", fs::path_file(dirs))]
  dirs <- dirs[!fs::path_file(dirs) %in%
    c("input_files", "renv", "man", "R", "tests", "vignettes", "src")]
  if (length(dirs) == 0L) return(character())

  named <- union(
    .datom_manifest_names_at(conn$path, "HEAD"),
    .datom_manifest_names_at(conn$path)
  )

  dirs <- dirs[purrr::map_lgl(dirs, function(d) {
    if (fs::path_file(d) %in% named) return(TRUE)
    meta_path <- fs::path(d, "metadata.json")
    if (!fs::file_exists(meta_path)) return(FALSE)
    meta <- tryCatch(jsonlite::read_json(meta_path), error = function(e) NULL)
    is.list(meta) && isTRUE(meta$hash_algo %in% c("datom-cv1", "datom-sv1"))
  })]

  as.character(fs::path_file(dirs))
}

#' The Artifact Names a Manifest Lists
#'
#' @param path Repository path.
#' @param head `NULL` for the working tree's `.datom/manifest.json`, or a commit
#'   to read it from (`"HEAD"`, `"MERGE_HEAD"`).
#' @return Character vector, empty when there is no manifest or it does not
#'   parse.
#' @keywords internal
.datom_manifest_names_at <- function(path, head = NULL) {
  text <- if (is.null(head)) {
    manifest_path <- fs::path(path, ".datom", "manifest.json")
    if (fs::file_exists(manifest_path)) {
      paste(readLines(manifest_path, warn = FALSE), collapse = "\n")
    }
  } else {
    .datom_git_head_file(path, ".datom/manifest.json", head = head)
  }
  as.character(names(.datom_manifest_rows(text)))
}

#' Select the Artifacts of One Kind
#'
#' The one place the artifact list is filtered by `kind`. Four counters need it
#' -- two in the manifest's stored `summary` block, plus the numbers
#' [datom_summary()] and [datom_status()] count for themselves -- and a
#' predicate written out at each of them is a predicate that can differ at one
#' of them.
#'
#' **An entry that is not a named list is skipped rather than dereferenced.**
#' The upgrade step deliberately passes such an entry through untouched, because
#' it has no shape to convert; without the check here, that preserved entry
#' reaches `entry$kind` and aborts with "$ operator is invalid for atomic
#' vectors". [datom_status()] is the one that must not do that: it exists to
#' describe a connection when the manifest cannot be trusted, and this count
#' sits outside the error handling that gives it that tolerance. A hand-edited
#' manifest is exactly the document most likely to reach it.
#'
#' Skipping is not the same as tolerating a **missing** `kind`, which stays
#' deliberately uncounted: a typed entry with no type means the conversion was
#' skipped, and a visibly wrong count is the intended signal for that.
#'
#' @param artifacts The manifest's `artifacts` list, or `NULL`.
#' @param kind `"table"` or `"set"`.
#' @return The entries of that kind, names preserved.
#' @keywords internal
.datom_artifacts_of_kind <- function(artifacts, kind) {
  purrr::keep(artifacts %||% list(), function(entry) {
    is.list(entry) && identical(entry$kind, kind)
  })
}

#' Say That a Manifest's Format Was Moved Forward
#'
#' Called from the two places that **persist** a converted manifest: the entry
#' updater, which rewrites the git-tracked file, and the data-side metadata sync,
#' which mirrors the converted document to storage. Reads convert too and stay
#' silent, deliberately -- a read changes nothing, and a line on every
#' [datom_list()] call would be noise nobody can act on.
#'
#' Why say anything: conversion is one-way for everybody else. Once this repo's
#' manifest declares the newer format, a collaborator on an older datom no longer
#' finds the artifact list where their build looks for it, and their
#' `datom_list()` reports an empty repo **without erroring**. Their
#' [datom_read()] keeps working, because the data path never touches the
#' manifest. That is a real consequence of a command whose stated job was
#' something else -- `datom_validate(fix = TRUE)` in particular reads as a
#' repair -- and an unannounced one is the silent degradation the whole schema
#' contract exists to remove.
#'
#' No-op when the document was already current, which is every ordinary write.
#'
#' @param declared The version the document declared before conversion, as
#'   returned by [.datom_check_schema_version()].
#' @param where Human-readable name of the copy being written.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_notify_manifest_upgraded <- function(declared, where) {
  if (as.integer(declared) >= .datom_supported_schema) return(invisible(NULL))

  cli::cli_alert_info(c(
    "Manifest format moved from v{as.integer(declared)} to ",
    "v{(.datom_supported_schema)} in {where}."
  ))
  cli::cli_bullets(c(
    "i" = paste0(
      "Collaborators on an older datom will list this repo as empty until they ",
      "upgrade; reading a known table still works. See {.field NEWS} for which ",
      "release supports which format."
    )
  ))

  invisible(NULL)
}

#' Empty Manifest Skeleton
#'
#' The one shape of an empty manifest. Callers that need a manifest when none
#' exists yet build it here rather than inline, so a later change to the
#' manifest's shape has a single place to land.
#'
#' `artifacts` is a **named** empty list on purpose: `jsonlite` serializes an
#' empty bare list as a JSON array (`[]`) and an empty named list as an object
#' (`{}`), and a manifest's artifact block must be an object. Inert today, since
#' nothing writes a manifest that still has zero entries, and correct for the one
#' case where it would.
#'
#' The skeleton declares `schema_version` itself, so no repo ever exists in a
#' state that declares no format at all -- not even between being created and
#' receiving its first artifact. This covers only the built-from-nothing path:
#' a document read from disk in an older shape gets its version from
#' [.datom_manifest_upgrade()] instead, because the skeleton is unreachable
#' whenever a manifest file exists.
#'
#' @param project_name Project name, or `NULL` to omit the field (callers that
#'   only need somewhere to look up entries have no project name to hand).
#' @return A list with `schema_version`, `project_name` (when supplied),
#'   `artifacts` and `summary`.
#' @keywords internal
.datom_manifest_skeleton <- function(project_name = NULL) {
  skeleton <- list(schema_version = .datom_supported_schema)
  if (!is.null(project_name)) skeleton$project_name <- project_name
  skeleton$artifacts <- structure(list(), names = character(0))
  skeleton$summary <- list()
  skeleton
}

#' The Manifest's Summary Block, Counted From Its Artifact Rows
#'
#' The one place the counters are computed, for the three writers of a whole
#' manifest: a write's row update (`.datom_update_manifest_entry()`), a reader's
#' rebuild from storage ([.datom_rebuild_manifest()]) and the rebuild of a
#' manifest a merge left in conflict ([.datom_resolve_manifest_conflict()]).
#'
#' Every counter but `total_sets` keeps its original meaning, which is tables
#' only, so each one selects by kind. An entry with no kind is counted by none
#' of them, deliberately (see [.datom_artifacts_of_kind()]).
#'
#' @param artifacts The manifest's `artifacts` list.
#' @return The `summary` block: `total_tables`, `total_size_bytes`,
#'   `total_versions` and `total_sets`.
#' @keywords internal
.datom_manifest_summary <- function(artifacts) {
  tables <- .datom_artifacts_of_kind(artifacts, "table")
  sets <- .datom_artifacts_of_kind(artifacts, "set")

  list(
    total_tables = length(tables),
    total_size_bytes = sum(purrr::map_dbl(
      tables, ~ as.numeric(.x$size_bytes %||% 0L)
    )),
    total_versions = sum(purrr::map_int(
      tables, ~ as.integer(.x$version_count %||% 0L)
    )),
    total_sets = length(sets)
  )
}

#' Read a Manifest and Check Its Schema Version
#'
#' The single manifest read. Every reader that takes a manifest *into* datom
#' goes through this, so the compatibility check happens once and cannot be
#' softened by a caller's error handling.
#'
#' Two kinds of failure, handled deliberately differently:
#'
#' * **An IO failure is returned as data** (`ok = FALSE`), because each caller
#'   has its own policy: `datom_list()` and `datom_summary()` abort,
#'   `datom_status()` reports the manifest unavailable and carries on, and the
#'   clone readers fall back to an empty manifest when the file does not exist
#'   yet.
#' * **A schema refusal is thrown**, so the "upgrade datom" message reaches the
#'   user intact. Placed inside a caller's `tryCatch` it would be reworded as
#'   "could not read manifest" at two sites and downgraded to a warning at a
#'   third. Throwing from in here means there is no handler for a caller to put
#'   it inside.
#'
#' **And one document that is not a failure at all.** When the artifact list is
#' missing from where this build looks for it -- either because the format is
#' newer than this build knows, or because the key is simply not there after the
#' conversion has run -- the index is **reconstructed from storage** and a warning
#' says so. The manifest summarises documents that each hold the same facts, so it
#' is the one datom-owned file with something to rebuild it from. A **writer**
#' meeting either condition is refused instead
#' ([.datom_check_write_entry()]): reads limp, writes stop.
#'
#' @param conn A `datom_conn` object.
#' @param scope `"storage"` for the copy in data storage
#'   (`.metadata/manifest.json`), `"clone"` for the git-tracked copy as the
#'   working tree holds it (`.datom/manifest.json`), `"head"` for that copy as
#'   committed in HEAD. They can differ, and which one a caller wants is a real
#'   choice rather than a default: the scan compares input files with what was
#'   last committed, so a write that stopped before its commit leaves the table
#'   `changed` rather than `unchanged` ([datom_sync_manifest()]).
#' @param operation What the caller is about to do with the document --
#'   `"read"` (default) or `"write"`. Passed through to
#'   [.datom_check_schema_version()], where it only selects a word in the
#'   refusal message, so that a write stopped at the door does not report the
#'   format as one this build "cannot read".
#' @return A list with:
#'   * `ok` -- `TRUE` when the manifest was read and parsed.
#'   * `absent` -- `TRUE` only when the document is *known* not to exist. That
#'     is decided for `scope = "clone"` and `scope = "head"`, where looking is
#'     free (for `"head"`, HEAD holds no manifest, or the path is not a git
#'     repo).
#'     For `scope = "storage"` it is always `FALSE`, meaning "not known to be
#'     absent": separating a missing object from an unreachable store would
#'     cost an extra request on every read and no caller distinguishes them.
#'   * `manifest` -- the parsed document **in current shape**, or `NULL` when
#'     `ok` is `FALSE`. A document written in an older shape is converted in
#'     memory on the way through ([.datom_manifest_upgrade()]); one whose artifact
#'     list this build cannot reach is reconstructed from storage
#'     ([.datom_rebuild_manifest()]). Neither modifies the file on disk or in
#'     storage. So no caller ever sees a pre-current shape and none needs a
#'     fallback for one.
#'   * `error` -- the condition that stopped the read, or `NULL`. The whole
#'     condition rather than its text, so a caller can re-signal the original
#'     failure unchanged instead of manufacturing a look-alike.
#'   * `declared` -- the version the document declared **before** conversion, or
#'     `NA_integer_` when nothing was read. Held so a caller that goes on to
#'     write the converted document can say the format moved, without
#'     re-deriving the comparison or reading the file twice.
#' @keywords internal
.datom_read_manifest <- function(conn,
                                 scope = c("storage", "clone", "head"),
                                 operation = c("read", "write")) {
  scope <- match.arg(scope)
  operation <- match.arg(operation)

  source <- switch(scope,
    storage = ".metadata/manifest.json",
    clone = ".datom/manifest.json",
    head = ".datom/manifest.json (last commit)"
  )
  absent <- list(
    ok = FALSE, absent = TRUE, manifest = NULL, error = NULL,
    declared = NA_integer_
  )

  if (scope == "clone" &&
      !fs::file_exists(fs::path(conn$path, ".datom", "manifest.json"))) {
    return(absent)
  }

  head_text <- if (scope == "head") {
    .datom_git_head_file(conn$path, ".datom/manifest.json")
  }
  if (scope == "head" && is.null(head_text)) return(absent)

  # The handler covers the read ONLY. The schema check below must stay outside
  # it: inside, a refusal would come back as an IO failure and every caller's
  # tolerance would apply to it.
  read <- tryCatch(
    list(
      ok = TRUE,
      absent = FALSE,
      # `fromJSON(simplifyVector = FALSE)` is what `read_json()` does to a file,
      # so the committed copy parses exactly as the working tree's would.
      manifest = switch(scope,
        storage = .datom_storage_read_json(conn, ".metadata/manifest.json"),
        clone = jsonlite::read_json(fs::path(conn$path, ".datom", "manifest.json")),
        head = jsonlite::fromJSON(head_text, simplifyVector = FALSE)
      ),
      error = NULL,
      declared = NA_integer_
    ),
    error = function(e) {
      .datom_pass_credentials(e)
      list(
        ok = FALSE, absent = FALSE, manifest = NULL, error = e,
        declared = NA_integer_
      )
    }
  )

  if (!read$ok) return(read)

  # A format above what this build supports is a refusal for a writer and a
  # rebuild for a reader -- same evidence, opposite responses, because reads limp
  # and writes stop. The refusal is caught here ONLY on the read path, and the
  # condition is kept: if the rebuild then turns out to be impossible, the
  # original refusal is what the user gets, never an IO failure wearing its
  # clothes.
  too_new <- NULL
  declared <- if (operation == "read") {
    tryCatch(
      .datom_check_schema_version(read$manifest, source, operation = operation),
      datom_schema_unsupported = function(cnd) {
        too_new <<- cnd
        NA_integer_
      }
    )
  } else {
    .datom_check_schema_version(read$manifest, source, operation = operation)
  }

  # `datom_schema_invalid` is deliberately NOT caught above: a value that is not
  # a schema version at all means a corrupt or hand-edited document, and a
  # corrupt manifest has to keep failing visibly rather than being quietly
  # reconstructed.

  if (is.null(too_new)) {
    # The check runs first and the upgrade only on what survives it: there is no
    # step for a version this build does not know, so the dispatcher must never
    # see one.
    read$manifest <- .datom_manifest_upgrade(read$manifest, declared)
    read$declared <- declared
  } else {
    # Held for callers that report which format the document was in. The number
    # is taken off the raw document because the check threw instead of returning
    # it.
    read$declared <- suppressWarnings(as.integer(read$manifest$schema_version))
  }

  # Writers never reach a rebuild, on either trigger. A writer meeting a manifest
  # whose artifact list it cannot reach is refused at the door instead
  # (`.datom_check_write_entry()`), because overwriting an index this build cannot
  # account for leaves the repo wrong for everybody, where a reader's guess costs
  # one person one session.
  if (operation != "read") return(read)

  reason <- if (!is.null(too_new)) {
    "schema"
  } else if (is.list(read$manifest) && !("artifacts" %in% names(read$manifest))) {
    # Absent, never merely empty. An empty artifact list is what a brand-new repo
    # looks like, so rebuilding on empty would cost a storage listing on every
    # call against every healthy repo and would hide a truncated document behind
    # a plausible answer.
    "shape"
  } else {
    NULL
  }

  if (is.null(reason)) return(read)

  attempt <- tryCatch(
    list(ok = TRUE, manifest = .datom_rebuild_manifest(conn, read$manifest)),
    error = function(e) {
      .datom_pass_credentials(e)
      list(ok = FALSE, manifest = NULL, error = e)
    }
  )

  # A per-artifact document this build cannot read stops the rebuild rather than
  # being softened into a missing row: that document is stamped and not
  # reconstructible, so there is nothing to salvage. Survivability is available
  # exactly when the break was manifest-only.
  #
  # Re-signalled from OUT HERE, not from a handler beside the one above. A
  # `stop(cnd)` inside one `tryCatch()` handler is caught by that same
  # `tryCatch()`'s `error` handler -- verified, and the opposite of what the
  # syntax suggests -- so the two-handler spelling of this silently turned every
  # refusal below into an IO failure.
  if (!isTRUE(attempt$ok) &&
      inherits(attempt$error,
               c("datom_schema_unsupported", "datom_schema_invalid"))) {
    stop(attempt$error)
  }

  if (isTRUE(attempt$ok)) {
    .datom_warn_manifest_rebuilt(
      source, reason, read$declared, length(attempt$manifest$artifacts)
    )
    read$manifest <- attempt$manifest
    return(read)
  }

  # The rebuild could not be done. For a too-new document the original refusal
  # stands -- reporting it as an unreadable manifest is the one thing the schema
  # contract forbids at every reader. For an unreachable shape the document was
  # readable, so the failure is the storage one and each caller keeps its own
  # policy for that.
  if (!is.null(too_new)) stop(too_new)

  read$ok <- FALSE
  read$manifest <- NULL
  read$error <- attempt$error

  read
}

#' Which Project an Artifact Belongs To, From the Repo Rather Than a Label
#'
#' The cascade both pointer constructors use -- [datom_member()] and
#' [datom_parent()] -- to answer "which project is this artifact in" without
#' trusting the connection it was reached through.
#'
#' **Why a label cannot be trusted.** On a connection built from a clone, datom
#' reads `project_name` out of `.datom/project.yaml`, so it is the repo's own
#' declaration. On a **reader** connection it is a string the caller passed to
#' [datom_get_conn()]: the namespace comes from the store's root and prefix, and
#' nothing compares the label against the repo. Both constructors write the name
#' they settle on into a stored document -- a member's `id$project` is hashed into
#' the set's `data_sha` and cited afterwards, and a parent's `source` is part of
#' the declaring table's version -- so a label nobody checked would be durable
#' wrong data that no hash and no validator can notice.
#'
#' Three steps, cheapest and most trustworthy first:
#'
#' 1. **The artifact's own snapshot**, which the caller has already read. Free,
#'    and it is the writing repo's declaration.
#' 2. **The manifest of the namespace the artifact lives in**. One extra read, and
#'    only for an artifact written before datom recorded the field -- which is
#'    every artifact in every existing repo, so this is the common path in this
#'    release rather than a rare one. Goes through the gated reader, so a
#'    manifest whose format this build cannot read is handled the one way datom
#'    handles that anywhere; when the manifest is unusable, that reader can
#'    escalate to reconstructing the index from a namespace listing, which is
#'    accepted because a repo in that state needs attention regardless.
#' 3. **The connection's label**, said out loud to be unverified.
#'
#' **One gap, named rather than guarded.** When the manifest has to be
#' reconstructed and the document it replaced recorded no project name, the
#' reconstruction fills that field from the connection
#' ([.datom_rebuild_manifest()]), so step 2 can hand back the label while looking
#' like the repo's declaration. What is lost there is the *warning*, not the
#' value: the string is exactly the one step 3 would have returned. Closing it
#' properly means the shared manifest reader reporting whether the document it
#' returned was reconstructed, which is a change to that reader rather than to
#' this cascade.
#'
#' @param conn The connection the artifact was read through.
#' @param snap The artifact's metadata snapshot, already read and already checked
#'   for a format this build understands.
#' @param what What is being declared -- `"member"` or `"parent"` -- used only to
#'   word the unverified-fallback warning.
#' @return A single non-empty string.
#' @keywords internal
.datom_declared_project <- function(conn, snap, what = "member") {
  recorded <- if (is.list(snap) && "project" %in% names(snap)) snap$project
  if (.datom_is_text_scalar(recorded)) return(recorded)

  manifest <- .datom_read_manifest(conn, scope = "storage", operation = "read")
  if (isTRUE(manifest$ok)) {
    declared <- manifest$manifest$project_name
    if (.datom_is_text_scalar(declared)) return(declared)
  }

  # The label is the repo's own declaration whenever the connection was built from
  # a clone, so calling it unverified there would be a wrong statement. It is
  # unverified only for a reader, where the caller supplied the string.
  if (!(identical(conn$role, "developer") && !is.null(conn$path))) {
    cli::cli_warn(c(
      paste0("Recording an unverified project name on this {what}: ",
             "{.val {conn$project_name}}."),
      "i" = paste0("Neither the artifact's own metadata nor the project ",
                   "manifest names its project, so the name on your ",
                   "connection was used -- and nothing checks that name ",
                   "against the repo."),
      "i" = paste0("Rewrite the artifact with a current datom to record its ",
                   "project, or connect with the project name the repo ",
                   "declares.")
    ))
  }

  conn$project_name
}

#' A Manifest's Rows, From Its Text
#'
#' @param text The manifest as one string, or `NULL` when there is none.
#' @param current `TRUE` to check the declared format and convert the document
#'   to the current shape before taking its rows, so two copies compare like
#'   for like. `FALSE` (the default) only reads names, from either shape, and
#'   never refuses: the callers that only need names include the merge-conflict
#'   message, which must not be replaced by a format refusal about the remote's
#'   copy.
#' @param source The copy's name, for a format refusal.
#' @return A named list of rows (empty when there is no manifest), or `NULL`
#'   when the text does not parse.
#' @keywords internal
.datom_manifest_rows <- function(text, current = FALSE,
                                 source = ".datom/manifest.json") {
  if (is.null(text)) return(list())
  doc <- tryCatch(
    jsonlite::fromJSON(text, simplifyVector = FALSE),
    error = function(e) NULL
  )
  if (!is.list(doc)) return(NULL)

  if (isTRUE(current)) {
    declared <- .datom_check_schema_version(doc, source, operation = "write")
    return(.datom_manifest_upgrade(doc, declared)$artifacts %||% list())
  }

  # The artifact list's name before schema v2 is `tables`.
  doc$artifacts %||% doc$tables %||% list()
}

#' The Kind an Artifact's Own Metadata Declares
#'
#' `NA` rather than an abort for a kind this build has never heard of. The
#' payload-key builder refuses such a value outright, so without this the whole
#' validation run would stop on one artifact written by a newer datom -- and a
#' validator that cannot finish reports nothing about the artifacts it never
#' reached. Reads limp.
#'
#' An absent `kind` reads as `"table"`, because every document written before the
#' field existed describes one. So does a document that could not be read at all:
#' the caller reports the missing payload for it exactly as before.
#'
#' @param meta A parsed `metadata.json`, or `NULL` when there is none.
#' @return `"table"`, `"set"`, or `NA_character_`.
#' @noRd
.datom_declared_artifact_kind <- function(meta) {
  if (!is.list(meta)) return("table")

  kind <- meta$kind %||% "table"
  if (!.datom_is_text_scalar(kind) || !kind %in% .datom_artifact_kinds) {
    return(NA_character_)
  }

  kind
}
