# datom_repo_switch(): move the clone to another git branch.
#
# Exists because the publish-branch rule (#156) refuses a write off the
# publish branch, and datom never tells a user to run git: the way back onto the
# publish branch has to be a datom command. It adds no policy about who branches
# or when; that belongs to the layer above.
#
# It records nothing of its own (which branch a clone is on is read from git
# each time), fetches nothing and pulls nothing. Every refusal comes before the
# checkout, the only step that changes anything.

#' Switch the Project's Clone to Another Branch
#'
#' Moves the clone at `conn$path` to `branch`, as `git switch` would, and
#' changes nothing else. Storage is written only from a project's publish
#' branch (recorded at [datom_init_repo()]), so this is how you get back onto it
#' after a refusal, or onto a branch to work on code.
#'
#' The branch can be one the clone already has; one it knows only on the
#' remote, from its last [datom_clone()] or [datom_pull()], which becomes a local
#' branch tracking it; or, with `create = TRUE`, a new branch from the current
#' commit. Nothing is fetched or pulled: run [datom_pull()] first for a branch
#' pushed since then, or for the newest commits.
#'
#' Changes that do not clash with the other branch come along, as in git. The
#' switch refuses, changing nothing, when it would change or remove any file
#' whose current content is not committed on this branch: an uncommitted change
#' to a file the two branches hold differently, or an untracked or ignored file
#' (such as one in `input_files/`) where the other branch has that path, a
#' folder of that name, or a file in its place. git would overwrite an ignored
#' file silently; datom does not.
#'
#' It also refuses while a merge is in progress, for a branch checked out in
#' another working folder of the same clone, for a name that is not a valid
#' branch name, for `create = TRUE` with a name that exists, and on a branch with
#' no commits yet. It works from a detached HEAD.
#'
#' @param conn A `datom_conn` object with `role = "developer"` and a local repo
#'   path (`conn$path`). The same connection keeps working after the switch.
#' @param branch Name of the branch to switch to.
#' @param create If `TRUE`, create `branch` from the current commit. A name
#'   that exists, here or on the remote, is refused, so a typo never becomes a
#'   branch and a new branch never turns out to be an old one.
#' @return `conn`, invisibly.
#' @export
#' @seealso [datom_pull()], [datom_repo_commit()], [datom_repo_push()]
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
#'   # Work on code on a branch; writes to storage are refused there.
#'   datom_repo_switch(conn, "experiment", create = TRUE)
#'
#'   # Back to the publish branch to write.
#'   datom_repo_switch(conn, "main")
#'   datom_write(conn, data = datom_example_data("dm"), name = "dm")
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_repo_switch <- function(conn, branch, create = FALSE) {
  .datom_check_git2r()
  .datom_check_git_verb_conn(conn, "datom_repo_switch")
  if (!isTRUE(create) && !identical(create, FALSE)) {
    cli::cli_abort("{.arg create} must be {.code TRUE} or {.code FALSE}.")
  }
  .datom_check_branch_name(branch, "branch")
  repo <- git2r::repository(conn$path)

  if (fs::file_exists(fs::path(repo$path, "MERGE_HEAD"))) {
    cli::cli_abort(
      c(
        "A merge is in progress in this clone, so it cannot switch branches.",
        "i" = "Finish it with {.code datom_pull(conn, finish_merge = TRUE)}, then switch."
      ),
      class = "datom_merge_in_progress"
    )
  }

  # HEAD is read here, not through .datom_git_branch(), which refuses the
  # detached HEAD this command exists to get out of.
  detached <- git2r::is_detached(repo)
  head_ref <- if (detached) NULL else git2r::repository_head(repo)
  if (.datom_git_has_no_refs(repo) || (!detached && is.null(head_ref))) {
    .datom_stop_branch_no_commits()
  }
  current <- if (detached) NULL else head_ref$name

  local <- branch %in% names(git2r::branches(repo, flags = "local"))
  remote_ref <- paste0(git2r::remotes(repo), "/", branch)
  remote_ref <- remote_ref[remote_ref %in% names(git2r::branches(repo, flags = "remote"))]
  on_remote <- length(remote_ref) > 0L
  shown <- encodeString(branch, quote = "\"")

  if (isTRUE(create) && (local || on_remote)) {
    where <- if (local) "in this clone" else "on the remote"
    cli::cli_abort(
      c(
        "A branch {.val {branch}} already exists {where}.",
        "i" = "To switch to it, drop {.code create = TRUE}: \\
               {.code {paste0('datom_repo_switch(conn, ', shown, ')')}}."
      ),
      class = "datom_branch_exists"
    )
  }
  if (identical(current, branch)) {
    cli::cli_alert_info("Already on {.val {branch}}.")
    return(invisible(conn))
  }
  if (!isTRUE(create) && !local && !on_remote) {
    cli::cli_abort(
      c(
        "No branch {.val {branch}} in this clone or on its remote.",
        "i" = "To create it from the current commit, add {.code create = TRUE}.",
        "i" = "If a teammate pushed it recently, run {.code datom_pull(conn)} first."
      ),
      class = "datom_branch_not_found"
    )
  }
  if (branch %in% .datom_branches_in_other_worktrees(repo)) {
    cli::cli_abort(
      c(
        "Branch {.val {branch}} is checked out in another working folder of this clone.",
        "i" = "A branch can be checked out in one folder at a time. Work on it there, \\
               or switch that folder to another branch first."
      ),
      class = "datom_branch_in_worktree"
    )
  }

  if (!isTRUE(create)) {
    target <- if (local) {
      git2r::branches(repo, flags = "local")[[branch]]
    } else {
      git2r::branches(repo, flags = "remote")[[remote_ref[[1L]]]]
    }
    at_risk <- .datom_switch_files_at_risk(repo, git2r::branch_target(target))
    if (length(at_risk) > 0L) .datom_stop_switch_would_overwrite(branch, at_risk)
  }

  if (isTRUE(create)) {
    # From the HEAD commit itself: git2r's own create = TRUE looks up the current
    # branch, which a detached HEAD does not have.
    git2r::branch_create(git2r::revparse_single(repo, "HEAD"), branch)
  }
  git2r::checkout(repo, branch)
  if (isTRUE(create)) {
    cli::cli_alert_success("Switched to a new branch {.val {branch}}.")
  } else {
    cli::cli_alert_success("Switched to {.val {branch}}.")
  }
  invisible(conn)
}

