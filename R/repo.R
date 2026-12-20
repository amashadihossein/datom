# Data-repo git operations
#
# Exported helpers that let a downstream package (datomanager) mutate the data
# repo without touching it directly. Every data-repo git write routes through
# these helpers -- this upholds the two-repos invariant: gov code commits only
# to the gov clone; data-repo writes always go through datom.


#' Rewrite the Data Store Pointer in project.yaml
#'
#' Updates `storage.data` in `.datom/project.yaml` to point at `new_store`,
#' then commits and pushes the data repo. This is the data-side bookkeeping
#' step of a store relocation.
#'
#' **Read-modify-write contract**: the function reads the full existing
#' `project.yaml`, modifies **only** `storage.data`, and writes back. It
#' never reconstructs the file from conn fields. This preserves
#' `storage.governance` on governed projects (it is permanent once written)
#' and any other fields not owned by this function.
#'
#' For governed projects the authoritative address is `ref.json` in the gov
#' repo -- this function updates only the local data clone so that
#' `datom_get_conn()` stays consistent after migration. It is called by
#' `datomanager::gov_migrate_data()` after the ref switch, never before.
#'
#' Its push does not publish: when the commits it pushes hold a datom version
#' (a write whose own push failed), it names the table or set, which readers
#' cannot see until `datom_validate(fix = TRUE)`, or a write of it, publishes it.
#'
#' It stops before changing anything while a merge datom did not start is in
#' progress, and when one of datom's own files for a table or set is already
#' staged (a write stopped partway), since the commit would take it.
#'
#' When governance has moved the data, every write stops until `project.yaml`
#' names the same location as `ref.json` and the connection. Reconnecting with
#' [datom_get_conn()] pulls a real move; if `ref.json` changed alone and you
#' expect it, this function approves it once: give it a store for the location
#' `ref.json` names. It replaces the location fields of `storage.data` (bucket
#' or folder, prefix, region and `endpoint`) as a set, keeping any other field.
#'
#' It pulls first, stops when the installed datom is older than the repo's
#' writer floor, and raises the floor to 0.3.0 in its own commit; see
#' "Which datom may write to a repo" in [datom_write()]. It runs only on the
#' project's publish branch; see "Which branch writes to storage" there.
#'
#' @param conn A `datom_conn` object with `role = "developer"` and a local
#'   repo path (`conn$path`).
#' @param new_store A `datom_store_s3` or `datom_store_local` component
#'   (i.e. the data-side component of a `datom_store()` object, not the
#'   full composite).
#' @param message Optional commit message. Defaults to
#'   `"Update data store: {project_name}"`.
#' @return Invisibly, the SHA of the resulting commit.
#' @export
#' @seealso [datom_storage_copy()], [datom_storage_verify()],
#'   [datom_repo_delete()]
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Repoint project.yaml at a relocated data store.
#'   new_store <- datom_store_local(file.path(tmp, "storage-relocated"))
#'   datom_repo_set_data_store(conn, new_store)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_set_data_store <- function(conn, new_store, message = NULL) {
  .datom_check_git2r()

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object.")
  }
  if (conn$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_repo_set_data_store} requires a developer connection.",
      "i" = "Current role: {.val {conn$role}}"
    ))
  }
  if (is.null(conn$path)) {
    cli::cli_abort(
      "{.arg conn} has no local repo {.field path}; cannot update {.file project.yaml}."
    )
  }
  if (!.is_datom_store_component(new_store)) {
    cli::cli_abort(
      "{.arg new_store} must be a {.cls datom_store_s3} or {.cls datom_store_local} object."
    )
  }

  yaml_path <- fs::path(conn$path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort("No {.file .datom/project.yaml} found at {.path {conn$path}}.")
  }

  # Before anything reads or rewrites the file, so either stop changes nothing.
  # Ahead of the read too: with `project.yaml` itself conflicted, the read would
  # fail on the conflict markers with a parser error instead of the merge
  # message.
  .datom_check_before_commit(conn, ".datom/project.yaml")
  # It writes storage, so only from the publish branch (#156). After the merge
  # check above, so a conflicted project.yaml gets the merge message; the floor
  # first, without a pull, so a repo needing a newer datom is told to upgrade;
  # both before the gate below, which pulls.
  .datom_check_writer_floor(conn)
  .datom_check_publish_branch(conn)

  # The writer floor (R3.8): pull, then check, before anything changes. After
  # the checks above, which change nothing, and before the read below, so the
  # file read is the pulled one.
  .datom_writer_floor_gate(conn)

  # --- Read full yaml (read-modify-write: never reconstruct from conn) --------
  # Checked before the merge below, and NOT covered by the connection-time gate:
  # this verb edits, commits and pushes the file, so a shape this build cannot
  # read would get a `storage$data` block merged into it on this build's
  # assumptions -- a format that reparented those keys ends up with a stale block
  # beside the real one -- and then distributed to every collaborator. The gate at
  # connection time ran on the file as it was when the connection opened; a hand
  # edit or a pull since then replaces it, and this is the storage-migration verb,
  # so it is called exactly when somebody is reorganising storage by hand. Same
  # reasoning as `.datom_check_set_write_gates()`, and it applies harder here,
  # because that one only refuses a write while this one publishes one.
  #
  # The read-modify-write is separately what carries an unrecognised
  # `schema_version` forward untouched rather than dropping it -- nothing but
  # `datom_init_repo()` stamps that field, so this verb never raises the declared
  # number.
  cfg <- yaml::read_yaml(yaml_path)
  .datom_check_project_schema(cfg, source = yaml_path, operation = "write")

  # --- Replace storage.data's location fields as a set ----------------------
  # Every location field goes, then the new record goes in (R3.9). Merging the
  # new block over the old one, as utils::modifyList() did, kept a field the new
  # location lacks -- an endpoint after a move off MinIO, a region after a move
  # to a local folder -- so project.yaml went on disagreeing with ref.json and
  # every write stopped. Any other key in storage.data, which a newer datom may
  # have put there, is kept; storage.governance and the rest of the file are
  # untouched.
  old_block <- cfg$storage$data %||% list()
  kept <- old_block[setdiff(names(old_block), .datom_location_fields)]
  cfg$storage$data <- c(.datom_location_record(new_store), kept)

  # The floor rises in this command's own commit (R3.8, decision 19): a repoint
  # is where data moves, and the file is rewritten here anyway. Never lowered.
  cfg <- .datom_floor_raised(cfg)

  # --- Atomic write (tmp + rename) -------------------------------------------
  tmp_path <- fs::path(conn$path, ".datom", "project.yaml.tmp")
  yaml::write_yaml(cfg, tmp_path)
  fs::file_move(tmp_path, yaml_path)

  # --- Commit and push -------------------------------------------------------
  commit_msg <- message %||%
    glue::glue("Update data store: {conn$project_name}")

  sha <- .datom_git_commit(
    conn$path,
    files   = ".datom/project.yaml",
    message = commit_msg
  )

  .datom_push_naming_unpublished(conn)

  cli::cli_alert_success(
    "Updated {.file .datom/project.yaml} data store pointer for {.val {conn$project_name}}."
  )
  invisible(sha)
}


