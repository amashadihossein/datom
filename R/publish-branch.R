# The publish-branch rule (#156): storage is the record of one git branch, the
# publish branch, recorded at init as `publish_branch` in `.datom/project.yaml`.
# Every command that publishes from the clone to storage runs only while the
# clone is on it. Git has branches; storage has one current version per table
# or set, so a write from any other branch would replace the shared store's
# current documents, a branch that is behind would roll back other rows of the
# stored manifest, and a deleted branch would leave stored versions no commit on
# the main line explains.
#
# One helper decides it, so the private lanes of #166 (a write off the publish
# branch goes to that branch's own store) can replace the refusal in one place.
#
# Where it runs: inside the shared write check (`.datom_check_write_entry()`),
# after the writer floor; and called directly by the two repo commands that
# write storage without recording a version and by `datom_validate(fix = TRUE)`.
# Never from a pull: `datom_pull()`, its manifest-conflict step included, works
# on any branch and in a repo that records none.

#' Refuse Unless the Clone Is on the Recorded Publish Branch
#'
#' Reads `publish_branch` from the clone's `.datom/project.yaml` first, then the
#' current branch, so a repo that records no usable publish branch is told that
#' -- the more basic problem -- even on a detached HEAD.
#'
#' Run after [.datom_check_writer_floor()], which has already refused a
#' `project.yaml` that will not parse or declares a newer format; a repo needing
#' a newer datom is told to upgrade, not to switch branches.
#'
#' A connection with no clone (a reader) passes quietly, as the shared write
#' check does, so the clearer "needs the developer role" error comes later.
#'
#' @param conn A `datom_conn` object.
#' @param call The frame the refusal reports as its caller: the command that
#'   was refused.
#' @return Invisibly, the publish branch (`NULL` for a connection with no
#'   clone). Aborts with `datom_no_publish_branch`, `datom_not_publish_branch`,
#'   `datom_detached_head` or `datom_branch_no_commits`.
#' @keywords internal
.datom_check_publish_branch <- function(conn, call = rlang::caller_env()) {
  if (is.null(conn$path) || !nzchar(conn$path)) return(invisible(NULL))
  recorded <- .datom_recorded_publish_branch(conn$path)
  if (is.null(recorded$branch)) {
    .datom_stop_no_publish_branch(recorded$found, call)
  }
  current <- .datom_git_branch(conn$path, call = call, switch_to = recorded$branch)
  if (!identical(current, recorded$branch)) {
    .datom_stop_not_publish_branch(recorded$branch, current, call)
  }
  invisible(recorded$branch)
}

#' The Publish Branch a Clone Records
#'
#' A missing `.datom/project.yaml`, a missing key, and a value that is not a
#' valid branch name ([.datom_is_branch_name()]) all mean "no usable publish
#' branch": a missing key is never read as `"main"`.
#'
#' @param path The clone's root.
#' @return A list: `branch`, the name or `NULL` when unusable; `found`, what the
#'   file holds for the key (`NULL` when the file or the key is missing).
#' @keywords internal
.datom_recorded_publish_branch <- function(path) {
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) return(list(branch = NULL, found = NULL))
  value <- yaml::read_yaml(yaml_path)$publish_branch
  list(branch = if (.datom_is_branch_name(value)) value else NULL, found = value)
}

#' Stop: the Repo Records No Usable Publish Branch
#'
#' The repo predates the rule (datom before 0.3.0 records none), or the value
#' was edited by hand. Either way the ways out are the same, and neither is an
#' edit of the file: the release the project was made with still writes to it,
#' or a new project takes the tables.
#'
#' @param found What `project.yaml` holds for `publish_branch` (`NULL` for
#'   nothing).
#' @param call The command refused.
#' @keywords internal
.datom_stop_no_publish_branch <- function(found, call) {
  got <- if (is.null(found)) {
    "nothing"
  } else if (is.character(found) && length(found) == 1L) {
    cli::format_inline("{.val {found}}, not a valid branch name")
  } else {
    paste0(deparse1(found), ", not a branch name")
  }
  installed <- as.character(utils::packageVersion("datom"))
  cli::cli_abort(
    c(
      "{.file .datom/project.yaml} records no usable publish branch, so datom \\
       will not write to storage.",
      "x" = "Found: {got}.",
      "x" = "Installed datom is {installed}.",
      "i" = "A project created before datom 0.3.0 records none.",
      "i" = "To keep writing this project, install the datom release it was \\
             made with.",
      "i" = "Or create a new project with this release and write the tables \\
             into it; version history is not carried over."
    ),
    class = "datom_no_publish_branch",
    found = found,
    call = call
  )
}

#' Stop: the Clone Is on Another Branch
#'
#' @param publish_branch The recorded publish branch.
#' @param current_branch The branch the clone is on.
#' @param call The command refused.
#' @keywords internal
.datom_stop_not_publish_branch <- function(publish_branch, current_branch, call) {
  # encodeString(), so a name holding a quote (git allows `a"b`) gives valid R.
  advice <- paste0("datom_repo_switch(conn, ", encodeString(publish_branch, quote = "\""), ")")
  cli::cli_abort(
    c(
      "datom writes to storage only from this project's publish branch.",
      "x" = "This clone is on {.val {current_branch}}; the publish branch is \\
             {.val {publish_branch}}.",
      "i" = "Switch with {.code {advice}}, then run the command again."
    ),
    class = "datom_not_publish_branch",
    publish_branch = publish_branch,
    current_branch = current_branch,
    call = call
  )
}
