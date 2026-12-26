#' Push to Remote
#'
#' Pulls first ([.datom_git_pull()], which stops on a merge conflict or when it
#' cannot bring the clone up to date), then pushes.
#'
#' **A push git refuses because the remote holds commits the clone lacks says
#' so**, and names `datom_pull(conn)` as the way out, instead of the credentials
#' advice other push failures get. The pull just before the push normally rules
#' this out; it remains on a branch with no upstream, where the pull merges
#' nothing, and in the seconds between the pull and the push. With no upstream
#' the message first says how to set one, because `datom_pull()` merges nothing
#' until there is one. libgit2 says "non-fastforwardable" when it has fetched the
#' remote's commit and "not present locally" when it has not, so both are
#' matched.
#'
#' @param path Repository path.
#' @param pat GitHub personal access token. Passed directly to
#'   `.datom_git_credentials()`. NULL means unauthenticated.
#' @param pull_first Pull before pushing (default). Callers that know the
#'   remote is empty (the first push, a wiped remote) pass `FALSE`.
#' @return Invisibly, `TRUE` when the pull before the push moved HEAD (it
#'   brought in commits the clone lacked), `FALSE` otherwise. A write uses it to
#'   decide whether the manifest it uploads may name a teammate's version that
#'   storage does not hold yet ([.datom_publish_artifacts()]).
#' @keywords internal
.datom_git_push <- function(path, pat = NULL, pull_first = TRUE) {
  .datom_check_git2r()

  pulled_in <- FALSE
  if (isTRUE(pull_first)) pulled_in <- .datom_git_pull(path, pat = pat)

  .datom_check_git2r()

  repo <- git2r::repository(path)
  remote_name <- git2r::remotes(repo)[[1L]]
  branch_name <- .datom_git_branch(path)
  remote_url <- git2r::remote_url(repo, remote_name)
  cred <- .datom_git_credentials(remote_url, pat = pat)

  # Push
  tryCatch(
    git2r::push(repo, name = remote_name, refspec = glue::glue("refs/heads/{branch_name}"),
                credentials = cred),
    error = function(e) {
      if (grepl("non-fastforwardable|not present locally", conditionMessage(e))) {
        .datom_stop_push_rejected(repo, remote_name, branch_name, e)
      }
      cli::cli_abort(c(
        "Failed to push to remote {.val {remote_name}}.",
        "x" = "{conditionMessage(e)}",
        "i" = "Check your credentials and remote access."
      ))
    }
  )
  if (!.datom_push_taken(repo, remote_name, branch_name, cred)) {
    .datom_stop_push_not_allowed(remote_name, branch_name)
  }

  # git2r::push() does not set upstream tracking. Without it, .datom_git_pull()
  # merges nothing and .datom_git_ahead() cannot count (their
  # branch_get_upstream() is NULL), so on the initializing developer's machine
  # datom_pull() silently does nothing and every write pushes before it checks.
  # Set upstream after a successful push. Fetch first so the remote-tracking ref
  # exists. Any failure here is warn-only -- it must not fail the push that
  # already succeeded.
  upstream <- tryCatch(
    git2r::branch_get_upstream(git2r::repository_head(repo)),
    error = function(e) NULL
  )
  if (is.null(upstream)) {
    tryCatch({
      git2r::fetch(repo, name = remote_name, credentials = cred)
      git2r::branch_set_upstream(
        git2r::repository_head(repo),
        paste0(remote_name, "/", branch_name)
      )
    }, error = function(e) {
      cli::cli_warn(c(
        "Pushed to {.val {remote_name}} but could not set upstream tracking.",
        "i" = "Underlying error: {conditionMessage(e)}",
        "i" = "Set it manually with {.code git branch --set-upstream-to}."
      ))
    })
  }

  invisible(isTRUE(pulled_in))
}

