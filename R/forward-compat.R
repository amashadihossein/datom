# Forward compatibility: keeping a document readable and writable by builds that
# do not know its full shape.
#
# The problem this file exists for. A datom-owned document can arrive carrying a
# top-level field this build has never heard of -- a collaborator on a newer
# datom wrote it and this developer pulled. Datom's write path does not edit such
# a document in place; it rebuilds it from scratch from what it knows and
# overwrites the file. So an older build does not merely miscompute around the
# unfamiliar field: it DELETES it. Every field datom writes today happens to be
# recomputable from data it still holds, so nothing is lost yet; the rule exists
# for the first field that is not.
#
# Nothing here can be retrofitted. A build already installed and pinned in an
# renv.lock will keep deleting fields it does not know, because the preserving
# has to happen inside the build doing the writing. That is why this ships now
# rather than when a non-recomputable field first appears.


#' Every Metadata Field Name This Build Knows
#'
#' The two halves of the classification joined: the fields that make up a
#' version's identity, and the fields datom deliberately keeps out of it. A name
#' in neither half is a name this build cannot place.
#'
#' A function rather than a stored vector, for two reasons that both bite.
#' `R/` is sourced alphabetically (DESCRIPTION declares no `Collate`), and this
#' file sorts before `R/utils-sha.R` where both halves are defined -- so a
#' constant built from them here would be built from values that do not exist
#' yet and the package would fail to install. Deriving it at call time also means
#' it cannot fall out of step with either half.
#'
#' **Append-only.** A name that has ever been written must keep classifying
#' forever, including names datom no longer writes: a build that forgets one
#' meets an older document, fails to place a field it should know, and starts
#' preserving as unfamiliar something it could have handled -- or, once the
#' write-side refusal lands, refuses the document outright and blocks the
#' upgrade direction, which must always work.
#'
#' @return Character vector of field names, unsorted.
#' @keywords internal
.datom_metadata_known_fields <- function() {
  union(.datom_metadata_identity_fields, .datom_metadata_excluded_fields)
}


# Every field name this build writes into one artifact's row in
# `.datom/manifest.json`. Append-only, for the reason above.
#
# Kept as its own list rather than derived from the row builder, because the
# builder is what this list polices: a row assembled from `.datom_build_*`-style
# output could never disagree with a vocabulary read off that same output. The
# forcing function is a test that writes a real artifact and asserts every field
# on the resulting row appears here, so adding a field to the builder without
# classifying it fails rather than passing silently.
#
#   kind                            which kind of artifact the row describes
#   current_version                 the version the row points at
#   current_data_sha                that version's content identity
#   last_updated                    when the row was last rewritten
#   size_bytes, version_count       counters the summary block aggregates
#   member_count                    sets only -- carried INSTEAD of size_bytes,
#                                   because nothing aggregates a set's byte size
#                                   and the member count is what a consumer asks
#                                   for. So no single row carries every name on
#                                   this list, which is why the forcing test
#                                   below it needs one row of each kind.
#   original_file_sha               imported artifacts only
#   original_format                 imported artifacts only
.datom_manifest_entry_known_fields <- c(
  "current_data_sha", "current_version", "kind", "last_updated", "member_count",
  "original_file_sha", "original_format", "size_bytes", "version_count"
)


