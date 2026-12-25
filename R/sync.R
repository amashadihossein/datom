#' Pull Latest Changes from Remote
#'
#' Fetches and merges the latest git changes from the remote repository.
#' This is the recommended entry point at the start of each work session
#' to ensure the local state is current before syncing or writing tables.
#'
#' Git is the source of truth for all metadata (manifest, dispatch, table
#' metadata). The manifest and other metadata files live in git and are
#' pulled along with any other committed changes.
#'
#' When the incoming commits conflict with this clone's only in
#' `.datom/manifest.json` (two people wrote different tables), datom rebuilds
#' that file from the tables' own files and finishes the merge. Any other
#' conflict stops the pull with the files in conflict and the
#' `git checkout MERGE_HEAD -- ...` command for each conflicted table or set;
#' every later datom command stops the same way until the merge is finished. A
#' merge datom did not start (of a local branch, say) is never finished unasked:
#' finish it with `finish_merge = TRUE`, or end it with `git merge --abort`. If
#' your own changed files are in the way of the incoming commits, the pull stops
#' and gives the `git stash -u` steps.
#'
#' Requires developer role (readers have no git access).
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param finish_merge `TRUE` to let datom finish a merge in progress that it
#'   did not start, once nothing but `.datom/manifest.json` conflicts: it
#'   rebuilds the manifest and commits the merge. With no merge in progress it
#'   changes nothing. Default `FALSE`, under which such a merge stops the pull.
#'
#' @return Invisibly, a list with:
#'   \describe{
#'     \item{`commits_pulled`}{Integer count of new commits merged.}
#'     \item{`branch`}{Current branch name.}
#'   }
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
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Nothing new on the remote yet, so this is a no-op.
#'   datom_pull(conn)
#'
#'   unlink(tmp, recursive = TRUE)
#' }
#' @export
datom_pull <- function(conn, finish_merge = FALSE) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  if (!isTRUE(finish_merge) && !isFALSE(finish_merge)) {
    cli::cli_abort("{.arg finish_merge} must be {.code TRUE} or {.code FALSE}.")
  }

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "Pull requires {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "Pull requires a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }

  repo_path <- conn$path

  # Record HEAD SHA before pulling
  repo <- git2r::repository(repo_path)
  head_before <- as.character(git2r::revparse_single(repo, "HEAD")$sha)
  branch_name <- .datom_git_branch(repo_path)

  # Git pull (the merge check, fetch, merge)
  .datom_git_pull(repo_path, pat = conn$github_pat, finish_merge = finish_merge)

  # Count commits pulled by comparing HEAD before/after
  head_after <- as.character(git2r::revparse_single(repo, "HEAD")$sha)
  commits_pulled <- 0L
  if (!identical(head_before, head_after)) {
    commits_pulled <- tryCatch({
      ab <- git2r::ahead_behind(
        git2r::revparse_single(repo, head_before),
        git2r::revparse_single(repo, "HEAD")
      )
      as.integer(ab[[2]])  # how far old HEAD is behind new HEAD
    }, error = function(e) NA_integer_)
  }

  if (is.na(commits_pulled) || commits_pulled > 0L) {
    n_msg <- if (is.na(commits_pulled)) "new" else commits_pulled
    cli::cli_alert_success("Pulled {n_msg} commit{?s} on {.val {branch_name}} (data repo).")
  } else {
    cli::cli_alert_info("Already up to date on {.val {branch_name}} (data repo).")
  }

  invisible(list(
    commits_pulled = commits_pulled,
    branch = branch_name
  ))
}


# Bindings for base functions the repair's prompt calls, so a test can answer
# the prompt (`testthat::local_mocked_bindings()` cannot replace a function in
# base). A call skips a binding that is not a function, so these change
# nothing at run time.
interactive <- NULL
readline <- NULL