#' Delete the Data GitHub Repository and Local Clone
#'
#' Deletes the data-side GitHub repository via the GitHub REST API and removes
#' the local clone directory. This is the data-side teardown step for a datom
#' project.
#'
#' **Solo projects** (no governance attached): call this together with
#' [datom_storage_delete_prefix()] for a complete teardown.
#'
#' **Governed projects**: use `datomanager::gov_decommission()` instead.
#' That function calls `datom_repo_delete()` internally (with
#' `force_gov_attached = TRUE`). Calling `datom_repo_delete()` directly on
#' a governed project without that flag is refused to prevent accidentally
#' orphaning the governance registration.
#'
#' Steps:
#' 1. Delete the data GitHub repo via the GitHub REST API (requires
#'    `conn$github_pat` with `delete_repo` scope; skipped with a warning
#'    when `conn$github_pat` is NULL or when the remote is not GitHub).
#'    Aborts if `conn$data_repo_url` is not set.
#' 2. Remove the local clone directory (`conn$path`).
#'
#' Each step is warn-and-continue on failure so the other still runs.
#'
#' @param conn A `datom_conn` object (developer role required).
#' @param confirm Character string. Must equal `conn$project_name` exactly.
#'   No interactive prompts -- this must be supplied explicitly.
#' @param force_gov_attached Logical. `FALSE` (default) refuses to run when
#'   governance is attached (`!is.null(conn$gov_root)`). Pass `TRUE` only
#'   when called programmatically from `datomanager::gov_decommission()`.
#' @return Invisible `TRUE` on success.
#' @export
#' @seealso [datom_storage_delete_prefix()], [datom_repo_set_data_store()]
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage. Because the remote is not GitHub,
#' # the API deletion step is skipped and only the local clone is removed.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Solo project teardown (no governance): storage, then repo.
#'   datom_storage_delete_prefix(conn)
#'   datom_repo_delete(conn, confirm = conn$project_name)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_delete <- function(conn, confirm, force_gov_attached = FALSE) {
  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object.")
  }
  if (conn$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_repo_delete} requires a developer connection.",
      "i" = "Current role: {.val {conn$role}}"
    ))
  }

  project_name <- conn$project_name

  if (!identical(confirm, project_name)) {
    cli::cli_abort(c(
      "Confirmation does not match the project name.",
      "i" = "Pass {.code conn$project_name} ({.val {project_name}}) as {.arg confirm}."
    ))
  }

  # Gov-attached guard: refuse unless caller explicitly opts through
  if (!is.null(conn$gov_root) && !isTRUE(force_gov_attached)) {
    cli::cli_abort(c(
      "{.fn datom_repo_delete} refuses to delete a governed project's data repo.",
      "i" = "Use {.fn gov_decommission} from datomanager to tear down a governed project.",
      "i" = "Or pass {.code force_gov_attached = TRUE} if you are calling this from a governed teardown."
    ))
  }

  cli::cli_alert_info("Deleting data repo for {.val {project_name}}...")

  # ---- Step 1. Delete GitHub repo -------------------------------------------
  tryCatch(
    {
      repo_url <- conn$data_repo_url
      if (is.null(repo_url)) {
        cli::cli_abort(c(
          "Cannot delete GitHub repository: {.field data_repo_url} is not set on this conn.",
          "i" = "Rebuild the conn with {.fn datom_get_conn} and retry."
        ))
      }

      if (!grepl("github\\.com", repo_url, ignore.case = TRUE)) {
        cli::cli_alert_info("No GitHub remote found -- skipping repo deletion.")
      } else {
        repo_full <- sub(
          ".*github\\.com[:/]([^/]+/[^/]+?)(\\.git)?$",
          "\\1",
          repo_url,
          perl = TRUE
        )
        pat <- conn$github_pat
        if (is.null(pat) || !nzchar(pat)) {
          cli::cli_alert_warning(
            "No GitHub PAT on conn. Delete {.val {repo_full}} manually."
          )
        } else {
          cli::cli_alert_info("Deleting GitHub repo {.val {repo_full}}...")
          tryCatch(
            {
              .datom_delete_github_repo(
                repo_full, pat,
                api_url = conn$github_api_url %||% "https://api.github.com"
              )
              cli::cli_alert_success("Deleted GitHub repo {.val {repo_full}}.")
            },
            error = function(e) {
              cli::cli_alert_danger("GitHub repo deletion failed: {conditionMessage(e)}")
              cli::cli_alert_info("Delete {.val {repo_full}} manually.")
            }
          )
        }
      }
    },
    error = function(e) {
      cli::cli_alert_danger("GitHub repo deletion step failed: {conditionMessage(e)}")
      cli::cli_alert_info("Continuing with remaining teardown steps...")
    }
  )

  # ---- Step 2. Remove local clone -------------------------------------------
  if (!is.null(conn$path) && fs::dir_exists(conn$path)) {
    cli::cli_alert_info("Removing local clone {.path {conn$path}}...")
    tryCatch(
      {
        fs::dir_delete(conn$path)
        cli::cli_alert_success("Removed local clone.")
      },
      error = function(e) {
        cli::cli_alert_danger("Failed to remove local clone: {conditionMessage(e)}")
      }
    )
  }

  invisible(TRUE)
}


#' Write the Data-Side Governance Attachment Record
#'
#' Writes `governance.json` -- the data-side pointer recording which governance
#' repository a project is attached to. This is the data-repo / data-storage
#' half of attaching governance; the gov-repo registration (writing `ref.json`
#' and `dispatch.json`, committing to the gov repo) is performed separately by
#' the governance layer (`datomanager::gov_attach()`).
#'
#' `governance.json` is the canonical data->gov pointer in the bidirectional
#' governance link: the gov repo's `ref.json` points gov->data, and this file
#' points data->gov, so either repo can find the other. It is written to two
#' locations, mirroring the manifest pattern (git canonical, storage derived):
#' * `.datom/governance.json` in the local data clone (git canonical), committed
#'   and pushed to the data repo.
#' * `{prefix}/datom/.metadata/governance.json` in data storage (derived mirror;
#'   a failed mirror write warns but does not abort -- the git copy is canonical
#'   and readers with gov access resolve location from the gov repo).
#'
#' Routing this write through datom upholds the two-repos invariant: the
#' governance layer never mutates the data repo directly.
#'
#' Its push does not publish: when the commits it pushes hold a datom version
#' (a write whose own push failed), it names the table or set, which readers
#' cannot see until `datom_validate(fix = TRUE)`, or a write of it, publishes it.
#'
#' It stops before changing anything while a merge datom did not start is in
#' progress, and when one of datom's own files for a table or set is already
#' staged (a write stopped partway), since the commit would take it.
#'
#' It pulls first and stops, changing nothing, when the installed datom is older
#' than the repo's writer floor. It never raises the floor; see
#' "Which datom may write to a repo" in [datom_write()]. It runs only on the
#' project's publish branch; see "Which branch writes to storage" there.
#'
#' @param conn A `datom_conn` object with `role = "developer"` and a local
#'   data clone (`conn$path`).
#' @param gov_repo_url HTTPS clone URL of the governance git repository to
#'   record.
#' @param gov_store A `datom_store_s3` or `datom_store_local` component for the
#'   governance storage. Only its location fields are persisted; credentials
#'   are discarded.
#' @param message Optional commit message. Defaults to
#'   `"Attach governance: {project_name}"`.
#' @return Invisibly, the SHA of the resulting data-repo commit.
#' @export
#' @seealso [datom_repo_delete()], [datom_repo_set_data_store()]
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Data-side half of governance attachment. The gov-repo registration
#'   # is performed separately by the companion datomanager package.
#'   datom_repo_attach_governance(
#'     conn,
#'     gov_repo_url = "https://github.com/example/acme-gov",
#'     gov_store    = datom_store_local(file.path(tmp, "gov-storage"))
#'   )
#'   gov_json <- jsonlite::read_json(
#'     file.path(tmp, "repo", ".datom", "governance.json")
#'   )
#'   print(gov_json$gov_repo_url)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_attach_governance <- function(conn, gov_repo_url, gov_store,
                                         message = NULL) {
  .datom_check_git2r()

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object.")
  }
  if (conn$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_repo_attach_governance} requires a developer connection.",
      "i" = "Current role: {.val {conn$role}}"
    ))
  }
  if (is.null(conn$path)) {
    cli::cli_abort(
      "{.arg conn} has no local repo {.field path}; cannot write governance.json."
    )
  }
  if (!is.character(gov_repo_url) || length(gov_repo_url) != 1L ||
      !nzchar(gov_repo_url)) {
    cli::cli_abort("{.arg gov_repo_url} must be a non-empty character string.")
  }
  if (!.is_datom_store_component(gov_store)) {
    cli::cli_abort(
      "{.arg gov_store} must be a {.cls datom_store_s3} or {.cls datom_store_local} object."
    )
  }

  yaml_path <- fs::path(conn$path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort("No {.file .datom/project.yaml} found at {.path {conn$path}}.")
  }

  project_name <- conn$project_name

  # Before governance.json is written, so either stop changes nothing.
  .datom_check_before_commit(conn, ".datom/governance.json")
  # It uploads governance.json to storage, so only from the publish branch
  # (#156). After the merge check above; the floor first, without a pull; both
  # before the gate below, which pulls.
  .datom_check_writer_floor(conn)
  .datom_check_publish_branch(conn)

  # The writer floor (R3.8): pull, then check, before anything changes. This
  # command never raises the floor: it writes no data (decision 19).
  .datom_writer_floor_gate(conn)

  # --- Build + write governance.json (git canonical) -------------------------
  gov_json <- .datom_create_governance_json(
    gov_repo_url = gov_repo_url,
    gov_store    = gov_store
  )
  .datom_write_governance_json_local(conn$path, gov_json)

  # --- Commit + push the data repo -------------------------------------------
  commit_msg <- message %||% glue::glue("Attach governance: {project_name}")
  sha <- .datom_git_commit(
    conn$path,
    files   = ".datom/governance.json",
    message = commit_msg
  )
  .datom_push_naming_unpublished(conn)

  # --- Mirror to data storage (warn-and-continue on failure) -----------------
  tryCatch(
    .datom_storage_write_governance_json(conn, gov_json),
    error = function(e) {
      .datom_pass_credentials(e)
      cli::cli_warn(c(
        "governance.json storage upload failed.",
        "x" = conditionMessage(e),
        "i" = "Local copy is intact. Readers with gov access resolve location from gov."
      ))
    }
  )

  cli::cli_alert_success(
    "Wrote data-side governance record for {.val {project_name}}."
  )
  invisible(sha)
}


