suppressMessages(pkgload::load_all(quiet = TRUE))
ns <- asNamespace("datom")
# Two copies of the same function text, parsed at different "files"/lines
src1 <- "f <- function(x) {\n  # a comment\n  x + 1\n}"
src2 <- "\n\n\nf <- function(x) {\n  # a comment\n  x + 1\n}"
src3 <- "f <- function(x) {\n  # an edited comment\n  x + 1\n}"
e1 <- new.env(); e2 <- new.env(); e3 <- new.env()
eval(parse(text = src1, keep.source = TRUE, srcfile = srcfilecopy("a.R", src1)), e1)
eval(parse(text = src2, keep.source = TRUE, srcfile = srcfilecopy("b.R", src2)), e2)
eval(parse(text = src3, keep.source = TRUE, srcfile = srcfilecopy("a.R", src3)), e3)
environment(e2$f) <- environment(e1$f) <- environment(e3$f) <- globalenv()
cat("identical(), moved to another file and line:", identical(e1$f, e2$f), "\n")
cat("identical(), comment edited inside the body:", identical(e1$f, e3$f), "\n")
cat("identical(ignore.srcref = FALSE), moved:", identical(e1$f, e2$f, ignore.srcref = FALSE), "\n")
cat("serialize() equal, moved:", identical(serialize(e1$f, NULL), serialize(e2$f, NULL)), "\n")
nonfun <- Filter(function(n) !is.function(get(n, ns)), ls(ns, all.names = TRUE))
cat("non-function objects in the namespace:\n")
for (n in nonfun) cat("  ", n, ":", class(get(n, ns))[1], "\n")