#' Refuse the File-Import Path on a Product Repo
#'
#' A `mode: product` repo **builds** its artifacts: derived tables written from
#' data frames, and one set collecting them. It never onboards source files, so
#' the two import verbs refuse instead of answering. Before this they answered
#' unhelpfully -- `input_files/` exists and is empty on such a repo, so the scan
#' reported "no files found" and handed back a zero-row frame, which describes a
#' repo with nothing to import rather than a repo that does not import.
#'
#' **Read from the file, not from the connection**, and the rule behind that is
#' worth carrying: a check that **authorises a write** must see the config as it
#' is *now*, because a hand edit or a pull can replace it after the connection was
#' built. Only [datom_status()], which reports rather than decides, reads the mode
#' off the connection. A future site applies the same test: does it authorise a
#' write? Then it reads the file.
#'
#' **Three steps in one place, and the middle one is easy to leave out.** Parsing
#' this file makes this a new *gated* parse: every site that reads
#' `.datom/project.yaml` checks its declared format first, or a build that cannot
#' interpret the file acts on fields it has misread. Skipping that step here would
#' reopen exactly that hole, on a path that writes.
#'
#' **Called from both sync verbs, not only the first.** [datom_sync()] takes a
#' manifest data frame, so a caller can hand it rows that a refusing
#' [datom_sync_manifest()] would never have produced.
#'
#' **Above the input-file scan, never in its empty branch.** A product repo with a
#' file dropped into `input_files/` by accident would otherwise be imported, which
#' is the thing this exists to prevent; the unhelpful no-op only happened when the
#' directory was empty.
#'
#' Both verbs have a set route on a product repo, reached by passing
#' `sources =`, so the message names that route rather than only the write
#' verbs.
#'
#' @param verb Name of the sync verb being refused, for the message.
#' @param context What [.datom_sync_context()] read, so one call makes one gated
#'   parse.
#' @return Invisibly `NULL`. Aborts with class `datom_import_on_product` when the
#'   repo declares `mode: product`.
#' @keywords internal
.datom_refuse_import_on_product <- function(verb, context) {
  # Unreachable today, and kept on purpose: both callers only call this on a
  # product repo, so no test can reach this line. It keeps the helper correct for
  # a future caller that skips that check.
  if (!isTRUE(context$product)) return(invisible(NULL))

  declared_set <- context$set
  set_line <- if (.datom_is_text_scalar(declared_set)) {
    "This repo's set is {.val {declared_set}}."
  } else {
    "This repo declares no {.field set}; add {.code set: <name>} to \\
     {.file .datom/project.yaml}."
  }

  # The apply verb also takes the preview it applies, so its call shape differs.
  call_hint <- if (identical(verb, "datom_sync")) {
    "datom_sync(conn, manifest, sources = list(conn_source))"
  } else {
    paste0(verb, "(conn, sources = list(conn_source))")
  }

  cli::cli_abort(
    c(
      "This repo declares {.code mode: product}, so {.fn {verb}} works on its \\
       set against source projects rather than importing files, and no \\
       {.arg sources} was given.",
      "i" = "Pass one connection per project the set's inputs come from: \\
             {.code {call_hint}}.",
      "i" = "Outputs are not mapped: write a derived table with \\
             {.fn datom_write}, then collect the versions into the repo's \\
             set with {.fn datom_write_set}.",
      "i" = set_line
    ),
    class = "datom_import_on_product"
  )
}


#' Which Context a Sync Call Is In: an Ordinary Repo or a Product Repo
#'
#' The two sync verbs do different jobs depending on the repo: an ordinary repo
#' imports source files, a product repo maps its one set against source
#' projects. This reads which, once per call, so every branch below it acts on
#' one answer.
#'
#' **Read from `.datom/project.yaml`, not from the connection**, for the reason
#' [.datom_refuse_import_on_product()] gives: the answer can authorise a write,
#' and a hand edit or a pull can change the file after the connection was built.
#' And the parse is gated -- the file's declared format is checked before `mode`
#' or `set` is read out of it.
#'
#' @param conn A `datom_conn` object with a local path.
#' @return A list of `product` (`TRUE` for a `mode: product` repo) and `set`
#'   (the declared set name as written, possibly `NULL`). A repo with no config
#'   is reported as ordinary: the file path then fails with its own message about
#'   an uninitialised repo.
#' @keywords internal
.datom_sync_context <- function(conn) {
  yaml_path <- fs::path(conn$path, ".datom", "project.yaml")

  if (!fs::file_exists(yaml_path)) return(list(product = FALSE, set = NULL))

  cfg <- yaml::read_yaml(yaml_path)
  .datom_check_project_schema(cfg, source = yaml_path, operation = "write")

  list(
    product = identical(as.character(cfg$mode %||% ""), "product"),
    set = cfg$set
  )
}