#' Carry Unrecognised Top-Level Fields Onto a Rebuilt Document
#'
#' Copies onto `rebuilt` every top-level field of `prior` whose name is not in
#' `known`, so a field this build cannot place survives being rewritten.
#'
#' **Only unrecognised fields are carried, and that narrowness is the design.**
#' A field datom knows about keeps exactly the behaviour it has today, including
#' disappearing when this write does not set it. `original_format` is the case
#' that makes the difference concrete: a table first imported from a CSV and
#' later written straight from a data frame has no format to declare, and the
#' row is meant to stop claiming one. Carrying every absent field forward
#' instead of only the unplaceable ones would leave that claim standing against
#' a version it does not describe -- a wrong statement, which is worse than a
#' missing one.
#'
#' Where `rebuilt` already has a field, `rebuilt` wins. That cannot happen for a
#' genuinely unrecognised field, since this build only writes names it knows;
#' stating the precedence costs one term and removes the question.
#'
#' Top-level only, at each level separately. A field nested inside a value datom
#' does understand -- inside `custom`, or inside the manifest's `summary` block
#' -- is not this function's business: `custom` is carried whole as one
#' recognised field, and `summary` is a derived aggregate that is meant to be
#' recomputed.
#'
#' A field whose value is JSON `null` gets no special handling. Absence in a
#' datom document is spelled by omitting the key, never by nulling it, so such a
#' field is already off-convention; it is carried, but a `null` re-serialises as
#' an empty object rather than as `null`.
#'
#' @param rebuilt The document this build assembled, a named list.
#' @param prior The document that was already on disk, a named list, or `NULL` /
#'   anything unparsed when there was none -- in which case there is nothing to
#'   carry and `rebuilt` is returned unchanged.
#' @param known Character vector of field names this build can place.
#' @return `rebuilt`, with the unrecognised fields of `prior` appended.
#' @keywords internal
.datom_carry_unknown_fields <- function(rebuilt, prior, known) {
  if (!is.list(rebuilt)) return(rebuilt)
  if (!is.list(prior)) return(rebuilt)

  prior_names <- names(prior)
  if (is.null(prior_names)) return(rebuilt)

  unknown <- setdiff(prior_names, c(known, names(rebuilt)))
  unknown <- unknown[nzchar(unknown)]
  if (length(unknown) == 0L) return(rebuilt)

  rebuilt[unknown] <- prior[unknown]

  rebuilt
}


#' The Metadata Document Already in the Clone, If Any
#'
#' Reads `{name}/metadata.json` from the local git checkout, for the one purpose
#' of finding fields to carry forward. Returns `NULL` when there is no such file
#' or it will not parse -- both mean there is nothing to preserve, and neither is
#' this function's business to report: a brand-new artifact legitimately has no
#' prior document, and an unparseable one fails moments later on its own terms.
#'
#' **The clone's copy, not storage's.** Three reasons, any one sufficient: it is
#' the file being overwritten, so preserving its own content is the claim being
#' made; it is a local file read rather than a network round trip; and it is
#' where a pull from a collaborator on a newer datom lands. Storage cannot
#' legitimately hold a newer document than the clone, because git is written
#' first and gates the storage mirror -- if it does, that is drift, and
#' `datom_validate()` owns drift.
#'
#' @param conn A `datom_conn` object with a local path.
#' @param name Artifact name.
#' @return The parsed document, or `NULL`.
#' @keywords internal
.datom_prior_metadata <- function(conn, name) {
  if (is.null(conn$path) || !nzchar(conn$path)) return(NULL)

  path <- fs::path(conn$path, name, "metadata.json")
  if (!fs::file_exists(path)) return(NULL)

  tryCatch(jsonlite::read_json(path), error = function(e) NULL)
}


# --- The write entry -----------------------------------------------------------
#
# Carrying an unfamiliar field forward (above) keeps a write from destroying
# information. It does not make the write CORRECT. A build that meets a field it
# cannot place has been handed a document by a newer datom, and it would go on to
# recompute that document's version identity from the fields it does know --
# reaching a different answer from the build that wrote it, on content that never
# moved. So the write stops instead.
#
# Reads limp, writes stop. That asymmetry is deliberate and it runs through the
# whole schema design: a reader that guesses wrong gives one wrong answer to one
# person, while a writer that guesses wrong leaves the repo wrong for everybody.
#
# Everything in this section runs BEFORE any hashing, any local file write and
# any commit, so a refusal leaves nothing half-written. A write is several steps
# -- local files, one commit, then the storage mirror -- and stopping halfway
# through is worse than the disagreement being prevented.
#
# ALL OF IT READS THE CLONE, never storage. The clone is the copy being
# overwritten, reading it costs no network round trip, it is where a pull from a
# collaborator on a newer datom lands, and storage cannot legitimately be ahead
# of git because git is written first and gates the mirror.