# --- The sanctioned git-mutation surface --------------------------------------
#
# datom_repo_commit() and datom_repo_push() exist so a package built on datom
# (such as a product layer) can commit its own content -- code, environment,
# framework state -- into the data repo without importing git2r. Every git
# mutation of the data repo goes through datom; these two are the human-moment
# half of that, and `.datom_git_commit()` / `.datom_git_push()` remain the
# machine-moment half.
#
# The distinction between the two halves is the whole point and is not cosmetic.
# A machine moment (inside datom_write() / datom_write_set()) stages an explicit
# file list and never add-all, because it fires at a time datom chose and the
# tree may hold a human's work in progress. A human moment is the opposite: the
# caller asked for it, so `paths = NULL` means what `git add .` means -- except
# that a commit taking datom's own uncommitted files stops instead
# (`.datom_check_before_commit()`).


#' Connection Requirements Shared by the Two Git-Mutation Verbs
#'
#' Both verbs need the same three things and nothing else: a real connection, a
#' developer role, and a local clone to operate on.
#'
#' @param conn A `datom_conn` object.
#' @param verb Name of the calling verb, for the message.
#' @return Invisible `TRUE`.
#' @keywords internal
.datom_check_git_verb_conn <- function(conn, verb) {
  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object.")
  }
  if (conn$role != "developer") {
    cli::cli_abort(c(
      "{.fn {verb}} requires a developer connection.",
      "i" = "Current role: {.val {conn$role}}"
    ))
  }
  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "{.arg conn} has no local repo {.field path}.",
      "i" = "{.fn {verb}} operates on a clone; use {.fn datom_get_conn} with one."
    ))
  }

  invisible(TRUE)
}


#' Refuse a Repo With No Remote, Before git2r Does It Unhelpfully
#'
#' `.datom_git_push()` reads `git2r::remotes(repo)[[1L]]`, which subscripts an
#' empty list on a repo with no remote and fails with R's own out-of-bounds
#' error -- a message naming nothing the caller can act on. A data repo is
#' required to have a remote, so this is an edge rather than a scenario, but
#' `datom_repo_push()` is the first thing somebody points at a half-configured
#' repo.
#'
#' Deliberately **not** inside `.datom_git_push()`: putting it there would change
#' what four existing callers do on a repo they have never met in that state.
#' Both new verbs call it, so there is no second copy.
#'
#' @param path Repository path.
#' @param verb Name of the calling verb, for the message.
#' @return The remote name.
#' @keywords internal
.datom_check_git_remote <- function(path, verb) {
  repo <- tryCatch(
    git2r::repository(path),
    error = function(e) {
      cli::cli_abort("Not a git repository: {.path {path}}")
    }
  )

  remotes <- git2r::remotes(repo)
  if (length(remotes) == 0L) {
    cli::cli_abort(
      c(
        "{.fn {verb}} needs a git remote, and {.path {path}} has none.",
        "i" = "Add one with {.code git remote add origin <url>} and push once by hand.",
        "i" = "A datom data repo is expected to have a remote -- see {.fn datom_init_repo}."
      ),
      class = "datom_no_git_remote"
    )
  }

  remotes[[1L]]
}