#' Preview What a Sync Will Change
#'
#' Looks at the files in the project's `input_files/` folder and returns one
#' row per file, saying whether it is new, changed, unchanged since it was last
#' synced, saved but not yet pushed, or in a format datom cannot read. Nothing
#' is written. Review the result, drop any rows you do not want, then pass it to
#' [datom_sync()].
#'
#' A file counts as changed when its bytes differ from the file last synced
#' under that name, as recorded in the clone's last commit. A sync that stopped
#' before committing a table therefore leaves it `changed`, and the next
#' [datom_sync()] saves it again.
#'
#' The scan reads this clone only: no network, no storage. It cannot see what
#' readers see, so a table pushed to GitHub but not yet **published** (readers
#' get a version once its metadata and the project's manifest in storage name
#' it) shows `unchanged`, and the next [datom_sync()], or a write of that table,
#' publishes it.
#'
#' Files whose format is outside datom's ingestion allowlist (flat tabular
#' formats only) are flagged `"unsupported_format"` up front, without blocking
#' their allowlisted siblings.
#'
#' On a product repo (`mode: product`) it maps the repo's set against source
#' projects instead -- see "On a product repo" below.
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param path Optional path to input files directory. Defaults to
#'   `input_files/` inside the repo. Not accepted on a product repo, which reads
#'   no files.
#' @param pattern Glob pattern for file matching. Default `"*"`. On a product
#'   repo it filters source artifact names instead.
#' @param sources On a product repo only, and required there: one `datom_conn`,
#'   or a list of them, for the projects the set's inputs come from. Each
#'   connection's project name is what members are matched on. Refused on an
#'   ordinary repo.
#'
#' @section On a product repo:
#' A product repo owns one set (named in `.datom/project.yaml`), and this call
#' compares that set, as stored, with what each source project holds now. It
#' reads one manifest per source and the stored set; it writes nothing.
#'
#' Tables and sets are treated alike: a set a source holds gets a row, and a
#' member that is a set is compared exactly as a table member is, so a set built
#' from other sets syncs the same way.
#'
#' One row per artifact in the sources whose name matches `pattern`:
#' * `new` -- no member points at it (every row, when the set has no version
#'   yet);
#' * `changed` / `unchanged` -- one member points at it, at an older / the
#'   current version;
#' * `ambiguous` -- two or more members point at it (a live table beside a
#'   frozen baseline, say), so neither will move. Move one with
#'   [datom_update_members()], narrowing by `member` and `tags`.
#'
#' Plus one row for each member the call did not compare:
#' * `excluded` -- its artifact is in a source but does not match `pattern`;
#' * `not_checked` -- its project was not passed in `sources`.
#'
#' The preview never proposes removing a member. A member whose artifact is no
#' longer listed in its source is named in the messages and left pinned. Members
#' in the repo's own project are outputs and get no row: re-derive them, then
#' move them with [datom_update_members()].
#'
#' It stops when `sources` includes the repo's own project, and when a source
#' connection's project name differs from the name that project's own manifest
#' records.
#'
#' **Tables and sets are saved at different points.** On an ordinary repo,
#' [datom_sync()] writes each table as it syncs. On a product repo it hands the
#' edited set back, and the set is saved only by [datom_write_set()] -- one
#' version for the whole edit, which you can look at or add to first.
#'
#' @return On an ordinary repo, a data frame with columns: name, file, format,
#'   original_file_sha, status, one of:
#'   * `"new"` -- no table of that name has been saved;
#'   * `"changed"` -- the file differs from the one last synced;
#'   * `"unpushed"` -- the file matches, but the version saved from it is in
#'     commits this clone has not pushed (a sync that stopped at its push, for
#'     example), so readers cannot see it yet. [datom_sync()] pushes and
#'     publishes it without reading the file again;
#'   * `"unchanged"` -- the file matches, and the version saved from it has been
#'     pushed. It is published too, unless an earlier sync stopped after its
#'     push; the next [datom_sync()] then publishes it;
#'   * `"unsupported_format"` -- the format is outside datom's ingestion
#'     allowlist.
#'
#'   On a product repo, a data frame with columns `project`, `name`, `kind`,
#'   `version_from` (`NA` for a new artifact), `version_to` (`NA` for a member that
#'   was not compared) and `status` (one of `"new"`, `"changed"`,
#'   `"unchanged"`, `"ambiguous"`, `"not_checked"`, `"excluded"`). Versions are
#'   full 64-character strings.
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
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'   conn <- datom_get_conn(file.path(tmp, "repo"), store)
#'
#'   # Drop a source file into the repo's input_files/ directory.
#'   file.copy(
#'     system.file("extdata", "dm.csv", package = "datom"),
#'     file.path(tmp, "repo", "input_files", "dm.csv")
#'   )
#'
#'   manifest <- datom_sync_manifest(conn)
#'   print(manifest[, c("name", "format", "status")])
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_sync_manifest <- function(conn,
                               path = NULL,
                               pattern = "*",
                               sources = NULL) {

  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "Sync operations require {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "Sync operations require a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }

  # The repo decides which job this call does, and the arguments must agree with
  # it. Above the input-directory resolution, so a file accidentally left in
  # `input_files/` on a product repo is never scanned, let alone imported.
  context <- .datom_sync_context(conn)

  if (isTRUE(context$product)) {
    if (is.null(sources)) {
      .datom_refuse_import_on_product("datom_sync_manifest", context)
    }
    if (!is.null(path)) .datom_refuse_file_arg_on_product("path")

    return(.datom_sync_set_preview(conn, context$set, sources, pattern))
  }

  if (!is.null(sources)) .datom_refuse_sources_on_ordinary("sources")

  # Resolve input directory
  input_dir <- if (is.null(path)) {
    fs::path(conn$path, "input_files")
  } else {
    fs::path_abs(path)
  }

  if (!fs::dir_exists(input_dir)) {
    cli::cli_abort(c(
      "Input directory not found: {.path {input_dir}}",
      "i" = "Create it and place source files inside."
    ))
  }

  # Validate flat directory (no subdirectories)
  subdirs <- fs::dir_ls(input_dir, type = "directory")
  if (length(subdirs) > 0L) {
    cli::cli_abort(c(
      "Input directory must be flat (no subdirectories).",
      "x" = "Found {length(subdirs)} subdirector{?y/ies}: {.path {fs::path_file(subdirs)}}"
    ))
  }

  # List files matching pattern
  all_files <- fs::dir_ls(input_dir, type = "file")
  if (pattern != "*") {
    rx <- utils::glob2rx(pattern)
    all_files <- all_files[grepl(rx, fs::path_file(all_files))]
  }

  if (length(all_files) == 0L) {
    cli::cli_alert_info("No files found in {.path {input_dir}} matching {.val {pattern}}.")
    return(data.frame(
      name = character(),
      file = character(),
      format = character(),
      original_file_sha = character(),
      status = character(),
      stringsAsFactors = FALSE
    ))
  }

  # The manifest as last committed, not the working tree's: a write that stopped
  # before its commit has already rewritten the working tree's row, and the
  # table must still show as changed so the sync writes it again.
  # .datom_read_manifest() also checks the declared schema version, because the
  # clone can be ahead of this build (a collaborator wrote with a newer datom and
  # this developer pulled) and the comparison below would otherwise run against a
  # shape this build does not understand.
  read <- .datom_read_manifest(conn, "head")

  # No manifest yet means every input file is new. A manifest that exists but
  # will not parse keeps failing exactly as before -- re-signalled unchanged
  # rather than reworded.
  if (!read$ok && !read$absent) stop(read$error)

  current_manifest <- if (read$ok) read$manifest else .datom_manifest_skeleton()

  # Build manifest rows
  rows <- purrr::map(all_files, function(fp) {
    file_name <- fs::path_file(fp)
    table_name <- fs::path_ext_remove(file_name)
    file_format <- fs::path_ext(fp)
    original_file_sha <- .datom_compute_original_file_sha(fp)

    # Compare against current manifest. A non-allowlisted format is flagged up
    # front and never reaches the new/changed comparison -- it is not
    # actionable regardless of whether its bytes moved.
    existing <- current_manifest$artifacts[[table_name]]
    status <- if (!tolower(file_format) %in% .datom_import_formats) {
      "unsupported_format"
    } else if (is.null(existing)) {
      "new"
    } else if (!identical(existing$original_file_sha, original_file_sha)) {
      "changed"
    } else {
      "unchanged"
    }

    data.frame(
      name = table_name,
      file = as.character(fp),
      format = file_format,
      original_file_sha = original_file_sha,
      status = status,
      stringsAsFactors = FALSE
    )
  })

  result <- do.call(rbind, rows)
  rownames(result) <- NULL

  # A table whose input file matches its last commit, but whose version is in
  # commits not yet pushed (a sync or write that stopped at its push). Read from
  # the clone alone: no fetch and no storage read. Asked only when some
  # row is unchanged, which a repo with no commits never has.
  unchanged <- result$status == "unchanged"
  if (any(unchanged)) {
    unpushed <- unchanged & result$name %in% .datom_pushed_artifacts(conn$path)
    result$status[unpushed] <- "unpushed"
  }

  n_new <- sum(result$status == "new")
  n_changed <- sum(result$status == "changed")
  n_unpushed <- sum(result$status == "unpushed")
  n_unchanged <- sum(result$status == "unchanged")
  n_unsupported <- sum(result$status == "unsupported_format")

  # The common scan's line is unchanged; `unpushed` is named only when present.
  unpushed_part <- if (n_unpushed > 0L) paste0(", ", n_unpushed, " unpushed") else ""
  cli::cli_alert_info(
    "Scanned {nrow(result)} file{?s}: {n_new} new, {n_changed} changed{unpushed_part}, {n_unchanged} unchanged."
  )

  if (n_unsupported > 0L) {
    unsupported_names <- result$name[result$status == "unsupported_format"]
    cli::cli_alert_warning(
      "{n_unsupported} file{?s} in an unsupported format: {.val {unsupported_names}}."
    )
  }

  result
}