#' Files a Switch Would Change or Remove Though They Are Not Committed Here
#'
#' One rule, checked before the checkout: a file whose current content is not
#' committed on this branch is at risk when the switch would change or remove
#' it. That is a path whose blob differs between the HEAD tree and the target
#' tree (an uncommitted change to a file the branches hold differently, or an
#' untracked or ignored file the target tracks), or, compared by prefix both
#' ways, a path the target has as a parent file or as a folder (decision 32).
#' Ignored files count, though git would overwrite them silently: datom ignores
#' `input_files/`, where users keep source data.
#'
#' **Untracked and ignored files are also compared ignoring case** (decision
#' 37): on a case-insensitive disk (macOS and Windows by default) a target path
#' `input_files/mine.csv` lands on the user's `input_files/Mine.csv`. Tracked
#' files keep the exact comparison. On a case-sensitive disk this can only add a
#' refusal for a case-only clash.
#'
#' `git2r::status()` reports a wholly untracked or ignored folder as the folder.
#' Such a folder is expanded to its files only when the target could touch one
#' of them (it has that path as a file or a folder, or a parent of it as a file),
#' so a large folder the target never touches (`renv/library/`) costs nothing;
#' the prefix tests are set lookups on parent folders, built once.
#'
#' @param repo A `git2r::repository` handle.
#' @param target_sha The commit the switch would check out.
#' @return Repo-relative paths at risk, sorted; empty when none.
#' @keywords internal
.datom_switch_files_at_risk <- function(repo, target_sha) {
  st <- git2r::status(repo, staged = TRUE, unstaged = TRUE, untracked = TRUE,
                      ignored = TRUE)
  reported <- unique(sub("/$", "", unlist(st, use.names = FALSE)))
  if (length(reported) == 0L) return(character())
  loose_reported <- unique(sub("/$", "", unlist(st[c("untracked", "ignored")], use.names = FALSE)))
  head_blobs <- .datom_tree_blobs(git2r::tree(git2r::revparse_single(repo, "HEAD")))
  target_blobs <- .datom_tree_blobs(git2r::tree(git2r::lookup(repo, target_sha)))
  target_paths <- names(target_blobs)
  target_dirs <- unique(unlist(lapply(target_paths, .datom_path_parents)))
  lower_paths <- tolower(target_paths)
  lower_dirs <- tolower(target_dirs)

  # Does the target hold `p` as a file or a folder, or a parent of `p` as a
  # file? Ignoring case when `loose`.
  touches <- function(p, loose) {
    parents <- .datom_path_parents(p)
    p %in% target_paths || p %in% target_dirs || any(parents %in% target_paths) ||
      (loose && (tolower(p) %in% lower_paths || tolower(p) %in% lower_dirs ||
                   any(tolower(parents) %in% lower_paths)))
  }

  root <- git2r::workdir(repo)
  expanded <- lapply(reported, function(p) {
    loose <- p %in% loose_reported
    full <- fs::path(root, p)
    if (!fs::dir_exists(full)) return(list(files = p, loose = loose))
    if (!touches(p, loose)) return(list(files = character(), loose = loose))
    inside <- fs::dir_ls(full, recurse = TRUE, all = TRUE, type = "file")
    list(files = as.character(fs::path_rel(inside, root)), loose = loose)
  })
  files <- unlist(lapply(expanded, `[[`, "files"))
  loose <- unlist(lapply(expanded, function(e) rep(e$loose, length(e$files))))
  keep <- !duplicated(files)
  files <- files[keep]
  loose <- loose[keep]

  at_risk <- vapply(seq_along(files), function(i) {
    f <- files[[i]]
    !identical(unname(head_blobs[f]), unname(target_blobs[f])) ||
      f %in% target_dirs ||                              # the target has a path under f
      any(.datom_path_parents(f) %in% target_paths) ||   # the target has a parent of f as a file
      (loose[[i]] && touches(f, TRUE))                   # the same, ignoring case
  }, logical(1))
  sort(files[at_risk])
}