#' Commit Content in the Data Repo
#'
#' Commits changes in the data repo clone and, by default, pushes them. This is
#' datom's **sanctioned git-mutation surface** for downstream packages: a build
#' or deployment package commits its own content -- code, `renv.lock`, framework
#' state -- through this verb rather than importing `git2r` and writing to the
#' data repo behind datom's back.
#'
#' **`paths = NULL` means what `git add .` means.** It stages tracked
#' modifications, deletions and untracked files, minus anything `.gitignore`
#' excludes. That is the correct semantic for a human-invoked moment, and it is
#' deliberately the opposite of what datom's own writes do: a commit created
#' inside [datom_write()] stages an explicit file list, because it fires at a
#' moment datom chose and must never sweep up work in progress.
#'
#' **It never commits a datom write that stopped before its own commit.** Such a
#' write leaves datom's files for its table or set (`metadata.json`,
#' `version_history.json`, `set.json`, and its row in `.datom/manifest.json`)
#' changed but uncommitted. When the commit would take any of them -- with
#' `paths = NULL`, a path naming one or a folder holding one, or one already
#' staged with `git add` -- it stops before staging anything, naming the table or
#' set: re-run that write to finish it, or run `datom_validate(fix = TRUE)` to
#' discard the changes. A commit of other paths goes ahead. A plain `git commit`
#' from a terminal has no such check, so commit your own files with this verb.
#'
#' **It pushes, and does not publish.** When the commits it pushes hold a datom
#' version (a write whose own push failed), it names the table or set, which
#' readers cannot see until `datom_validate(fix = TRUE)`, or a write of it,
#' publishes it.
#'
#' **Commit is idempotent, push is convergent, and neither implies the other.**
#' A clean tree produces no commit and is not an error, so "commit everything"
#' can be called twice. With `push = TRUE` the push still runs when the branch is
#' ahead of the remote, even though no commit was created -- otherwise one failed
#' push would leave the remote behind forever, since every later call finds a
#' clean tree and returns early.
#'
#' From datom 0.3.0 it pulls before committing, so local changes that clash with
#' incoming commits stop it before the commit, where before they came up at the
#' push. Then it stops, changing nothing, when the installed datom is older than
#' the repo's writer floor. With `push = FALSE` it checks the clone as it is,
#' without pulling. It never raises the floor; see "Which datom may write to a
#' repo" in [datom_write()].
#'
#' @param conn A `datom_conn` object with `role = "developer"` and a local repo
#'   path (`conn$path`).
#' @param message Commit message. Required, and used only when a commit is
#'   actually created.
#' @param paths `NULL` (default) to stage everything `git add .` would stage, or
#'   a character vector of repo-relative paths to stage exactly those. Explicit
#'   paths must exist: to record a deletion, use `paths = NULL`.
#' @param push Push after committing (default `TRUE`), through the same path
#'   datom's own writes use -- so it inherits pull-before-push and upstream
#'   tracking. `push = FALSE` commits only; [datom_repo_push()] is the other half
#'   of that split.
#' @return Invisibly, the commit SHA; `invisible(NULL)` when no commit was
#'   created (whether or not a push happened).
#' @export
#' @seealso [datom_repo_push()], [datom_validate()]
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Content datom does not own, committed through datom.
#'   dir.create(file.path(tmp, "repo", "R"))
#'   writeLines("build <- function() NULL", file.path(tmp, "repo", "R", "build.R"))
#'   datom_repo_commit(conn, "Add build script")
#'
#'   # Idempotent: a clean tree is a no-op, not an error.
#'   datom_repo_commit(conn, "Nothing to do")
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_commit <- function(conn, message, paths = NULL, push = TRUE) {
  .datom_check_git2r()
  .datom_check_git_verb_conn(conn, "datom_repo_commit")

  if (!is.character(message) || length(message) != 1L || !nzchar(message)) {
    cli::cli_abort("{.arg message} must be a non-empty character string.")
  }
  if (!is.null(paths) &&
      (!is.character(paths) || length(paths) == 0L || any(!nzchar(paths)))) {
    cli::cli_abort(c(
      "{.arg paths} must be a non-empty character vector of repo-relative paths, or NULL.",
      "i" = "{.code paths = NULL} stages everything {.code git add .} would stage."
    ))
  }
  if (!is.logical(push) || length(push) != 1L || is.na(push)) {
    cli::cli_abort("{.arg push} must be {.code TRUE} or {.code FALSE}.")
  }

  # Only when a push is actually going to be attempted: a repo with no remote
  # can still legitimately be committed to locally.
  if (isTRUE(push)) .datom_check_git_remote(conn$path, "datom_repo_commit")

  # The on-a-branch guard, asserted rather than inherited. It lives inside
  # `.datom_git_branch()` and is reached only from `.datom_git_push()`, so with
  # `push = FALSE` nothing would check it.
  #
  # Do NOT delete this as duplication of the push's own check: a detached HEAD
  # while up to date is the ordinary shape of the mistake, and nothing else on
  # this path looks at the branch before the commit. The guard earns its line at
  # a low rate because a commit onto a detached HEAD succeeds, prints a SHA, and
  # becomes unreachable the moment you switch branches -- and with
  # `push = FALSE` there is no later push failure to reveal it.
  branch_name <- .datom_git_branch(conn$path)

  # Before anything is staged, so either stop changes nothing.
  .datom_check_before_commit(conn, paths)

  # The writer floor (R3.8), before anything is staged. With `push = FALSE` the
  # clone is checked as it is, without a pull: a local commit should not need
  # the network, and its later push goes through datom_repo_push(), which pulls
  # and checks. This command never raises the floor (decision 19).
  .datom_writer_floor_gate(conn, pull = isTRUE(push))

  # Nothing-to-do is detected here rather than read off the helper's return
  # value. `.datom_git_commit()` returns HEAD's SHA when nothing ends up staged
  # (tests/testthat/test-utils-git.R "returns HEAD SHA when files are
  # unchanged"), which is a success value, so a wrapper that returned what it was
  # given could never report the no-op.
  repo <- git2r::repository(conn$path)
  head_before <- as.character(git2r::revparse_single(repo, "HEAD")$sha)

  # `files = "."` delegates the add-all to the same helper every other commit
  # site uses: "." passes its file-existence guard, and `git2r::add()` with
  # default flags respects `.gitignore` and stages deletions.
  #
  # `staged_deletions = TRUE` is the wrong spelling and the tempting one. It
  # exists to skip the existence check, and it sets `git2r::add(force = TRUE)`,
  # which stages gitignored files -- so it would quietly break the "minus
  # gitignored files" half of this contract. It is also unnecessary: default
  # flags already stage deletions.
  sha <- .datom_git_commit(
    conn$path,
    files   = paths %||% ".",
    message = message
  )
  created <- !identical(sha, head_before)

  if (created) {
    cli::cli_alert_success(
      "Committed {.val {substr(sha, 1L, 7L)}} on {.val {branch_name}}: {message}"
    )
  } else {
    cli::cli_alert_info("Nothing to commit -- no staged changes.")
  }

  if (isTRUE(push)) {
    # A commit just created is by definition one the remote lacks, so the ahead
    # count is only consulted on the no-op path -- which is the path that would
    # otherwise leave a previously failed push unrepaired forever.
    ahead <- if (created) NA_integer_ else .datom_git_ahead(conn$path)

    if (created || is.na(ahead) || ahead > 0L) {
      .datom_push_naming_unpublished(conn)
    } else {
      cli::cli_alert_info(
        "Remote already has every commit on {.val {branch_name}}."
      )
    }
  }

  if (created) invisible(sha) else invisible(NULL)
}


#' Push the Data Repo to Its Remote
#'
#' Pushes the current branch of the data repo clone, through the same path
#' datom's own writes use -- so it inherits pull-before-push, upstream tracking,
#' and the on-a-branch guard.
#'
#' **Convergent, not imperative.** Nothing to push is an informational no-op
#' rather than an error, so calling it twice is safe and "make sure the remote
#' has everything" is a legal standalone operation.
#'
#' This is the other half of [datom_repo_commit()]`(push = FALSE)`. Without it,
#' "push what I already committed" would only be expressible as *another commit
#' attempt* -- and since `paths = NULL` is add-all, a caller who merely wanted to
#' push would risk committing whatever work in progress the tree happened to
#' hold.
#'
#' **It pushes, and does not publish.** When the commits it pushes hold a datom
#' version (a write whose own push failed), it names the table or set, which
#' readers cannot see until `datom_validate(fix = TRUE)`, or a write of it,
#' publishes it. A write of any other table or set stops until then.
#'
#' It pulls first and stops, changing nothing, when the installed datom is older
#' than the repo's writer floor. It never raises the floor; see
#' "Which datom may write to a repo" in [datom_write()].
#'
#' @param conn A `datom_conn` object with `role = "developer"` and a local repo
#'   path (`conn$path`).
#' @return Invisibly `TRUE`.
#' @export
#' @seealso [datom_repo_commit()], [datom_pull()]
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Commit now, push later.
#'   writeLines("notes", file.path(tmp, "repo", "NOTES.md"))
#'   datom_repo_commit(conn, "Add notes", push = FALSE)
#'   datom_repo_push(conn)
#'
#'   # Convergent: a second call has nothing to do and says so.
#'   datom_repo_push(conn)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_push <- function(conn) {
  .datom_check_git2r()
  .datom_check_git_verb_conn(conn, "datom_repo_push")
  .datom_check_git_remote(conn$path, "datom_repo_push")

  # The writer floor (R3.8): pull, then check, before anything is pushed. This
  # command makes no commit, so it cannot raise the floor (decision 19).
  .datom_writer_floor_gate(conn)

  ahead <- .datom_git_ahead(conn$path)

  # The on-a-branch guard is INHERITED here, unlike in `datom_repo_commit()`
  # where it is asserted up front. The asymmetry is deliberate and was checked by
  # breaking it rather than reasoned about: an explicit assert here reddened
  # nothing, because the early return below cannot be reached on a detached HEAD.
  # `.datom_git_ahead()` needs an upstream tracking ref, a detached HEAD has none,
  # so the count is NA, so this verb always goes on to `.datom_git_push()` --
  # which carries the guard. The commit verb has no such backstop when
  # `push = FALSE`, which is why the assert lives there and not here.
  if (!is.na(ahead) && ahead == 0L) {
    # Safe by the same property: an upstream ref exists, so HEAD is a branch.
    branch_name <- .datom_git_branch(conn$path)
    cli::cli_alert_info(
      "Nothing to push -- {.val {branch_name}} matches the remote."
    )
    return(invisible(TRUE))
  }

  .datom_push_naming_unpublished(conn)

  # Deliberately no commit count in the message: the push pulls first, so a merge
  # can add a commit between the count above and what actually went out, and a
  # number that is wrong once in a while is worse than no number.
  # Read after the push rather than before: cli refuses a `{}` expression that
  # starts with a dot, and a local binding is clearer than working around that.
  branch_name <- .datom_git_branch(conn$path)
  cli::cli_alert_success("Pushed {.val {branch_name}} to the data remote.")

  invisible(TRUE)
}