#' Bring New and Changed Files Into a Project
#'
#' Takes the preview from [datom_sync_manifest()] and saves each new or changed
#' file as a version of a table named after the file; unchanged files are
#' skipped. This is the usual way to bring files into datom. To save a data
#' frame you built in R, use [datom_write()].
#'
#' Reading files needs the rio package (`install.packages("rio")`).
#'
#' Rows flagged `"unsupported_format"` by [datom_sync_manifest()] are reported
#' as `result = "error"` with the recourse in the `error` column; the rest of
#' the batch still processes.
#'
#' A file holding text that R cannot turn into UTF-8 (a Latin-1 CSV, say) is not
#' imported: its row comes back `"error"`, naming the column, and with
#' `continue_on_error = TRUE`, the default, the other files still sync. Save the
#' file as UTF-8 and sync again; see "Text" in [datom_write()].
#'
#' **A sync that stops partway finishes when run again.** Before the first
#' table it brings the clone up to date with GitHub, and finishes any table in
#' the preview that an earlier run left unfinished: it pushes and publishes a
#' table saved but not pushed (`"unpushed"` in the preview) or pushed but not
#' published, and sets back the files of a table it is about to write again.
#' If another table has unfinished work, or a preview row it does not write has
#' changes to datom's files that were never committed, it stops before
#' changing anything and names [datom_validate()]`(fix = TRUE)`. A failed
#' fetch stops it too.
#'
#' **Two people syncing at once.** When one table's push brings in a teammate's
#' commit whose files are not in storage yet, that table's write publishes the
#' table but not the project's manifest, and warns. The sync then stops: the
#' tables after it come back `"skipped"`, whatever `continue_on_error` says.
#' Run [datom_validate()]`(fix = TRUE)`, then the same call again, with the
#' same preview.
#'
#' On a product repo (`mode: product`) it applies a preview of the repo's set
#' instead -- see "On a product repo" below.
#'
#' The sync stops when the installed datom is older than the repo's writer
#' floor; see
#' "Which datom may write to a repo" in [datom_write()]. It writes only from the
#' project's publish branch; see "Which branch writes to storage" there.
#'
#' @param conn A `datom_conn` object from [datom_get_conn()].
#' @param manifest Data frame from [datom_sync_manifest()]. On an ordinary repo,
#'   with columns `name`, `file`, `format`, `original_file_sha`, `status`. On a
#'   product repo, the set preview: `project`, `name`, `kind`, `version_from`,
#'   `version_to`, `status`. Any subset of its rows will do.
#' @param continue_on_error If `TRUE` (default), continues processing
#'   remaining tables when one fails, as long as the failure left the clone
#'   untouched: a file that does not import, a data frame datom refuses, or the
#'   data file's upload. A table whose write fails after it has begun changing
#'   the clone (written its files, or committed, for example on a dropped
#'   connection at the push) stops the sync there: the tables after it come
#'   back `"skipped"`, because their writes would carry its unfinished version
#'   into git or storage. Run the same call again, with the same preview, to
#'   finish it and sync the rest. If `FALSE`, stops on first error. Not
#'   accepted on a product repo, where one failure stops the call and nothing
#'   has been written.
#' @param sources On a product repo only, and required there: one `datom_conn`,
#'   or a list of them, for the projects named by the rows being applied -- the
#'   same connections the preview was built with. Refused on an ordinary repo.
#' @param tags On a product repo only: the labels given to members added by
#'   `new` rows. Default `list(type = "input")`. A repointed member keeps its
#'   own labels. Refused on an ordinary repo.
#' @param x On a product repo only: the `datom_set` to apply the preview to,
#'   from [datom_get_set()] or [datom_assemble_set()]. Omitted, the repo's
#'   stored set is read, or an empty one used when it has never been written.
#'   Refused on an ordinary repo.
#'
#' @section On a product repo:
#' A product repo owns one set, and this call applies a preview from
#' [datom_sync_manifest()] to it: each `new` row adds a member at `version_to`,
#' labelled with `tags`, and each `changed` row repoints the member it names
#' from `version_from` to `version_to`, keeping that member's labels exactly.
#' Rows of any other status do nothing. Filter the preview first to apply only
#' part of it -- `subset(m, name != "lb")` -- or build the frame by hand with the
#' same columns.
#'
#' **Nothing is written.** The set comes back edited, and it is stored only when
#' you pass it to [datom_write_set()]; the call ends by saying so. The write's
#' default commit message then names what was added and repointed.
#'
#' This is the one difference from syncing files, where each table is written
#' as it syncs. A set is saved in one step, so the edit becomes one version, and
#' you can look at the set, or add to it, before it does.
#'
#' Every member added is read from its source first, which confirms the version
#' exists and records the project that wrote it. The call stops, before
#' changing anything, when:
#' * the set has moved since the preview was built -- a `changed` row's member
#'   is no longer at `version_from`, or a `new` row's artifact is already in the
#'   set. Build the preview again from the current set;
#' * a row's `kind` or `project` disagrees with the artifact it names;
#' * a `new` or `changed` row names a project with no connection in `sources`,
#'   or the same artifact appears in two such rows;
#' * `sources` includes the repo's own project, whose members are outputs.
#'
#' @return On an ordinary repo, the manifest data frame augmented with `result`
#'   and `error` columns. `result` is `"success"`, `"skipped"`, or `"error"`.
#'   An `"unpushed"` row, and an `"unchanged"` row whose table this call
#'   published for an earlier run, come back `"success"` without the file being
#'   read. A row whose write found nothing to save (a teammate synced the same
#'   file first) is `"success"` too, and the call says it was already up to
#'   date. Rows not attempted because the sync stopped carry the reason in
#'   `error`.
#'
#'   On a product repo, the updated `datom_set`, with what changed appended to
#'   its `datom_edits` attribute. Its `version` and `data_sha` are emptied when
#'   any row was applied.
#' @export
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage. File import needs the optional
#' # rio package.
#' if (requireNamespace("git2r", quietly = TRUE) &&
#'     requireNamespace("rio", quietly = TRUE)) {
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
#'   file.copy(
#'     system.file("extdata", "dm.csv", package = "datom"),
#'     file.path(tmp, "repo", "input_files", "dm.csv")
#'   )
#'
#'   manifest <- datom_sync_manifest(conn)
#'   result <- datom_sync(conn, manifest)
#'   print(result[, c("name", "status", "result")])
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_sync <- function(conn,
                      manifest,
                      continue_on_error = TRUE,
                      sources = NULL,
                      tags = list(type = "input"),
                      x = NULL) {

  # --- validation ---
  if (!inherits(conn, "datom_conn")) {
    cli::cli_abort("{.arg conn} must be a {.cls datom_conn} object from {.fn datom_get_conn}.")
  }

  if (conn$role != "developer") {
    cli::cli_abort(c(
      "Sync operations require {.val developer} role.",
      "i" = "Current role: {.val {conn$role}}."
    ))
  }

  if (is.null(conn$path)) {
    cli::cli_abort(c(
      "Sync operations require a local git repo path.",
      "i" = "Use {.fn datom_get_conn} with a datom-initialized repo."
    ))
  }

  # The repo decides which job this call does, and the arguments must agree with
  # it. Above the manifest column check, so a product repo handed any frame
  # without `sources` gets the refusal naming `sources =`, not a list of
  # file-import columns. Independently of datom_sync_manifest(), because this
  # verb takes a data frame: a caller can hand it rows a refusing scan would
  # never have produced.
  context <- .datom_sync_context(conn)

  if (isTRUE(context$product)) {
    if (is.null(sources)) .datom_refuse_import_on_product("datom_sync", context)
    # `missing()`, not a value test: the default is a real value, so only
    # whether the caller typed it says they believed it would do something.
    if (!missing(continue_on_error)) {
      .datom_refuse_file_arg_on_product("continue_on_error")
    }

    return(.datom_sync_set_apply(conn, context$set, manifest, sources, tags, x))
  }

  if (!is.null(sources)) .datom_refuse_sources_on_ordinary("sources")
  if (!missing(tags)) .datom_refuse_sources_on_ordinary("tags")
  if (!is.null(x)) .datom_refuse_sources_on_ordinary("x")

  if (!is.data.frame(manifest)) {
    cli::cli_abort("{.arg manifest} must be a data frame from {.fn datom_sync_manifest}.")
  }

  required_cols <- c("name", "file", "format", "original_file_sha", "status")
  missing_cols <- setdiff(required_cols, names(manifest))
  if (length(missing_cols) > 0L) {
    cli::cli_abort(c(
      "Manifest missing required columns: {.val {missing_cols}}.",
      "i" = "Use {.fn datom_sync_manifest} to generate a valid manifest."
    ))
  }

  .datom_check_rio()

  # --- the start of every write: the format check, heal and the pull ---
  # Once for the whole batch, so the sync pulls and reads the stored manifest
  # once, and each table's write below skips them (`.healed`).
  # Every table in the preview is the sync's own: heal pushes and publishes any
  # of them an earlier run committed and storage lacks (an `unpushed` row, or one
  # pushed but not published), and puts back the uncommitted files of the rows
  # it writes again (`new`, `changed`). Unfinished work on any other table, or
  # uncommitted edits of a row it does not write, stops the sync here, before
  # anything changes. The format check comes first, on every table heal
  # may act on, as `datom_write()`'s door does for its one table.
  own <- unique(manifest$name)
  rewrite <- unique(manifest$name[manifest$status %in% c("new", "changed")])
  .datom_check_write_entry(conn, own)
  .datom_heal(conn, artifact = own, rewrite = rewrite)
  .datom_pull_before_write(conn)
  published <- names(.datom_heal_publish(conn, artifact = own)$published)

  # --- filter to actionable rows ---
  actionable <- manifest$status %in% c("new", "changed")
  manifest$result <- ifelse(actionable, NA_character_, "skipped")
  manifest$error <- NA_character_

  # An `unpushed` row is work, and heal has just done it: pushed and published
  # without importing the file again. So is an `unchanged` row whose
  # table heal published (pushed by an earlier run, not published). Heal's own
  # message has named each one it published.
  finished <- manifest$status == "unpushed" |
    (manifest$status == "unchanged" & manifest$name %in% published)
  manifest$result[finished] <- "success"
  purrr::walk(
    setdiff(manifest$name[manifest$status == "unpushed"], published),
    function(nm) cli::cli_alert_info("{.val {nm}} was already up to date.")
  )

  # Non-allowlisted formats are reported as errors carrying the same recourse
  # .datom_import_file() would abort with -- one bad file does not block its
  # allowlisted siblings.
  unsupported <- manifest$status == "unsupported_format"
  if (any(unsupported)) {
    manifest$result[unsupported] <- "error"
    manifest$error[unsupported] <- paste(
      .datom_import_format_recourse(), collapse = " "
    )
    n_unsupported <- sum(unsupported)
    unsupported_names <- manifest$name[unsupported]
    cli::cli_alert_danger(
      "{n_unsupported} file{?s} in an unsupported format, not synced: {.val {unsupported_names}}."
    )
  }

  n_todo <- sum(actionable)
  if (n_todo == 0L) {
    cli::cli_alert_info("No new or changed files. Nothing to sync.")
    return(manifest)
  }

  cli::cli_alert_info("Syncing {n_todo} table{?s}...")

  # --- process each actionable table ---
  todo_idx <- which(actionable)
  stopped_at <- NULL
  held_back <- NULL

  for (i in todo_idx) {
    tbl_name <- manifest$name[i]
    tbl_file <- manifest$file[i]
    tbl_format <- manifest$format[i]
    tbl_original_file_sha <- manifest$original_file_sha[i]

    # For telling, if this table's write fails, whether it had begun changing
    # the clone.
    head_before <- .datom_clone_head(conn$path)

    tryCatch({
      # Import file -> data frame
      data <- .datom_import_file(tbl_file, tbl_format)

      # Build self-lineage for imported (raw) tables.
      # version_sha uses data_sha (content-addressed, independent of metadata_sha)
      # so there is no circular dependency with the metadata construction.
      tbl_data_sha <- .datom_compute_data_sha(data)
      self_lineage <- list(list(
        project     = conn$project_name,
        table       = tbl_name,
        version_sha = tbl_data_sha
      ))

      # Write via datom_write (handles manifest update internally). Heal and the
      # pull ran once above, for the whole batch. A write whose push brought in
      # a teammate's version storage lacks holds back the manifest and warns;
      # the warning goes through to the caller, and the sync stops after it
      # since no later write checks the stored manifest again.
      write_result <- withCallingHandlers(
        datom_write(
          conn,
          data = data,
          name = tbl_name,
          message = paste0("Sync ", tbl_name, " (", manifest$status[i], ")"),
          .source_lineage = self_lineage,
          .table_type = "imported",
          .original_file_sha = tbl_original_file_sha,
          .original_format = tbl_format,
          .healed = TRUE
        ),
        datom_manifest_held_back = function(w) {
          held_back <<- list(
            disagree = as.character(w$disagree %||% character()),
            unreadable = w$unreadable
          )
        }
      )

      manifest$result[i] <- "success"

      # A stale preview: a teammate imported the same file, the pull above
      # brought it in, and the write found nothing to save.
      if (identical(write_result$action, "none")) {
        cli::cli_alert_info("{.val {tbl_name}} was already up to date.")
      } else {
        cli::cli_alert_success("{.val {tbl_name}} synced ({manifest$status[i]}).")
      }

    }, error = function(e) {
      # A credential failure goes on unchanged, after saying which tables were
      # synced and which were not attempted (R4a.2).
      .datom_pass_credentials(
        e, on_pass = function() .datom_inform_sync_credentials(manifest, todo_idx, i)
      )
      manifest$result[i] <<- "error"
      # ansi_strip: this is a data frame column the caller prints, so cli's
      # colour and hyperlink escape codes would show up as literal text.
      manifest$error[i] <<- cli::ansi_strip(conditionMessage(e))
      left_changes <- .datom_write_left_changes(conn, head_before)

      if (!continue_on_error) {
        hint <- if (left_changes) {
          "Run the same {.fn datom_sync} call again, with the same preview, to \\
           finish {.val {tbl_name}} and sync the rest."
        } else {
          "Set {.code continue_on_error = TRUE} to skip failures."
        }
        cli::cli_abort(c(
          "Failed to sync {.val {tbl_name}}.",
          "x" = "{conditionMessage(e)}",
          "i" = hint
        ))
      }

      cli::cli_alert_danger("Failed to sync {.val {tbl_name}}: {conditionMessage(e)}")
      if (left_changes) stopped_at <<- tbl_name
    })

    # No later table may be written when this one's write:
    # - failed after it had begun changing the clone: a later commit would take
    #   its uncommitted manifest row, and a later manifest upload would name a
    #   version storage lacks;
    # - held back the manifest: a later write, whose own push brings in
    #   nothing, would upload the whole manifest unchecked, naming the
    #   teammate's version before its files are in storage.
    # A held-back manifest is not an error, so this holds under either setting
    # of `continue_on_error`.
    if (!is.null(held_back) && is.null(stopped_at)) stopped_at <- tbl_name
    if (!is.null(stopped_at)) break
  }

  not_run <- todo_idx[is.na(manifest$result[todo_idx])]
  if (!is.null(stopped_at) && length(not_run) > 0L) {
    why <- if (is.null(held_back)) "failed partway" else "held back the manifest"
    manifest$result[not_run] <- "skipped"
    manifest$error[not_run] <- cli::ansi_strip(cli::format_inline(
      "Not attempted: the sync stopped after the write of {.val {stopped_at}} \\
       {why}."
    ))
    .datom_inform_sync_stopped(stopped_at, manifest$name[not_run], held_back)
  }

  # --- summary ---
  n_ok <- sum(manifest$result == "success", na.rm = TRUE)
  n_err <- sum(manifest$result == "error", na.rm = TRUE)
  n_skip <- sum(manifest$result == "skipped", na.rm = TRUE)

  cli::cli_alert_info(
    "Sync complete: {n_ok} succeeded, {n_err} failed, {n_skip} skipped."
  )

  manifest
}