#' The Parent Folders of a Repo-Relative Path
#'
#' @param p A path such as `"a/b/c"`.
#' @return Its parents, shortest first (`c("a", "a/b")`); empty for a top-level
#'   path.
#' @keywords internal
.datom_path_parents <- function(p) {
  parts <- strsplit(p, "/", fixed = TRUE)[[1L]]
  if (length(parts) < 2L) return(character())
  vapply(seq_len(length(parts) - 1L), function(i) paste(parts[seq_len(i)], collapse = "/"), "")
}

#' Every File in a Tree, by Path, with Its Blob
#'
#' @param tree A `git2r` tree.
#' @return A named character vector, repo-relative path to blob SHA.
#' @keywords internal
.datom_tree_blobs <- function(tree) {
  entries <- git2r::ls_tree(tree, recursive = TRUE)
  entries <- entries[entries$type == "blob", , drop = FALSE]
  stats::setNames(entries$sha, paste0(entries$path, entries$name))
}

#' Branches Checked Out in the Clone's Other Working Folders
#'
#' git keeps a linked worktree's git dir at `<common>/worktrees/<name>/`, with a
#' `commondir` file naming the common git dir; the main clone's git dir is the
#' common dir. So from either side: find the common dir, then read
#' `<common>/HEAD` and every `<common>/worktrees/*/HEAD`, except the clone's own.
#' git2r has no worktree call. A detached HEAD names no branch and is skipped.
#'
#' @param repo A `git2r::repository` handle.
#' @return Branch names, possibly empty.
#' @keywords internal
.datom_branches_in_other_worktrees <- function(repo) {
  own <- normalizePath(repo$path, mustWork = TRUE)
  commondir <- file.path(own, "commondir")
  common <- if (file.exists(commondir)) {
    normalizePath(file.path(own, readLines(commondir, n = 1L, warn = FALSE)), mustWork = TRUE)
  } else {
    own
  }
  heads <- c(file.path(common, "HEAD"), Sys.glob(file.path(common, "worktrees", "*", "HEAD")))
  heads <- heads[normalizePath(dirname(heads), mustWork = FALSE) != own]
  refs <- vapply(heads, function(h) readLines(h, n = 1L, warn = FALSE)[1L], character(1))
  refs <- refs[!is.na(refs) & startsWith(refs, "ref: refs/heads/")]
  unname(sub("^ref: refs/heads/", "", refs))
}

#' Stop: the Switch Would Change Files Not Committed Here
#'
#' @param branch The branch asked for.
#' @param files The files at risk ([.datom_switch_files_at_risk()]).
#' @keywords internal
.datom_stop_switch_would_overwrite <- function(branch, files) {
  n <- length(files)
  shown <- utils::head(files, 10L)
  lines <- vapply(shown, function(f) {
    f <- .datom_readable(f)
    cli::format_inline("{.file {f}}")
  }, "")
  bullets <- stats::setNames(.datom_cli_literal(lines), rep("*", length(shown)))
  more <- if (n > 10L) c("*" = paste0("... and ", n - 10L, " more")) else character()
  cli::cli_abort(
    c(
      "Switching to {.val {branch}} would change or remove {n} file{?s} not committed on \\
       this branch, so the clone was left as it is:",
      bullets, more,
      "i" = "Commit them with {.fn datom_repo_commit}, or move them out of the project \\
             folder, then switch."
    ),
    class = "datom_switch_would_overwrite",
    files = files
  )
}