# Every field name this build writes at the TOP LEVEL of `.datom/manifest.json`,
# plus every name that has ever been written there. Append-only, and never
# pruned: a build that forgets a name meets an OLDER document, fails to place a
# key it should know, and refuses it -- blocking the upgrade direction, which is
# the one direction that must always work.
#
#   schema_version    which format the document is in
#   project_name      the project this manifest belongs to
#   artifacts         the artifact list, keyed by name
#   summary           aggregate counters, recomputed on every write
#   updated_at        when the document was last rewritten
#
# RETIRED, still recognised:
#   tables            the artifact list's name before schema v2. Documents
#                     carrying it exist unchanged in the world. The conversion
#                     renames it before this list is consulted, so in practice
#                     the entry is what makes the check safe if it is ever
#                     consulted on an unconverted document -- and it is the
#                     worked example of retiring a name by marking it.
.datom_manifest_known_fields <- c(
  "artifacts", "project_name", "schema_version", "summary", "tables",
  "updated_at"
)


#' The Writer Floor This Build Raises a Repo To
#'
#' The lowest datom version a repo accepts writes from, once a build of this
#' release has initialised it, written to it or repointed it (R3.8, decision
#' 16). A fixed number, not the running version: a repo made by a later release
#' must not refuse earlier ones that work. A minor version, never a patch: a
#' CRAN fix of the previous release is a patch bump made from `main` without
#' this feature, and must not pass.
#'
#' **Raised only by the owner, for a real incompatibility. Whoever raises it
#' bumps `DESCRIPTION`'s `Version` to at least the same number in the same
#' change**, or `dev` builds and the test suite refuse their own repos.
#'
#' @keywords internal
# Before raising it, read "The writer floor" in dev/engineering-notes.md.
.datom_min_writer_version <- "0.3.0"


#' A Parsed `project.yaml` With the Writer Floor Raised
#'
#' The one rule for raising the floor, used by the write routes and
#' [datom_repo_set_data_store()] ([datom_init_repo()] writes the constant
#' itself, since a new file has no floor to keep): `min_writer_version` becomes
#' [.datom_min_writer_version] when absent or lower; a higher floor (set by a
#' later release) is never lowered. A value that does not parse is left for
#' [.datom_check_writer_floor()] to refuse, which every caller runs first.
#'
#' @param cfg A parsed `project.yaml` (a list).
#' @return `cfg`, with the floor raised when it was absent or lower.
#' @keywords internal
.datom_floor_raised <- function(cfg) {
  current <- cfg$min_writer_version
  parsed <- if (is.null(current)) NULL else {
    tryCatch(as.package_version(as.character(current)), error = function(e) NULL)
  }
  if (!is.null(current) && is.null(parsed)) return(cfg)
  if (is.null(parsed) || parsed < as.package_version(.datom_min_writer_version)) {
    cfg$min_writer_version <- .datom_min_writer_version
  }
  cfg
}


#' Pull, Then Check the Writer Floor
#'
#' The floor check at the start of the `datom_repo_*` commands that commit or
#' push (R3.8): [datom_repo_set_data_store()], [datom_repo_attach_governance()],
#' [datom_repo_commit()] and [datom_repo_push()], which checked no floor until
#' 0.3.0. The pull first, so a floor a teammate has raised binds this command.
#' The write routes get the same two steps from their entry check and their
#' opening pull.
#'
#' @param conn A developer `datom_conn`.
#' @param pull `FALSE` to check the clone as it is, for
#'   `datom_repo_commit(push = FALSE)`: a local commit should not need the
#'   network, and its later push goes through [datom_repo_push()], which pulls
#'   and checks.
#' @return Invisibly `NULL`. Aborts when the floor is above the installed
#'   version.
#' @keywords internal
.datom_writer_floor_gate <- function(conn, pull = TRUE) {
  if (isTRUE(pull)) .datom_git_pull(conn$path, pat = conn$github_pat)
  .datom_check_writer_floor(conn)
}