#' Say What a Sync Finished Before a Credential Failure
#'
#' Run just before the failure passes on (R4a.2): the tables synced so far,
#' and the ones after it, not attempted. A re-run after logging in finishes
#' the failing table and syncs the rest.
#'
#' @param manifest The sync's working table.
#' @param todo_idx The rows the sync writes, in order.
#' @param i The row whose write met the failure.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_inform_sync_credentials <- function(manifest, todo_idx, i) {
  synced <- manifest$name[manifest$result %in% "success"]
  not_run <- manifest$name[todo_idx[todo_idx > i]]
  bullets <- c(
    "x" = "Stopped the sync at {.val {manifest$name[i]}}: the credential \\
           function failed."
  )
  if (length(synced)) bullets <- c(bullets, "i" = "Synced: {.val {synced}}.")
  if (length(not_run)) bullets <- c(bullets, "i" = "Not attempted: {.val {not_run}}.")
  cli::cli_inform(bullets, class = "datom_sync_credentials_stopped")
  invisible(NULL)
}


#' Say That a Sync Stopped Partway
#'
#' For either of its two reasons. The way out is the same
#' [datom_sync()] call again, with the same preview, so rows the user dropped
#' from the preview stay dropped; it was traced for each:
#' - **a write that failed after changing the clone**: before its commit, heal
#'   puts the table's files back and the sync writes it again; at or after its
#'   push, heal pushes and publishes the committed version, and the table's
#'   write then finds nothing to save;
#' - **a write that held back the manifest** (its push brought in a teammate's
#'   version storage lacks): run [datom_validate()]`(fix = TRUE)` first, which
#'   publishes what the clone holds, so the same call then finds the held-back
#'   table up to date and writes the rest. Without it, the same call stops on
#'   the teammate's table, outside the preview, naming that fix.
#'
#' @param stopped_at The table whose write failed or held back the manifest.
#' @param not_run The tables after it, not attempted.
#' @param held_back `NULL` when the write failed. When it held back the
#'   manifest, what the warning carried: `disagree` (the artifacts it named)
#'   and `unreadable` (the read error on one line, when storage's manifest could
#'   not be read to check them, else `NULL`).
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_inform_sync_stopped <- function(stopped_at, not_run, held_back = NULL) {
  if (is.null(held_back)) {
    cli::cli_inform(
      c(
        "x" = "Stopped the sync after the write of {.val {stopped_at}} failed \\
               partway: it had already changed this clone, and a later table's \\
               write would have carried its unfinished version into git or \\
               storage.",
        "i" = "Not attempted: {.val {not_run}}.",
        "i" = "Run the same {.fn datom_sync} call again, with the same \\
               preview: it finishes {.val {stopped_at}} and syncs the rest."
      ),
      class = "datom_sync_stopped"
    )
    return(invisible(NULL))
  }

  why <- held_back$unreadable
  if (!is.null(why)) {
    cli::cli_inform(
      c(
        "x" = "Stopped the sync after the write of {.val {stopped_at}} held \\
               back the manifest: its push brought in commits, storage's \\
               manifest could not be read to check them, and a later table's \\
               write would have published the manifest anyway.",
        "x" = "{why}",
        "i" = "Not attempted: {.val {not_run}}.",
        "i" = "Once storage is reachable, run \\
               {.code datom_validate(fix = TRUE)} to publish the manifest, then \\
               the same {.fn datom_sync} call again, with the same preview, to \\
               sync the rest."
      ),
      class = "datom_sync_stopped"
    )
    return(invisible(NULL))
  }

  disagree <- held_back$disagree
  n <- length(disagree)
  cli::cli_inform(
    c(
      "x" = "Stopped the sync after the write of {.val {stopped_at}} held back \\
             the manifest: its push brought in commits naming \\
             {cli::qty(n)}{?a version/versions} of {.val {disagree}} that \\
             storage does not hold yet, and a later table's write would have \\
             published the manifest anyway.",
      "i" = "Not attempted: {.val {not_run}}.",
      "i" = "Run {.code datom_validate(fix = TRUE)} to publish \\
             {cli::qty(n)}{?it/them} and the manifest, then the same \\
             {.fn datom_sync} call again, with the same preview, to sync the \\
             rest."
    ),
    class = "datom_sync_stopped"
  )
  invisible(NULL)
}