#' Pull from Remote (Fetch, and Merge Only When Behind)
#'
#' The pull every write makes before it writes to the git remote or to storage
#' (no command writes there before it has pulled), and the one [datom_pull()],
#' the push commands and the migration pull make. Owned by the commands, not by
#' heal: removing heal would leave it in place.
#'
#' In order:
#'
#' 1. **The merge check** ([.datom_check_merge()]): a merge in progress stops
#'    the command before anything changes, unless it is one datom can finish
#'    (only the manifest left in conflict), which it then finishes.
#' 2. **Fetch.** A failure stops the command with a message saying the remote
#'    could not be reached; nothing has changed.
#' 3. **Merge only if the clone is behind**: HEAD does not contain the upstream
#'    tip just fetched. A clone level with the remote, or ahead of it, merges
#'    nothing. With no upstream branch nothing is merged, as before: a new code
#'    branch never has one, and on the project's branch heal pushes before it
#'    publishes, which git refuses when the clone is behind.
#' 4. **A conflict only in `.datom/manifest.json` is resolved**
#'    ([.datom_resolve_manifest_conflict()]): every write rewrites the
#'    manifest's timestamp and summary, so two clones writing different
#'    artifacts conflict there and nowhere else. The manifest is derived from
#'    the artifacts' own files, so it is rebuilt from them and the merge
#'    committed. Any other conflict stops the command, leaving the merge in
#'    progress, with the merge check's message (it lists the conflicted files
#'    and says how to finish).
#' 5. **It confirms it caught up**: HEAD must contain the tip. git2r's merge
#'    silently does nothing when the user's own uncommitted or untracked files
#'    are in the way of the incoming commits -- no error, no `MERGE_HEAD`, and
#'    `conflicts = NULL` in its result -- so this is decided by commit, never by
#'    `git2r::merge()`'s return fields. Otherwise it stops with the
#'    `git stash -u` recipe.
#'
#' Whether HEAD moved is returned for [.datom_pull_before_write()], which runs
#' the format check on every artifact after a merge. A fast-forward counts:
#' git2r returns `sha = NA` for one, so its return fields cannot say.
#'
#' **Every stop here says "Nothing was published."** It is true wherever the
#' pull runs: at a command's start, and inside a write's push, which comes
#' before anything readers follow is published. (A write's data file may already
#' be in storage by then; it is named by nothing, and a re-run reuses it.)
#'
#' @param path Repository path.
#' @param pat GitHub personal access token. Passed directly to
#'   `.datom_git_credentials()`. NULL means unauthenticated.
#' @param finish_merge See [datom_pull()]; passed to the merge check.
#' @return Invisibly, `TRUE` when HEAD moved (a merge or a fast-forward),
#'   `FALSE` otherwise.
#' @keywords internal
.datom_git_pull <- function(path, pat = NULL, finish_merge = FALSE) {
  .datom_check_git2r()

  repo <- tryCatch(
    git2r::repository(path),
    error = function(e) {
      cli::cli_abort("Not a git repository: {.path {path}}")
    }
  )

  # Before the fetch: a merge in progress is the user's or an interrupted pull's,
  # and nothing below may touch the clone while it lasts.
  .datom_check_merge(path, finish_merge = finish_merge)

  remotes <- git2r::remotes(repo)
  if (length(remotes) == 0L) {
    cli::cli_abort(c(
      "No remote configured.",
      "i" = "Add a remote with {.code git remote add origin <url>}"
    ))
  }

  # A floor edit a stopped write left uncommitted, put back so a teammate's
  # change to project.yaml can merge and the re-run commits the floor itself.
  # After the merge check: nothing may touch the clone during a merge, and a
  # conflicted project.yaml must give the merge message, not a parse failure.
  # After the remote check, so a pull that cannot run changes nothing; before
  # the fetch.
  .datom_reset_floor_leftover(path)

  remote_name <- remotes[[1L]]
  remote_url <- git2r::remote_url(repo, remote_name)
  cred <- .datom_git_credentials(remote_url, pat = pat)

  # Acted on outside the handler, so the stop is raised from this function.
  fetched <- tryCatch(
    {
      git2r::fetch(repo, name = remote_name, credentials = cred)
      NULL
    },
    error = function(e) e
  )
  if (!is.null(fetched)) .datom_stop_fetch_failed(remote_name, fetched)

  upstream_ref <- tryCatch(
    git2r::branch_get_upstream(git2r::repository_head(repo)),
    error = function(e) NULL
  )
  if (is.null(upstream_ref)) return(invisible(FALSE))

  tip <- git2r::branch_target(upstream_ref)
  head_before <- .datom_git_head_sha(repo)

  # Level with the remote or ahead of it: nothing to merge, so no merge runs.
  if (.datom_git_contains(repo, head_before, tip)) return(invisible(FALSE))

  merge_result <- .datom_git_merge_upstream(repo, upstream_ref)

  if (isTRUE(merge_result$conflicts)) {
    if (identical(.datom_git_conflicted(repo), ".datom/manifest.json")) {
      .datom_resolve_manifest_conflict(path)
    } else {
      .datom_stop_merge_conflict(path)
    }
  }

  # Decided by commit: merge() returns conflicts = NULL both when it succeeded
  # and when the user's files stopped it from doing anything.
  head_after <- .datom_git_head_sha(repo)
  if (!.datom_git_contains(repo, head_after, tip)) {
    .datom_stop_pull_blocked(path)
  }

  invisible(!identical(head_before, head_after))
}