#' Raise the Writer Floor in the Clone, for a Write's Own Commit
#'
#' For [datom_write()] and [datom_write_set()], beside the clone's other files
#' (R3.8, decision 19). Writes [.datom_floor_raised()]'s result to the clone's
#' `.datom/project.yaml` when it changes anything, and makes no commit: the
#' caller adds the file to the write's own commit. A separate commit would take
#' whatever the user has staged, since a commit takes the whole index, and would
#' move HEAD at a step `datom_sync()` reads as a write that failed partway.
#'
#' The file was read and checked by the write's entry check, which refuses one
#' that does not parse or whose floor is above this build.
#'
#' @param conn A developer `datom_conn`.
#' @return `".datom/project.yaml"` when the floor was raised, else
#'   `character()`.
#' @keywords internal
.datom_write_floor_local <- function(conn) {
  rel <- ".datom/project.yaml"
  yaml_path <- fs::path(conn$path, rel)
  if (!fs::file_exists(yaml_path)) return(character())
  cfg <- yaml::read_yaml(yaml_path)
  raised <- .datom_floor_raised(cfg)
  if (identical(raised, cfg)) return(character())
  tmp_path <- fs::path(conn$path, ".datom", "project.yaml.tmp")
  yaml::write_yaml(raised, tmp_path)
  fs::file_move(tmp_path, yaml_path)
  rel
}


#' Put Back a Floor Edit a Stopped Write Left Uncommitted
#'
#' A write that stops after it raised the floor in the clone
#' ([.datom_write_floor_local()]) and before its commit leaves
#' `.datom/project.yaml` changed. Left there, a teammate's change to the file
#' would block the next pull, and the re-run would find the floor already
#' raised and never commit it. So every pull, right after its merge check,
#' restores the file from HEAD when the only difference is the floor raised by
#' this build's rule, and says so (class `datom_floor_leftover_reset`). That
#' edit is almost always datom's own, but a user can make the same one by hand,
#' so the reset is never silent.
#'
#' Does nothing otherwise, and never errors: when HEAD has no copy, when either
#' copy does not parse, when the file has any other difference, or when its
#' staged and working copies differ. It is its own step rather than part of
#' heal's reset ([.datom_reset_unfinished()]), whose list is read as artifacts'
#' files and would report this one as an artifact named `.datom`.
#'
#' @param path The clone's path.
#' @return Invisibly `TRUE` when the file was restored, else `FALSE`.
#' @keywords internal
.datom_reset_floor_leftover <- function(path) {
  rel <- ".datom/project.yaml"
  yaml_path <- fs::path(path, rel)
  if (!fs::file_exists(yaml_path)) return(invisible(FALSE))
  head_text <- .datom_git_head_file(path, rel)
  if (is.null(head_text)) return(invisible(FALSE))
  work_text <- paste(readLines(yaml_path, warn = FALSE), collapse = "\n")
  if (identical(sub("\n+$", "", head_text), work_text)) return(invisible(FALSE))
  parse <- function(text) tryCatch(yaml::yaml.load(text), error = function(e) NULL)
  head_cfg <- parse(head_text)
  work_cfg <- parse(work_text)
  if (!is.list(head_cfg) || !is.list(work_cfg)) return(invisible(FALSE))
  if (identical(head_cfg, work_cfg)) return(invisible(FALSE))
  if (!identical(.datom_floor_raised(head_cfg), work_cfg)) return(invisible(FALSE))
  st <- git2r::status(git2r::repository(path), staged = TRUE, unstaged = TRUE,
                      untracked = FALSE)
  in_both <- rel %in% unlist(st$staged, use.names = FALSE) &&
    rel %in% unlist(st$unstaged, use.names = FALSE)
  if (in_both) return(invisible(FALSE))
  .datom_restore_files(path, rel)
  floor <- .datom_min_writer_version
  cli::cli_inform(
    c("i" = "Put {.file .datom/project.yaml} back to its last commit: its only \
             change was the writer floor, raised to \
             {floor} and never committed. The next \
             {.fn datom_write} commits the floor itself."),
    class = "datom_floor_leftover_reset"
  )
  invisible(TRUE)
}