#' Create a New datom Project
#'
#' Run once to start a new [project][datom-package]. It creates the project
#' folder (including an `input_files/` folder for files you want to bring in),
#' sets up git, pushes a first commit to the project's git repo -- creating it
#' if `create_repo = TRUE` -- and records the new, empty project in storage.
#' The store must be a writer store: one with a repo address or a GitHub token
#' (see [datom_store()]). To join a project that already exists, use
#' [datom_clone()] instead.
#'
#' The git repo can be on GitHub (an `https://` address and a token) or in a
#' folder (a local or network path, no token). A folder address must hold an
#' empty bare git repo, or be a new or empty folder with `create_repo = TRUE`;
#' anything else stops before a single file is written. Its parent folder must
#' already exist.
#'
#' Initializes the **data repository only**. The project is left as a solo
#' project: `project.yaml` is the location authority, no `governance.json` /
#' `dispatch.json` / `ref.json` is written, and `project.yaml` omits the
#' `storage.governance` and `repos.governance` blocks. A governance store
#' component on `store`, if present, is ignored here. Governance is attached
#' later via the governance layer (`gov_attach()`).
#'
#' @section If it stops partway:
#' If `datom_init_repo()` stops before its first push, for example at the commit
#' or on a dropped connection at the push, it removes what it created, and the
#' same call run again starts afresh. If it stops after the push, while
#' connecting to storage or recording the project there, the git repo is kept
#' and the message says how to finish: connect with
#' `conn <- datom_get_conn(path, store)`, using the same store, then run
#' `datom_validate(conn, fix = TRUE)`. Running `datom_init_repo()` again in a
#' folder that already holds a project refuses before touching the git repo or
#' storage, and names both that repair and, labelled as abandoning the project,
#' how to start over.
#'
#' The new repo accepts writes only from datom 0.3.0 or later (its
#' `min_writer_version`); see "Which datom may write to a repo" in
#' [datom_write()].
#'
#' @param path Path to the project folder. Defaults to current directory.
#' @param project_name Project name, used for S3 namespace and git repo.
#' @param store A `datom_store` object (from `datom_store()`). Must have role
#'   `"developer"`: a `data_repo_url`, or a `github_pat` to create a GitHub
#'   repo.
#' @param create_repo If `TRUE`, create the repo. With a folder
#'   `data_repo_url`, creates an empty bare git repo there (reusing one that is
#'   already empty). With no `data_repo_url`, creates a GitHub repo via the API,
#'   using the store's token. Refused with an `https://` `data_repo_url`.
#' @param repo_name GitHub repo name when `create_repo = TRUE`. Defaults to
#'   `project_name`. Useful when the project name (e.g., `"STUDY_001"`) isn't
#'   a good GitHub repo name. Refused with a folder address, whose path
#'   already names the repo.
#' @param max_file_size_gb Maximum file size limit in GB. Default 1000 (1TB).
#' @param git_ignore Character vector of patterns to add to .gitignore.
#' @param mode Project mode, or `NULL` (the default) for an ordinary data repo
#'   that onboards source files. The only other accepted value is `"product"`,
#'   which declares a repo that **builds** its artifacts instead: it holds one
#'   set, writes derived tables, and refuses the file-import path. Absent is not
#'   a missing value here -- it *is* "ordinary data repo", which is why nothing
#'   is written to `project.yaml` unless you ask for a product.
#' @param set Name of the set a `mode = "product"` repo owns. Required with
#'   `mode = "product"` and refused without it: one repo holds one set, and a
#'   product repo that names none passes the mode check and then fails every set
#'   write, which is a repo that looks initialised and is not.
#' @param publish_branch The project's publish branch: the one git branch whose
#'   work is written to storage. Default `"main"`; any valid git branch name is
#'   accepted, and git's own default-branch setting is not consulted. Recorded
#'   as `publish_branch` in `.datom/project.yaml`. Init creates the project's
#'   git repo on this branch, and a folder repo too: one it creates is made on
#'   it, and an existing empty one is pointed at it, so a later [datom_clone()]
#'   checks it out. An invalid name stops before anything is created.
#' @param .force If `TRUE`, skip the storage namespace safety check. Use only for
#'   intentional takeover of an existing namespace. Default `FALSE`. Two cases it
#'   does not cover, both refusals that stand:
#'   * a namespace that cannot be **reached**, because the manifest upload later in
#'     this function needs the same storage, so skipping the check buys nothing;
#'   * a `mode = "product"` repo, whose namespace check has no override at all --
#'     passing `.force` there is an error rather than a no-op, since a dropped
#'     override leaves you believing you took a namespace over when you did not.
#'
#' @return Invisible TRUE on success.
#' @export
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'
#'   datom_init_repo(
#'     path = file.path(tmp, "repo"),
#'     project_name = "example_project",
#'     store = store
#'   )
#'   print(list.files(file.path(tmp, "repo"), all.files = TRUE, no.. = TRUE))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_init_repo <- function(path = ".",
                           project_name,
                           store,
                           create_repo = FALSE,
                           repo_name = project_name,
                           max_file_size_gb = 1000,
                           mode = NULL,
                           set = NULL,
                           publish_branch = "main",
                           git_ignore = c(
                             ".Rprofile", ".Renviron", ".Rhistory",
                             ".Rapp.history", ".Rproj.user/",
                             ".DS_Store", "*.csv", "*.tsv",
                             "*.rds", "*.txt", "*.parquet",
                             "*.sas7bdat", ".RData", ".RDataTmp",
                             "*.html", "*.png", "*.pdf",
                             ".vscode/", "rsconnect/"
                           ),
                           .force = FALSE) {
  .datom_check_git2r()

  # --- Input validation -------------------------------------------------------
  .datom_validate_name(project_name)

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (store$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_init_repo} requires a developer store.",
      "i" = "Give {.fn datom_store} a {.arg data_repo_url}: a folder needs no token, an {.code https://} address needs {.arg github_pat}.",
      "i" = "Or give it only {.arg github_pat} and set {.code create_repo = TRUE} to create a GitHub repo."
    ))
  }

  if (!is.numeric(max_file_size_gb) || length(max_file_size_gb) != 1L ||
      is.na(max_file_size_gb) || max_file_size_gb <= 0) {
    cli::cli_abort("{.arg max_file_size_gb} must be a positive number.")
  }

  # --- Project mode ------------------------------------------------------------
  # Validated together, because each is meaningless without the other: a product
  # repo naming no set passes the set-write mode check and then fails its name
  # check on every write, and a set name with no mode is a declaration nothing
  # reads. Both fail here, at the call that could have got it right, rather than
  # at a write days later.
  if (!is.null(mode)) {
    if (!.datom_is_text_scalar(mode) || !identical(mode, "product")) {
      cli::cli_abort(c(
        "{.arg mode} must be {.val product}, or {.code NULL} for an ordinary \\
         data repo.",
        "x" = "Got: {.val {mode}}",
        "i" = "A product repo builds its artifacts and holds one set; an \\
               ordinary repo onboards source files."
      ))
    }
    if (!.datom_is_text_scalar(set)) {
      cli::cli_abort(c(
        "A {.val product} repo must name the set it owns.",
        "i" = "Pass {.arg set} as well: one repo holds one set, and the \\
               declaration is what says which.",
        "i" = "Without it, {.fn datom_write_set} refuses every write into this \\
               repo."
      ))
    }
    # The same validator the set-write gate runs, so the two cannot disagree
    # about what a legal name is.
    .datom_validate_name(set)

    # Refused rather than ignored. A product repo's namespace check has no
    # opt-out, so honouring this flag is impossible and dropping it silently
    # leaves the caller believing they overrode something -- they asked for a
    # takeover, did not get one, and were never told. Same rule as refusing a
    # version or labels supplied beside a member record that already carries
    # them: ignoring an argument reports success for an action nobody requested.
    if (isTRUE(.force)) {
      cli::cli_abort(c(
        "{.code .force = TRUE} does not apply to a {.val product} repo.",
        "x" = "Its namespace check has no override, so nothing would be forced.",
        "i" = "A whole namespace is what teardown and prefix-delete operate on, \\
               so a product sharing one with the study it was built from means \\
               deleting the product can delete the raw data.",
        "i" = "Drop {.arg .force}, and give this repo its own {.arg prefix} or \\
               location."
      ))
    }
  } else if (!is.null(set)) {
    cli::cli_abort(c(
      "{.arg set} was given without {.code mode = \"product\"}.",
      "i" = "Only a product repo owns a set. Pass both, or neither.",
      "i" = "A set name alone declares nothing: no code reads it."
    ))
  }

  # --- A folder already initialised --------------------------------------------
  # Before anything touches the remote or storage, so every re-run in such a
  # folder meets this one refusal, whatever the remote: later, a folder remote
  # refuses as "already has content" and `create_repo = TRUE` would first create
  # a GitHub repo and leave it empty. The refusal cannot tell whether an earlier
  # run stopped after its push, so it gives both ways out.
  path <- fs::path_abs(path)
  .datom_check_init_folder_free(path)
  # The publish branch's name, before the remote or anything else is touched:
  # `git2r::init(branch =)` checks nothing, and would make a repo whose HEAD
  # names a branch git can never create.
  .datom_check_branch_name(publish_branch, "publish_branch")

  # --- Resolve data_repo_url -------------------------------------------------
  remote_url <- store$data_repo_url
  is_folder_remote <- !is.null(remote_url) &&
    .datom_git_address_kind(remote_url) == "folder"

  # A folder address is checked in full here, before the namespace check and
  # before any local file, so a refusal leaves nothing behind. The bare repo
  # itself is created only just before the first push (see below).
  folder_remote <- NULL
  if (is_folder_remote) {
    if (!missing(repo_name)) {
      cli::cli_abort(c(
        "{.arg repo_name} does not apply to a folder address.",
        "i" = "The folder path {.path {remote_url}} already names the repo."
      ))
    }
    folder_remote <- .datom_init_folder_remote(remote_url, create = isTRUE(create_repo))
    remote_url <- folder_remote$url
  }

  if (isTRUE(create_repo) && !is.null(remote_url) && !is_folder_remote) {
    cli::cli_abort(c(
      "{.arg create_repo} and a web {.arg data_repo_url} are mutually exclusive.",
      "i" = "Either set {.code create_repo = TRUE} to create a GitHub repo, or provide {.arg data_repo_url} on the store, not both.",
      "i" = "With a folder address, {.code create_repo = TRUE} creates a bare git repo there."
    ))
  }

  if (isTRUE(create_repo) && !is_folder_remote) {
    remote_url <- .datom_create_github_repo(
      repo_name = repo_name,
      pat = store$github_pat,
      org = store$github_org,
      api_url = store$github_api_url
    )
  }

  if (is.null(remote_url)) {
    cli::cli_abort(c(
      "No remote URL available.",
      "i" = "Either provide {.arg data_repo_url} on the store or set {.code create_repo = TRUE}."
    ))
  }

  # State flags + safe-delete helper used by the data-file rollback on.exit
  # below. datom_init_repo initializes the data repo only -- no gov clone is
  # created or touched here (governance attaches later via the governance layer).
  .git_pushed <- FALSE
  .init_success <- FALSE
  .bare_created <- FALSE
  .bare_dir_created <- FALSE
  .safe_delete <- function(p, is_dir = TRUE) {
    tryCatch(
      if (is_dir) fs::dir_delete(p) else fs::file_delete(p),
      error = function(e) NULL
    )
  }

  # --- S3 namespace safety check for data store ------------------------------
  # Use data component for storage operations (where manifest lives)
  data_backend <- .datom_store_backend(store$data)
  data_root <- .datom_store_root(store$data)
  data_prefix <- store$data$prefix
  data_region <- .datom_store_region(store$data)

  # A product repo is checked on EVERY backend and cannot opt out, which is two
  # widenings of the same condition rather than one:
  #
  #   * the backend test -- the check reaches storage through the dispatch layer
  #     and works unchanged on a local store, so restricting it to s3 left local
  #     product repos with no check at all, which is the backend most product
  #     fixtures use.
  #   * `.force` -- the documented takeover override. For a product repo the
  #     override is what the guard exists to stop: teardown and prefix-delete
  #     operate on a whole namespace, so a product sharing a prefix with its
  #     source study means deleting the product can delete the raw data. An
  #     ordinary repo keeps the override, because the blast radius argument is
  #     about a product sitting on top of data it did not produce.
  #
  # Deliberately NOT widened for ordinary repos: they keep both the s3-only scope
  # and the override exactly as they had them. The local gap for an ordinary repo
  # is recorded rather than closed here -- closing it is a behaviour change for
  # every local repo, which is its own decision and not this task's.
  is_product_init <- identical(mode %||% "", "product")
  check_namespace <- if (is_product_init) TRUE else {
    data_backend == "s3" && !isTRUE(.force)
  }

  if (check_namespace) {
    # One builder for both backends, rather than an S3 client spelled out here:
    # the check reaches storage through the dispatch layer, so a local store needs
    # a conn with no client at all, and this is the function that already knows
    # which shape to make. It is the same one init uses for the real data conn.
    #
    # Only the CONSTRUCTION is tolerated, and only because it can fail before any
    # storage call is attempted -- a malformed credential shape, say. An
    # unreachable store is a refusal, not a warning: see
    # .datom_check_namespace_free(). That never yielded a working offline init
    # anyway, because the manifest upload below needs the same storage.
    #
    # The check itself runs OUTSIDE any handler, deliberately. This used to wrap
    # the whole sequence and re-raise the refusal by matching its message text,
    # which meant rewording that message would have silently turned a refusal into
    # a warning, and any other abort raised inside the check was swallowed with
    # nothing failing to say so.
    check_conn <- tryCatch(
      .datom_build_init_conn(
        project_name, store$data, path = NULL, role = "reader"
      ),
      error = function(e) {
        cli::cli_alert_warning(
          "Could not build a connection to check the namespace: {conditionMessage(e)}"
        )
        NULL
      }
    )

    # The override bullet in that refusal is the caller's policy to declare, not
    # the checker's to assume: a product repo has no opt-out, so advising one
    # would send exactly those users to a flag that changes nothing.
    if (!is.null(check_conn)) {
      .datom_check_namespace_free(check_conn, overridable = !is_product_init)
    }
  }

  # --- Create directory structure ---------------------------------------------
  datom_dir   <- fs::path(path, ".datom")
  input_dir  <- fs::path(path, "input_files")
  gitignore  <- fs::path(path, ".gitignore")
  readme_file <- fs::path(path, "README.md")
  git_dir    <- fs::path(path, ".git")

  path_existed   <- fs::dir_exists(path)
  datom_existed   <- fs::dir_exists(datom_dir)
  input_existed  <- fs::dir_exists(input_dir)
  gi_existed     <- fs::file_exists(gitignore)
  readme_existed <- fs::file_exists(readme_file)
  git_existed    <- fs::dir_exists(git_dir)

  on.exit({
    if (!.init_success && !.git_pushed) {
      if (!datom_existed  && fs::dir_exists(datom_dir))   .safe_delete(datom_dir)
      if (!input_existed && fs::dir_exists(input_dir))   .safe_delete(input_dir)
      if (!gi_existed    && fs::file_exists(gitignore))  .safe_delete(gitignore, is_dir = FALSE)
      if (!readme_existed && fs::file_exists(readme_file)) .safe_delete(readme_file, is_dir = FALSE)
      if (!git_existed   && fs::dir_exists(git_dir))     .safe_delete(git_dir)
      if (!path_existed && fs::dir_exists(path) &&
          length(fs::dir_ls(path, all = TRUE)) == 0L) {
        .safe_delete(path)
      }
      # Undo the bare repo this call created, unless someone else has pushed
      # to it meanwhile (see .datom_undo_folder_remote()).
      if (.bare_dir_created || .bare_created) {
        tryCatch(.datom_undo_folder_remote(folder_remote), error = function(e) NULL)
      }
    }
  }, add = TRUE)

  fs::dir_create(datom_dir)
  fs::dir_create(input_dir)

  # --- Create project.yaml (two-component structure) --------------------------
  # When governance is absent (gov-on-demand: not yet attached), omit
  # storage.governance and repos.governance entirely. The resolver and
  # downstream readers detect a no-gov project by is.null(cfg$storage$governance).
  has_gov <- !is.null(store$governance)

  # The one builder of a location record (R3.9), so project.yaml, ref.json and
  # the store compare equal for the same store.
  storage_block <- list()
  storage_block$data <- .datom_location_record(store$data)
  storage_block$max_file_size_gb <- max_file_size_gb

  repos_block <- list(data = list(remote_url = remote_url))

  project_config <- list(
    project_name = project_name,
    project_description = "",
    created_at = format(Sys.Date(), "%Y-%m-%d"),
    datom_version = as.character(utils::packageVersion("datom")),
    # The config's own format, not the repo-wide schema version: this file is
    # hand-edited after init, so its shape moves on its own clock. Stamped from
    # the moment the repo is created, so a repo that later raises
    # `min_writer_version` or declares `mode: product` has already said which
    # shape those fields are in. `datom_version` beside it is provenance and is
    # never gated on -- it moves on every harmless upgrade.
    schema_version = .datom_project_schema,
    # The writer floor from the first commit (R3.8): every repo this release
    # makes refuses writers older than .datom_min_writer_version.
    min_writer_version = .datom_min_writer_version,
    # The one branch whose work is written to storage. Never inferred later:
    # a repo without it is refused for writes, not read as "main".
    publish_branch = publish_branch,
    storage = storage_block,
    repos = repos_block,
    sync = list(
      continue_on_error = TRUE,
      parallel_uploads = 4L
    ),
    renv = FALSE
  )

  # Added here rather than as `mode = mode` inside the list() above, and the
  # difference is real: in a list() CONSTRUCTOR a NULL is a present element, which
  # yaml writes as `mode: ~` -- a declared empty value rather than an absent key.
  # Assignment is the opposite; `$<-` with NULL removes. So the `if` is not what
  # protects this (assignment alone would do), the PLACEMENT is, and the tests are
  # what would catch either spelling drifting back into the constructor. Probed:
  # moving these two into the list() above reddens two tests, while dropping the
  # `if` from this form reddens none.
  #
  # Absent already MEANS "ordinary data repo" to everything that reads this file,
  # so there is no `mode: standard` line to write for that state -- nothing would
  # consult it. The cost is that the key-set tripwire only sees keys written on
  # every init, which is why it has a second case that inits a product repo.
  if (!is.null(mode)) {
    project_config$mode <- mode
    project_config$set <- set
  }

  yaml::write_yaml(project_config, fs::path(path, ".datom", "project.yaml"))

  # --- Create manifest.json (data repo only) ----------------------------------
  # Built from the shared skeleton so the schema version is declared in one
  # place rather than spelled out again here: a repo declares its format from
  # the moment it is created, before it holds a single artifact.
  manifest <- .datom_manifest_skeleton(project_name)
  manifest$updated_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ")
  manifest$summary <- list(
    total_tables = 0L,
    total_size_bytes = 0L,
    total_versions = 0L,
    total_sets = 0L
  )

  jsonlite::write_json(manifest, fs::path(path, ".datom", "manifest.json"),
                       auto_unbox = TRUE, pretty = TRUE)

  # --- Create .gitignore ------------------------------------------------------
  # Always include input_files/ to keep data out of git
  ignore_lines <- unique(c(git_ignore, "input_files/"))
  writeLines(ignore_lines, fs::path(path, ".gitignore"))

  # --- Generate README.md -----------------------------------------------------
  readme_content <- .datom_render_readme(
    project_name = project_name,
    backend      = data_backend,
    root         = data_root,
    prefix       = data_prefix,
    region       = data_region,
    remote_url   = remote_url,
    gov          = store$governance,
    data         = store$data
  )

  writeLines(readme_content, fs::path(path, "README.md"))

  # --- Git init, remote, commit, push -----------------------------------------
  # On the publish branch, whatever git's own default-branch setting says.
  repo <- git2r::init(path, branch = publish_branch)

  # The repo's own git config datom needs for fetch and push. No identity is
  # written: commits work it out at commit time, so a global one is honoured.
  .datom_git_ensure_local_config(repo)

  if (isTRUE(folder_remote$create)) {
    fs::dir_create(folder_remote$path)
    .bare_dir_created <- TRUE
    git2r::init(folder_remote$path, bare = TRUE, branch = publish_branch)
    .bare_created <- TRUE
    cli::cli_alert_success("Created bare git repo {.path {folder_remote$path}}.")
  } else if (is_folder_remote) {
    # An empty bare repo made beforehand names git's default branch in HEAD, so
    # after the publish branch is pushed a fresh clone would check out nothing.
    .datom_point_bare_head(folder_remote$path, publish_branch)
  }

  git2r::remote_add(repo, name = "origin", url = remote_url)

  # Stage data-repo files only (dispatch.json and ref.json live in gov repo).
  # Through the same commit path as every write, so the init commit gets the
  # same explicit signature.
  staged_files <- c(
    ".datom/project.yaml",
    ".datom/manifest.json",
    ".gitignore",
    "README.md"
  )
  .datom_git_commit(path, staged_files, "Initialize datom repository")

  # Push initial commit (remote is brand-new/empty -- skip pre-push pull)
  .datom_git_push(path, pat = store$github_pat, pull_first = FALSE)
  .git_pushed <- TRUE

  # From this point on, the data git remote has been advertised. Failures
  # below are reported but do NOT roll back local files (user has work to
  # recover) -- they abort with a clear recovery hint.

  # --- Mirror manifest to data storage ----------------------------------------
  # Manifest is part of the data-side contract -- readers need it to clone.
  # Building the storage connection is inside the same handler: it can fail too
  # (a malformed credential), and after the push either failure leaves the same
  # state. That state is not rolled back: the remote may be a GitHub repo, which
  # datom cannot reliably delete, or one the caller supplied. A re-run of this
  # call refuses, since the folder is initialised, so the stop names the repair,
  # spelled for someone who has no connection yet; it uploads the manifest.
  tryCatch({
    data_conn <- .datom_build_init_conn(
      project_name, store$data, path, "developer",
      gov_store = NULL,
      gov_local_path = NULL,
      data_repo_url = remote_url,
      github_pat    = store$github_pat,
      github_api_url = store$github_api_url
    )
    .datom_storage_write_json(data_conn, ".metadata/manifest.json", manifest)
  }, error = function(e) {
    .datom_pass_credentials(e)
    msg <- conditionMessage(e)
    connect_cmd <- .datom_init_connect_cmd(path)
    cli::cli_abort(
      c(
        "Pushed the data repo to the git remote, but could not upload its \\
         manifest to data storage.",
        "x" = "{msg}",
        "i" = "The local clone at {.path {path}} is intact, and the git remote \\
               has its first commit.",
        "i" = "Once the cause is fixed (credentials, connectivity), connect \\
               with {.code {connect_cmd}}, giving it the same store you passed \\
               to {.fn datom_init_repo}, and run \\
               {.code datom_validate(conn, fix = TRUE)} to upload the manifest.",
        "i" = "Running {.fn datom_init_repo} again refuses: the folder is \\
               already initialised."
      ),
      class = "datom_init_manifest_failed",
      call = NULL
    )
  })

  .init_success <- TRUE

  cli::cli_alert_success(
    "Initialized datom repository {.val {project_name}} at {.path {path}}"
  )

  invisible(TRUE)
}

