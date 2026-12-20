# For a TRACKED file, is a file-on-one-branch / folder-on-the-other path already in the diff of
# the two trees? (Second review of the design at 393b524: the claim that design 6.3's first row
# needs no prefix form.) Result on git2r 0.36.2: yes, both `a` and `d/f` are in the diff.
# Run: Rscript .kiro/specs/publish-branch-and-notes/research/probe-tracked-prefix.R

suppressMessages(library(git2r))
tmp <- tempfile("tp-"); dir.create(tmp)
p <- file.path(tmp, "r"); dir.create(p); r <- init(p, branch = "main")
config(r, user.name = "p", user.email = "p@x")
# main tracks file `a` and folder `d/f`; feature has folder `a/x` and file `d`.
writeLines("a on main", file.path(p, "a")); dir.create(file.path(p, "d")); writeLines("f", file.path(p, "d", "f"))
add(r, c("a", "d/f")); invisible(commit(r, "main"))
branch_create(last_commit(r), "feature"); checkout(r, "feature")
rm_file(r, c("a", "d/f"))
unlink(file.path(p, "d"), recursive = TRUE); dir.create(file.path(p, "a")); writeLines("x", file.path(p, "a", "x")); writeLines("d file", file.path(p, "d"))
add(r, c("a/x", "d")); invisible(commit(r, "feature"))
checkout(r, "main")
head_tree <- tree(last_commit(r))
tgt_tree <- tree(lookup(r, branch_target(branches(r, flags = "local")[["feature"]])))
dd <- diff(head_tree, tgt_tree)
changed <- unique(unlist(lapply(dd$files, function(f) c(f$old_file, f$new_file))))
cat("paths differing between trees:", paste(sort(changed), collapse = ", "), "\n")
cat("tracked `a` in the diff:", "a" %in% changed, "| tracked `d/f` in the diff:", "d/f" %in% changed, "\n")
unlink(tmp, recursive = TRUE)