#' Refuse a Write This Repo Has Declared Too Old
#'
#' A repo may state the lowest version of datom it accepts writes from. The
#' field is optional and lives in `project.yaml`; **absent means no limit**, so
#' no repo written so far changes behaviour.
#'
#' It exists for the two cases the vocabulary check structurally cannot see,
#' because neither introduces a new field name: a change in what an existing
#' field *means*, and a block for a reason that is not about format at all
#' ("0.1.4 wrote bad hashes, do not let it write here"). A version number is the
#' right currency for both -- the schema number cannot carry them, since it does
#' not move for a change that is reader-safe, and a package version directly
#' answers the question a refusal raises.
#'
#' **The reading half shipped in 0.2.0, before anything set the field**, and
#' that ordering is the whole point: a build that does not look for the field
#' can never be bound by it, which is why releases before 0.2.0 cannot be
#' stopped. From 0.3.0, [.datom_floor_raised()] sets it to
#' [.datom_min_writer_version] (R3.8).
#'
#' A value that will not parse as a version **aborts** rather than being ignored.
#' Treating a malformed floor as no floor would turn a typo in a policy field
#' into a silently disabled policy.
#'
#' **Read from the clone's `.datom/project.yaml` on every call**, never from a
#' copy taken when the connection was made: every write now pulls before its own
#' work, and a floor raised in a commit that pull brings in has to bind the write
#' it arrived in. The parse is gated like every other read of this file (its
#' declared format first). A file that exists but cannot be read or parsed stops
#' the write: a floor that cannot be read is not the same as no floor. No clone,
#' or a clone with no `project.yaml`, has no declaration to read and passes; a
#' write without a clone is refused by the role check, and a connection cannot
#' be made from a clone without the file.
#'
#' @param conn A `datom_conn` object.
#' @return Invisibly `NULL`. Aborts when the running build is older than the
#'   declared floor.
#' @keywords internal
.datom_check_writer_floor <- function(conn) {
  if (is.null(conn$path) || !nzchar(conn$path)) return(invisible(NULL))

  yaml_path <- fs::path(conn$path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) return(invisible(NULL))

  cfg <- tryCatch(yaml::read_yaml(yaml_path), error = function(e) e)
  if (inherits(cfg, "error") || !(is.null(cfg) || is.list(cfg))) {
    reason <- if (inherits(cfg, "error")) {
      conditionMessage(cfg)
    } else {
      "It does not hold a set of named fields."
    }
    cli::cli_abort(
      c(
        "Cannot read {.file .datom/project.yaml}, so datom cannot check which \\
         versions of datom this repo accepts writes from.",
        "x" = "{reason}",
        "i" = "datom changed nothing.",
        "i" = "Restore the file from git ({.code git checkout -- .datom/project.yaml}) \\
               or correct it, then re-run."
      ),
      class = "datom_project_config_unreadable"
    )
  }

  .datom_check_project_schema(cfg, source = yaml_path, operation = "write")

  declared <- cfg$min_writer_version
  if (is.null(declared)) return(invisible(NULL))

  usable <- length(declared) == 1L && !is.na(declared) &&
    (is.character(declared) || is.numeric(declared))

  floor <- if (usable) {
    tryCatch(as.package_version(as.character(declared)), error = function(e) NULL)
  } else {
    NULL
  }

  if (is.null(floor)) {
    cli::cli_abort(
      c(
        "{.field min_writer_version} in {.file project.yaml} is not a usable version.",
        "x" = "Got: {.val {declared}}",
        "i" = "Expected a single version string, e.g. {.val 0.2.0}.",
        "i" = "Remove the field to accept writes from any version."
      ),
      class = "datom_writer_floor_invalid"
    )
  }

  installed <- utils::packageVersion("datom")
  if (installed >= floor) return(invisible(NULL))

  cli::cli_abort(
    c(
      "This repo accepts writes from datom {as.character(floor)} or newer.",
      "x" = "Installed datom is {as.character(installed)}.",
      "i" = "Declared by {.field min_writer_version} in {.file project.yaml}.",
      .datom_upgrade_bullets(schema_pointer = FALSE)
    ),
    class = "datom_writer_floor"
  )
}


