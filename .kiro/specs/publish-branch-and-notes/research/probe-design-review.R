# Probes behind the review of the publish-branch-and-notes design (91b8a41).
# Run: Rscript probe-design-review.R   (needs git2r and jsonlite; git on PATH for case 4)
# Run first on R 4.3.3, git2r 0.33.0, libgit2 1.7.2, with LC_ALL=C.UTF-8 and LC_ALL=C.

suppressMessages(library(git2r))
cat("R", as.character(getRversion()), "| git2r", as.character(packageVersion("git2r")),
    "| libgit2", paste(unlist(libgit2_version()), collapse = "."),
    "| LC_CTYPE", Sys.getlocale("LC_CTYPE"), "\n\n")
tmp <- tempfile("review-"); dir.create(tmp)
try_out <- function(expr) tryCatch(encodeString(force(expr)),
  error = function(e) paste("ERROR:", gsub("\n", " ", conditionMessage(e))),
  warning = function(w) paste("WARNING:", gsub("\n", " ", conditionMessage(w))))

# 1. The design's cleaning pattern (section 7.1) on a plain-ASCII note.
design_pat <- "[\\p{Cc}\\x{202A}-\\x{202E}\\x{2066}-\\x{2069}]"
u_pat      <- "[\\p{Cc}\u202A-\u202E\u2066-\u2069]"   # same set, written with R's \u escapes
for (x in list("plain ascii note", "tab\there", enc2utf8("caf\u00e9 \u202Eevil \u009b31m"))) {
  cat(sprintf("1. %-22s design: %-60s \\u: %s\n", encodeString(x),
              substr(try_out(gsub(design_pat, " ", x, perl = TRUE)), 1, 60),
              try_out(gsub(u_pat, " ", x, perl = TRUE))))
}

# 2. JSON array or object, once parsed with simplifyVector = FALSE (as datom's readers do).
p <- function(s) jsonlite::fromJSON(s, simplifyVector = FALSE)
for (s in c('[{"text":"a"}]', '{"k":{"text":"a"}}', '[]', '{}')) {
  x <- p(s)
  cat(sprintf("2. %-22s is.list=%-5s is.null(names)=%s\n", s, is.list(x), is.null(names(x))))
}

# 3. checkout() over an ignored file that the target branch tracks.
path <- file.path(tmp, "repo"); dir.create(path); r <- init(path, branch = "main")
config(r, user.name = "p", user.email = "p@example.com")
writeLines("input_files/", file.path(path, ".gitignore")); add(r, ".gitignore"); invisible(commit(r, "c1"))
branch_create(last_commit(r), "feature"); checkout(r, "feature")
dir.create(file.path(path, "input_files"))
writeLines("branch copy", file.path(path, "input_files", "a.csv"))
add(r, "input_files/a.csv", force = TRUE); invisible(commit(r, "tracked on feature"))
checkout(r, "main")
dir.create(file.path(path, "input_files"), showWarnings = FALSE)
writeLines("USER'S OWN DATA", file.path(path, "input_files", "a.csv"))
res <- tryCatch({ checkout(r, "feature"); "switched, no error" }, error = function(e) conditionMessage(e))
cat("3. checkout(repo, 'feature') with an ignored local copy:", res,
    "| file now reads:", readLines(file.path(path, "input_files", "a.csv")), "\n")
checkout(r, "main", force = TRUE)

# 4. From a linked worktree: where the other worktrees' HEAD files are.
branch_create(last_commit(r), "wtbranch")
wt <- file.path(tmp, "wt")
if (identical(system2("git", c("-C", path, "worktree", "add", "-q", wt, "wtbranch"),
                      stdout = FALSE, stderr = FALSE), 0L)) {
  rw <- repository(wt)
  cat("4. linked worktree: repo$path ends in", sub(".*/repo/", "repo/", rw$path),
      "| <repo$path>/worktrees exists:", dir.exists(file.path(rw$path, "worktrees")),
      "| commondir file:", readLines(file.path(rw$path, "commondir")), "\n")
  cat("   checkout(worktree, 'main') while the main worktree is on main:",
      tryCatch({ checkout(rw, "main"); "switched" }, error = function(e) gsub("\n", " ", conditionMessage(e))), "\n")
} else cat("4. skipped: git worktree add failed\n")

unlink(tmp, recursive = TRUE)