# --- Internal helpers for datom_sync -------------------------------------------

# Formats datom_sync will onboard. Flat tabular only: the sync path must produce
# a data frame whose columns are all hashable, so container formats (.rds,
# .json, .xml) and anything else outside this list are refused. The escape hatch
# is explicit -- the user reads the file themselves and calls datom_write().
.datom_import_formats <- c(
  "csv", "tsv", "txt", "psv", "parquet",
  "sas7bdat", "xpt", "sav", "zsav", "por", "dta",
  "xls", "xlsx"
)


#' Canonical recourse for a non-allowlisted ingestion format
#'
#' Single source for the two advice lines shared by the `.datom_import_file()`
#' abort and the `error` column `datom_sync()` reports on an
#' `unsupported_format` row, so the two can never drift. Returns already-
#' rendered plain text (no cli markup left in it), which makes it safe to
#' splice into a cli bullet or into a data frame cell.
#' @noRd
.datom_import_format_recourse <- function() {
  c(
    cli::format_inline(
      "datom_sync onboards flat tabular formats only: {.val {(.datom_import_formats)}}."
    ),
    cli::format_inline(
      paste0(
        "Convert the file to CSV or parquet, or read it yourself and pass the ",
        "resulting data frame to {.fn datom_write}."
      )
    )
  )
}


#' Check rio availability
#' @noRd
.datom_check_rio <- function() {
  if (!requireNamespace("rio", quietly = TRUE)) {
    cli::cli_abort(c(
      "Package {.pkg rio} is required for file import during sync.",
      "i" = "Install with {.code install.packages(\"rio\")}"
    ))
  }
  invisible(TRUE)
}


#' Import a file to data frame via rio
#' @noRd
.datom_import_file <- function(file, format) {
  fmt <- tolower(format)

  # Allowlist gate: refuse before touching the file at all.
  if (!fmt %in% .datom_import_formats) {
    recourse <- .datom_import_format_recourse()
    cli::cli_abort(c(
      "Cannot import {.file {file}}: format {.val {format}} is not a supported datom ingestion format.",
      "i" = recourse[1],
      "i" = recourse[2]
    ))
  }

  # Parquet goes through arrow directly (more reliable than rio for parquet)
  if (fmt == "parquet") {
    return(arrow::read_parquet(file))
  }

  data <- rio::import(file)

  if (!is.data.frame(data)) {
    cli::cli_abort("Imported file {.path {file}} did not produce a data frame.")
  }

  data
}


