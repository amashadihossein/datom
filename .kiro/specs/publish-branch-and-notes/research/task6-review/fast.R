# The faster rule under a test name (fast_files_at_risk), for the two check scripts.
# Same logic as fast-files-at-risk.R. To run them: put this file and R/repo-switch.R
# from 54cdce2 in one folder and pass that folder.
# Same rule as .datom_switch_files_at_risk(), linear in the number of files:
# the prefix tests become set lookups on parent folders.
.parents <- function(p) {               # "a/b/c" -> c("a", "a/b")
  parts <- strsplit(p, "/", fixed = TRUE)[[1L]]
  if (length(parts) < 2L) return(character())
  vapply(seq_len(length(parts) - 1L), function(i) paste(parts[seq_len(i)], collapse = "/"), "")
}
fast_files_at_risk <- function(repo, target_sha) {
  st <- git2r::status(repo, staged = TRUE, unstaged = TRUE, untracked = TRUE, ignored = TRUE)
  reported <- unique(sub("/$", "", unlist(st, use.names = FALSE)))
  if (length(reported) == 0L) return(character())
  head_blobs <- .datom_tree_blobs(git2r::tree(git2r::revparse_single(repo, "HEAD")))
  target_blobs <- .datom_tree_blobs(git2r::tree(git2r::lookup(repo, target_sha)))
  target_paths <- names(target_blobs)
  target_dirs <- unique(unlist(lapply(target_paths, .parents)))   # every folder the target has
  root <- git2r::workdir(repo)
  files <- unique(unlist(lapply(reported, function(p) {
    full <- fs::path(root, p)
    if (!fs::dir_exists(full)) return(p)
    # A wholly untracked or ignored folder: a file in it can be at risk only if the
    # target has the folder as a file or a folder, or a parent of it as a file.
    if (!(p %in% target_paths || p %in% target_dirs || any(.parents(p) %in% target_paths))) {
      return(character())
    }
    as.character(fs::path_rel(fs::dir_ls(full, recurse = TRUE, all = TRUE, type = "file"), root))
  })))
  at_risk <- vapply(files, function(f) {
    !identical(unname(head_blobs[f]), unname(target_blobs[f])) ||
      f %in% target_dirs ||                       # the target has a path under f
      any(.parents(f) %in% target_paths)          # the target has a parent of f as a file
  }, logical(1))
  sort(files[at_risk])
}