#' Refuse to Initialise a Folder That Already Holds a datom Repository
#'
#' [datom_init_repo()] runs this before anything touches the remote or storage,
#' so every re-run in such a folder meets this refusal, whatever the remote.
#' It cannot tell whether an earlier run stopped after its push (the git remote
#' has the repo, storage lacks the manifest) or finished, so it names both ways
#' out: the repair, which finishes the first case, and starting over, which
#' needs the git remote's repository deleted too. The second is labelled as
#' abandoning the project: the same refusal meets a re-run in a healthy,
#' published project, where following it discards the history.
#'
#' @param path The folder, as an absolute path.
#' @return Invisibly `NULL` when the folder holds no `.datom/project.yaml`;
#'   otherwise does not return.
#' @keywords internal
.datom_check_init_folder_free <- function(path) {
  if (!fs::file_exists(fs::path(path, ".datom", "project.yaml"))) {
    return(invisible(NULL))
  }
  connect_cmd <- .datom_init_connect_cmd(path)
  cli::cli_abort(
    c(
      "A datom repository already exists at {.path {path}}.",
      "i" = "If an earlier {.fn datom_init_repo} here stopped after its push, \\
             connect with {.code {connect_cmd}}, giving it the same store you \\
             passed to {.fn datom_init_repo}, and run \\
             {.code datom_validate(conn, fix = TRUE)} instead: it uploads the \\
             manifest.",
      "i" = "To abandon this project and start over, which loses its history: \\
             delete this folder's {.file .datom} and {.file .git} and the git \\
             remote's repository, then re-run."
    ),
    class = "datom_init_folder_taken"
  )
}

