# Word-level companion to dev/doc-move-check.R, for cuts that start or end
# mid-line: every run of words deleted from a file (git diff --word-diff) must
# appear, with whitespace normalised, in one of the destination files.
#   Rscript .kiro/specs/modular-cleanup/research/word-move-check.R <old-commit> <file> <dest>...
args <- commandArgs(trailingOnly = TRUE)
old <- args[1]
file <- args[2]
dests <- args[-(1:2)]
squash <- function(x) gsub("\\s+", " ", trimws(x))
diff <- system2("git", c("diff", "--word-diff=porcelain", "--unified=0", old, "--", file), stdout = TRUE)
deleted <- squash(sub("^-", "", grep("^-[^-]", diff, value = TRUE)))
deleted <- deleted[nchar(deleted) >= 12]
pool <- squash(paste(unlist(lapply(dests, readLines, warn = FALSE)), collapse = " "))
missing <- deleted[!vapply(deleted, function(d) grepl(d, pool, fixed = TRUE), logical(1))]
cat(sprintf("%s: %d deleted word runs (12+ characters); %d found in %s; %d not found:\n",
            file, length(deleted), length(deleted) - length(missing),
            paste(dests, collapse = ", "), length(missing)))
if (length(missing)) cat(paste0("  ", missing), sep = "\n")