#' Refuse a Document Carrying a Field This Build Cannot Place
#'
#' Compares one document's **top-level** key names against the names this build
#' can classify, and aborts naming any it cannot. The evidence is in the file:
#' no version comparison, no configuration, no network.
#'
#' Chosen over a declared version floor as the *primary* mechanism for one
#' reason -- **it cannot be forgotten.** A floor protects a repo only if somebody
#' remembers to raise it; this fires on the evidence whether or not anyone did
#' anything.
#'
#' **Top-level keys only, and that is a scope rather than a shortcut.** It means
#' do not descend into a value -- `custom` holds arbitrary user keys by design
#' and is classified as one recognised field, and the manifest's `summary` block
#' is a derived aggregate that is rebuilt on every write. It does **not** mean
#' skip the manifest's artifact entries: an entry is its own document for this
#' purpose and gets checked against its own vocabulary.
#'
#' **The check cannot fire on the upgrade path**, and no code guards against
#' that: a newer build's vocabulary is a superset of every older build's, so it
#' can never meet a name it does not know. A directional special case would be
#' dead code protecting an unreachable state.
#'
#' The accepted cost is that any release adding a field to a datom-owned document
#' forces a fleet-wide **writer** upgrade, cosmetic additions included. Writes
#' are infrequent, done by few people, and they change content -- a false refusal
#' costs one person an install, a miss costs corrupted data.
#'
#' @param doc Parsed document. A non-list, or a list with no names, has no
#'   top-level keys to classify and passes through: it is not this check's job to
#'   report a malformed document, and the write fails on it moments later on its
#'   own terms.
#' @param known Character vector of field names this build can place.
#' @param source Path or key of the document, for the message.
#' @return Invisibly `NULL`. Aborts on an unclassifiable key.
#' @keywords internal
.datom_check_document_vocabulary <- function(doc, known, source) {
  if (!is.list(doc)) return(invisible(NULL))

  keys <- names(doc)
  if (is.null(keys)) return(invisible(NULL))

  keys <- keys[nzchar(keys)]
  unknown <- setdiff(keys, known)
  if (length(unknown) == 0L) return(invisible(NULL))

  # The evidence in full, so a wrong inference can be reported: the document,
  # the names, and the build that could not place them.
  installed <- as.character(utils::packageVersion("datom"))
  cli::cli_abort(
    c(
      "{.val {source}} carries {length(unknown)} field{?s} this build of datom \\
       cannot place.",
      "x" = "Unrecognised: {.field {unknown}}.",
      "x" = "Installed datom is {installed}.",
      "i" = "A newer datom wrote this document, and this build would rewrite it \\
             without accounting for what it cannot place.",
      .datom_upgrade_bullets(),
      "i" = "Alternatively, write from the build that produced it."
    ),
    class = "datom_vocabulary_unknown"
  )
}