#' The Connect Command a Stop of datom_init_repo() Names
#'
#' @param path The folder, as an absolute path.
#' @return One string, `conn <- datom_get_conn("<path>", store)`. Built here
#'   rather than inside `{.code}`, which would quote the path a second time.
#' @keywords internal
.datom_init_connect_cmd <- function(path) {
  paste0("conn <- datom_get_conn(\"", path, "\", store)")
}

#' Clone a datom Repository
#'
#' Clones a remote datom repository and returns a connection. This is the
#' recommended way for teammates to join an existing datom project -- it wraps
#' `git2r::clone()` and immediately returns a ready-to-use `datom_conn`.
#'
#' When `store$gov_repo_url` is set the governance repo is also cloned (or
#' verified if it already exists locally). An existing clone with uncommitted
#' changes causes an error to avoid surprising state.
#'
#' @param path Local path to clone into.
#' @param store A `datom_store` object (from `datom_store()`). Must have
#'   `data_repo_url` set (with `github_pat` if it is an `https://` address).
#' @param ... Additional arguments passed to [git2r::clone()].
#'
#' @return A `datom_conn` object (developer role).
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'
#'   # A teammate joins the project from the remote alone.
#'   conn <- datom_clone(path = file.path(tmp, "teammate"), store = store)
#'   print(datom_list(conn))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
#' @export
datom_clone <- function(path, store, ...) {
  .datom_check_git2r()

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (store$role != "developer") {
    cli::cli_abort(c(
      "{.fn datom_clone} requires a developer store.",
      "i" = "Give {.fn datom_store} the project's {.arg data_repo_url}: a folder needs no token, an {.code https://} address needs {.arg github_pat}."
    ))
  }

  remote_url <- store$data_repo_url
  if (is.null(remote_url) || !nzchar(remote_url)) {
    cli::cli_abort(c(
      "{.arg store} must have a {.field data_repo_url} for cloning.",
      "i" = "Provide {.arg data_repo_url} when creating the store."
    ))
  }

  if (!is.character(path) || length(path) != 1L ||
      is.na(path) || !nzchar(path)) {
    cli::cli_abort("{.arg path} must be a single non-empty string.")
  }

  path <- fs::path_abs(path)

  if (fs::dir_exists(path) && length(fs::dir_ls(path, all = TRUE)) > 0L) {
    cli::cli_abort(c(
      "Target directory {.path {path}} already exists and is not empty.",
      "i" = "Use an empty or non-existent directory."
    ))
  }

  # A folder address is given to git as a plain absolute path, as in
  # datom_init_repo(): git cannot use `file://C:\...` and does not expand `~`.
  if (.datom_git_address_kind(remote_url) == "folder") {
    remote_url <- .datom_folder_remote_path(remote_url)
  }

  # Clone with git credentials (PAT from store; no env-var fallback)
  cred <- .datom_git_credentials(remote_url, pat = store$github_pat)

  tryCatch(
    git2r::clone(url = remote_url, local_path = path, credentials = cred, ...),
    error = function(e) {
      cli::cli_abort(c(
        "Failed to clone {.url {remote_url}}.",
        "x" = conditionMessage(e)
      ))
    }
  )

  # Verify this is actually a datom repo
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort(c(
      "Cloned repository is not a datom repository.",
      "i" = "No {.file .datom/project.yaml} found at {.path {path}}.",
      "i" = "Use {.fn datom_init_repo} to initialize a new datom project."
    ))
  }

  # The repo's own git config datom needs for fetch and push. No identity is
  # written: commits work it out at commit time, so a global one is honoured.
  .datom_git_ensure_local_config(git2r::repository(as.character(path)))

  # --- Clone or verify gov repo when gov_repo_url is set ---------------------
  if (!is.null(store$gov_repo_url) && nzchar(store$gov_repo_url)) {
    gov_local_path <- .datom_resolve_or_default_gov_path(store, path)

    # Refuse if the existing gov clone has uncommitted changes
    if (.datom_gov_clone_exists(as.character(gov_local_path))) {
      gov_repo  <- git2r::repository(as.character(gov_local_path))
      gov_status <- git2r::status(gov_repo,
                                   staged   = TRUE,
                                   unstaged = TRUE,
                                   untracked = FALSE)
      if (length(unlist(gov_status)) > 0L) {
        cli::cli_abort(c(
          "Gov clone at {.path {gov_local_path}} has uncommitted changes.",
          "i" = "Commit or stash before cloning."
        ))
      }
    }

    .datom_gov_clone_init(store$gov_repo_url, as.character(gov_local_path),
                          pat = store$github_pat)
  }

  conn <- datom_get_conn(path = path, store = store)

  cli::cli_alert_success(
    "Cloned {.val {conn$project_name}} to {.path {path}}"
  )

  conn
}