#' Stop When the Pull Could Not Catch Up
#'
#' Local changes are in the way of the commits the pull brings in. Which way
#' out the message gives depends on whose changes they are, and only datom's
#' own files are looked at, and only on this rare path:
#'
#' - **datom's own uncommitted files** (an unfinished write): the message names
#'   the artifact and says to re-run that write, which puts its files back and
#'   finishes, or `datom_validate(fix = TRUE)`. The stash recipe would be wrong
#'   here: `git stash pop` brings the write's manifest row back on top of the
#'   incoming manifest and leaves conflict markers in `.datom/manifest.json`,
#'   which only hand-merging datom's JSON clears (traced).
#'   The artifacts are told apart as heal's reset tells them apart
#'   ([.datom_unfinished_owners()]), so both name the same ones. If the user's
#'   own files are in the way too, the re-run's own pull stops next with the
#'   stash recipe.
#' - **Only the user's own files**: the `git stash -u` recipe, traced: `-u`,
#'   because a plain `git stash` leaves an untracked file in the way; and
#'   "resolve anything `git stash pop` reports", because pop can report a
#'   conflict or refuse to restore an untracked file, keeping the stash, and a
#'   set write listing such a file in `include_paths` would otherwise commit
#'   conflict markers. The files are not named: that would mean comparing the
#'   clone's changes with what the incoming commits touch, for a rare case, and
#'   the recipe works without knowing which file blocks.
#'
#' @param path Repository path, to look for datom's own uncommitted files.
#' @return Does not return.
#' @keywords internal
.datom_stop_pull_blocked <- function(path) {
  clone <- list(path = path)
  unfinished <- .datom_unfinished_files(clone)
  if (length(unfinished) > 0L) {
    .datom_stop_unfinished_work(
      .datom_uncommitted_items(.datom_unfinished_owners(clone, unfinished)),
      lead = "Could not bring the clone up to date: local changes are in the \\
              way of the incoming commits, among them unfinished work this \\
              command does not finish.",
      class = "datom_pull_blocked"
    )
  }

  cli::cli_abort(
    c(
      "Could not bring the clone up to date: local changes are in the way of \\
       the incoming commits (see {.code git status}).",
      "i" = "Nothing was published.",
      "i" = "Set them aside with {.code git stash -u}, run \\
             {.code datom_pull(conn)}, bring them back with \\
             {.code git stash pop}, resolve anything {.code git stash pop} \\
             reports, then re-run."
    ),
    class = "datom_pull_blocked"
  )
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