#' Everything a Write Must Clear Before It Starts
#'
#' The one entry sequence for every write route. Ordered, and the order matters:
#'
#' 1. **The floor** -- refuse if this repo has declared this build too old.
#' 2. **The manifest, read through the one shared reader**, which checks the
#'    declared format and then converts an older document in memory. Refusing a
#'    format from the future has to happen before the conversion, because there
#'    is no conversion step for a version this build has never heard of.
#' 3. **The shape the conversion reached.** If the artifact list is still absent
#'    after the chain has run, this document belongs to a lineage this build
#'    cannot produce -- refuse rather than overwrite it in an older shape.
#' 4. **The vocabulary**, on the manifest's top level, on each of its artifact
#'    entries, and on each per-artifact metadata document this write will touch.
#'
#' **Why step 3 is worded as "still absent after the chain" and not "absent".**
#' A current build meeting a pre-rename repo finds no artifact list either, and a
#' rule that refused on that would deadlock the very upgrade it exists to
#' protect: no repo could ever move forward. The discriminator is not the key, it
#' is whether the chain can *reach* the shape. Note the deliberate asymmetry with
#' the reader, which will one day *rebuild* on this same condition -- same
#' evidence, opposite response, because reads limp and writes stop.
#'
#' **Which per-artifact documents get checked depends on the route**, which is
#' why `artifact` exists. A table write or a metadata-only sync touches one
#' artifact; the mirror-everything route touches all of them, and it is the route
#' with no artifact name in its arguments at all. Both cases enumerate through
#' [.datom_clone_artifact_names()], the same helper the mirror route itself uses,
#' so the door cannot end up inspecting a different set than the one that gets
#' written.
#'
#' **Callable more than once, and one route calls it twice.** Nothing here
#' mutates anything, so re-running it is free. The metadata-only route pulls from
#' the remote as its first act -- after this check has already read the clone --
#' so a collaborator's newer document can arrive in that pull; that route runs
#' the sequence again afterwards. See `.datom_sync_metadata()`.
#'
#' @param conn A `datom_conn` object.
#' @param artifact Names of the artifacts this write touches (one for a table or
#'   set write; every table in the preview for [datom_sync()], whose one heal may
#'   publish any of them), or `NULL` to check every artifact present in the
#'   clone.
#' @return Invisibly `NULL`. Aborts on any refusal.
#' @keywords internal
.datom_check_write_entry <- function(conn, artifact = NULL) {
  .datom_check_writer_floor(conn)

  # No clone, nothing to inspect. A reader-role connection lands here and then
  # fails a few lines later with a clearer message about needing the developer
  # role; letting that message stand beats replacing it with a vaguer one.
  if (is.null(conn$path) || !nzchar(conn$path)) return(invisible(NULL))

  # Writes go only where governance and the data repo agree (R3.6). Decided from
  # the connection, so a connection with no governance -- and heal's merge
  # finish, which passes a path-only one -- skips it and reads no storage. Here,
  # in the one check every write route passes, rather than in each route: the
  # check it replaces sat in two routes and missed the rest.
  if (!is.null(conn$gov_root)) .datom_check_location_agrees(conn)

  read <- .datom_read_manifest(conn, "clone", operation = "write")

  # `ok = FALSE` is either an absent manifest -- a repo where nothing has been
  # written, so nothing can disagree -- or a file that will not parse, which is
  # not a compatibility failure and not this check's to report: the write fails
  # on the same file moments later with the parser's own error.
  if (read$ok) {
    if (!("artifacts" %in% names(read$manifest))) {
      installed <- as.character(utils::packageVersion("datom"))
      cli::cli_abort(
        c(
          "Cannot find an artifact list in {.file .datom/manifest.json}.",
          "x" = "The document declares schema v{read$declared} and holds no \\
                 artifact list this build can reach.",
          "x" = "Installed datom is {installed}.",
          "i" = "A newer datom may have restructured it. Writing now would \\
                 replace it with a shape this build invented.",
          .datom_upgrade_bullets(),
          "i" = "Alternatively, restore the file from git history."
        ),
        class = "datom_shape_unreachable"
      )
    }

    .datom_check_document_vocabulary(
      read$manifest, .datom_manifest_known_fields, ".datom/manifest.json"
    )

    purrr::iwalk(read$manifest$artifacts %||% list(), function(entry, nm) {
      .datom_check_document_vocabulary(
        entry, .datom_manifest_entry_known_fields,
        paste0(".datom/manifest.json (artifact ", nm, ")")
      )
    })
  }

  to_check <- if (is.null(artifact)) {
    .datom_clone_artifact_names(conn)
  } else {
    artifact
  }

  purrr::walk(to_check, function(nm) {
    doc <- .datom_prior_metadata(conn, nm)
    if (is.null(doc)) return(invisible(NULL))

    source <- paste0(nm, "/metadata.json")

    # The schema check belongs here as much as the vocabulary one, and this is
    # the only place it happens for this document on a write. The metadata-only
    # route copies the clone's copy straight to storage, so before this existed a
    # document pulled from a collaborator on a newer datom went through
    # unexamined.
    .datom_check_schema_version(doc, source, operation = "write")

    .datom_check_document_vocabulary(
      doc, .datom_metadata_known_fields(), source
    )
  })

  invisible(NULL)
}