#' Render README.md from Template
#'
#' Reads the template from `inst/templates/README.md` and fills in
#' project-specific values using `{{{ }}}` delimiters.
#'
#' @param project_name Project name string.
#' @param backend Storage backend (`"s3"` or `"local"`).
#' @param root Storage root (S3 bucket name or local directory path).
#' @param prefix Storage prefix (can be NULL).
#' @param region AWS region string (NULL for local backend).
#' @param remote_url Git remote URL.
#' @param gov Governance store component (e.g. from `datom_store_s3()`), or
#'   `NULL` for a solo project with no governance attached. Determines whether
#'   the rendered store snippets use `governance = NULL` or a gov-store
#'   constructor.
#'
#' @return Character string — the rendered README content.
#' @keywords internal
.datom_render_readme <- function(project_name,
                                backend = "s3",
                                root,
                                prefix,
                                region = NULL,
                                remote_url,
                                gov = NULL,
                                data = NULL) {
  template_path <- system.file(
    "templates", "README.md",
    package = "datom",
    mustWork = TRUE
  )

  template <- paste(readLines(template_path, warn = FALSE), collapse = "\n")

  prefix_display <- if (is.null(prefix)) "*(none)*" else paste0("`", prefix, "`")
  prefix_code <- if (is.null(prefix)) "NULL" else paste0('"', prefix, '"')
  region_display <- region %||% "*(n/a)*"

  # Store constructor snippet for README: from the data component when given,
  # so a function-built store shows `credentials =` and an endpoint shows.
  if (!is.null(data)) {
    store_constructor <- .datom_store_constructor_snippet(data)
  } else if (backend == "local") {
    store_constructor <- paste0('datom_store_local("', root, '", ', prefix_code, ')')
  } else {
    store_constructor <- paste0(
      'datom_store_s3("', root, '", ', prefix_code, ', "',
      region_display, '", access_key = "...", secret_key = "...")'
    )
  }

  # Governance constructor snippet: NULL for a solo project (gov-on-demand,
  # not yet attached), or a constructor mirroring the attached gov component.
  gov_constructor <- if (is.null(gov)) {
    "NULL"
  } else {
    .datom_store_constructor_snippet(gov)
  }

  # A folder remote needs no token; passing Sys.getenv("GITHUB_PAT") would hand
  # datom_store() an empty string when the variable is unset, which it refuses.
  pat_line <- if (.datom_git_address_kind(remote_url) == "folder") {
    "  # no github_pat: a folder remote needs no token"
  } else {
    '  github_pat    = Sys.getenv("GITHUB_PAT"),'
  }

  glue::glue(
    template,
    pat_line          = pat_line,
    project_name      = project_name,
    backend           = backend,
    root              = root,
    prefix_display    = prefix_display,
    prefix_code       = prefix_code,
    region            = region_display,
    remote_url        = remote_url,
    store_constructor = store_constructor,
    gov_constructor   = gov_constructor,
    created_at        = format(Sys.Date(), "%Y-%m-%d"),
    datom_version     = as.character(utils::packageVersion("datom")),
    .open  = "{{{",
    .close = "}}}"
  )
}
