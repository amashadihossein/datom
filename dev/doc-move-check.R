# List the lines a docs change removed from a file that do not reappear,
# whole, in any file the change added or edited.
#
#   Rscript dev/doc-move-check.R <old-commit> <file> [<new-commit>]
#
# Run from the repo folder. Compares <file> at <old-commit> with <new-commit>
# (default: the working tree). A removed line counts as kept if the same line,
# trimmed of surrounding spaces, is in any file that differs between the two
# (including <file> itself). Blank lines and lines of only markdown punctuation
# are ignored. What is left was reworded or dropped; name each in the commit
# message. Written for the modular-cleanup spec (design section 6.1).

main <- function(args) {
  if (length(args) < 2 || length(args) > 3) {
    stop("usage: Rscript dev/doc-move-check.R <old-commit> <file> [<new-commit>]")
  }
  old <- args[1]
  file <- args[2]
  new <- if (length(args) == 3) args[3] else NA_character_

  git <- function(...) system2("git", c(...), stdout = TRUE)
  at <- function(rev, path) {
    if (is.na(rev)) return(if (file.exists(path)) readLines(path, warn = FALSE) else character())
    out <- suppressWarnings(system2("git", c("show", paste0(rev, ":", path)), stdout = TRUE, stderr = FALSE))
    if (!is.null(attr(out, "status"))) character() else out
  }
  changed <- if (is.na(new)) {
    unique(c(git("diff", "--name-only", old), git("ls-files", "--others", "--exclude-standard")))
  } else {
    git("diff", "--name-only", old, new)
  }

  norm <- function(x) trimws(x)
  keep_line <- function(x) nzchar(x) & !grepl("^[-*#>|`~ ]*$", x)

  before <- norm(at(old, file))
  after_self <- norm(at(new, file))
  removed <- unique(setdiff(before[keep_line(before)], after_self))
  pool <- unique(unlist(lapply(changed, function(p) norm(at(new, p)))))
  missing <- setdiff(removed, pool)

  cat(sprintf("%s: %d lines removed since %s; %d found elsewhere; %d not found:\n",
              file, length(removed), old, length(removed) - length(missing), length(missing)))
  if (length(missing)) cat(paste0("  ", missing), sep = "\n")
  invisible(missing)
}

if (sys.nframe() == 0L) main(commandArgs(trailingOnly = TRUE))
