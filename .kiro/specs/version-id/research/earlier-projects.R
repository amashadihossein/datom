# Projects written by earlier builds, read by this one. Run from anywhere:
#
#   Rscript .kiro/specs/version-id/research/earlier-projects.R
#
# Part A: released datom 0.2.0 writes a product project (tables and a set); this
#         build reads and validates it, and its writes are refused.
# Part B: the dev build before this spec (4932cd9) leaves a write half done
#         (committed and pushed, metadata upload broken); this build finishes it
#         under its old id and then records the same content once.
#
# Each part writes in one child process and reads in another, so only one build
# is loaded at a time. 0.2.0 is installed into a throwaway library from CRAN
# (set DATOM_020_LIB to reuse one). Local storage and folder remotes only: no
# AWS and no GitHub.

script_path <- function() {
  file <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  normalizePath(sub("^--file=", "", file[[1L]]))
}

check <- function(label, ok) {
  cat(sprintf("CHECK %s: %s\n", if (isTRUE(ok)) "PASS" else "FAIL", label))
}

snapshot <- function(root) {
  files <- list.files(file.path(root, c("repo", "storage")), recursive = TRUE,
                      all.files = TRUE, full.names = TRUE)
  files <- files[!grepl("/\\.git/", files)]
  head <- git2r::revparse_single(
    git2r::repository(file.path(root, "repo")), "HEAD"
  )
  list(files = tools::md5sum(sort(files)), head = as.character(head$sha))
}

bare_remote <- function(root) {
  bare <- file.path(root, "remote.git")
  dir.create(bare, recursive = TRUE)
  git2r::init(bare, bare = TRUE)
  bare
}

data_of <- function(n) data.frame(id = seq_len(n))

# --- Part A: released 0.2.0 ----------------------------------------------------

write_020 <- function(root, lib) {
  library("datom", lib.loc = lib, character.only = TRUE)
  check("the writer is datom 0.2.0",
        identical(as.character(utils::packageVersion("datom")), "0.2.0"))
  # 0.2.0 makes a developer only when a token is given. It is never sent: the
  # remote is a folder.
  store <- datom::datom_store(
    data = datom::datom_store_local(file.path(root, "storage")),
    github_pat = "not-a-token", data_repo_url = bare_remote(root),
    validate = FALSE
  )
  repo <- file.path(root, "repo")
  datom::datom_init_repo(repo, "old020", store, mode = "product", set = "s")
  conn <- datom::datom_get_conn(repo, store)
  datom::datom_write(conn, data_of(3L), "dm",
                     metadata = list(note = "x", rate = 0.00125))
  datom::datom_write(conn, data_of(4L), "dm")
  version <- datom::datom_history(conn, "dm", short_hash = FALSE)$version[[1L]]
  datom::datom_write(conn, data_of(2L), "adsl",
                     parents = list(datom::datom_parent(conn, "dm", version)))
  datom::datom_write_set(conn, list(datom::datom_member(conn, "dm", version)))
}

read_020 <- function(root) {
  repo <- file.path(root, "repo")
  data_store <- datom_store_local(file.path(root, "storage"))
  store <- datom_store(data = data_store,
                       data_repo_url = file.path(root, "remote.git"))
  conn <- datom_get_conn(repo, store)
  check("opens as a developer", identical(conn$role, "developer"))

  for (name in c("dm", "adsl", "s")) {
    history <- datom_history(conn, name, short_hash = FALSE)
    doc <- jsonlite::read_json(file.path(repo, name, "metadata.json"))
    check(paste(name, "has no version_algo"), is.null(doc$version_algo))
    check(paste(name, "id computed here is the one 0.2.0 recorded"),
          identical(.datom_compute_metadata_sha(doc), history$version[[1L]]))
    commits <- .datom_git_commit_shas_by_version(repo, name)
    check(paste(name, "every version is found in git"),
          all(history$version %in% names(commits)))
  }

  reader <- datom_get_conn(store = datom_store(data = data_store),
                           project_name = "old020")
  versions <- datom_history(reader, "dm", short_hash = FALSE)$version
  rows <- vapply(versions, function(v) {
    nrow(datom_read(reader, "dm", version = v))
  }, integer(1L), USE.NAMES = FALSE)
  check("a reader reads both versions of dm", identical(rows, c(4L, 3L)))
  check("the set reads back",
        identical(datom_get_set(reader, "s")$members[[1L]]$id$name, "dm"))
  check("the parent is still recorded",
        identical(datom_get_parents(reader, "adsl")[[1L]]$version,
                  versions[[1L]]))
  result <- datom_validate(conn)
  check("datom_validate() reports it valid", isTRUE(result$valid))

  before <- snapshot(root)
  refused <- function(expr) {
    err <- tryCatch(expr, error = identity)
    inherits(err, "datom_no_publish_branch")
  }
  check("datom_write() is refused with datom_no_publish_branch",
        refused(datom_write(conn, data_of(5L), "dm")))
  check("datom_write_set() is refused with datom_no_publish_branch",
        refused(datom_write_set(conn, list(datom_member(conn, "dm", versions[[1L]])))))
  check("the refused writes changed nothing",
        identical(snapshot(root), before))
}

# --- Part B: the dev build before this spec ------------------------------------

write_dev <- function(root, source) {
  devtools::load_all(source, quiet = TRUE)
  check("the writer has no datom-mv1",
        !exists(".datom_mv1_id", envir = asNamespace("datom")))
  store <- datom_store(data = datom_store_local(file.path(root, "storage")),
                       data_repo_url = bare_remote(root))
  repo <- file.path(root, "repo")
  datom_init_repo(repo, "olddev", store)
  conn <- datom_get_conn(repo, store)
  datom_write(conn, data_of(3L), "t", metadata = list(note = "x"))
  err <- testthat::with_mocked_bindings(
    tryCatch(datom_write(conn, data_of(4L), "t"), error = identity),
    .datom_push_metadata_s3 = function(...) stop("simulated break"),
    .package = "datom"
  )
  check("the write broke at the metadata upload",
        inherits(err, "error") &&
          grepl("simulated break", conditionMessage(err)))
}

finish_dev <- function(root) {
  repo <- file.path(root, "repo")
  store <- datom_store(data = datom_store_local(file.path(root, "storage")),
                       data_repo_url = file.path(root, "remote.git"))
  conn <- datom_get_conn(repo, store)
  half <- jsonlite::read_json(
    file.path(repo, "t", "version_history.json")
  )[[1L]]$version
  snapshot_key <- .datom_artifact_snapshot_key("t", half)
  check("storage lacks the half-written version",
        !.datom_storage_exists(conn, snapshot_key))

  first <- datom_write(conn, data_of(4L), "t")
  history <- datom_history(conn, "t", short_hash = FALSE)$version
  check("it is finished under its old id",
        .datom_storage_exists(conn, snapshot_key) &&
          identical(history[[2L]], half))
  check("then one new version records the same content",
        identical(first$action, "metadata_only") && length(history) == 3L)
  check("the old version still reads",
        nrow(datom_read(conn, "t", version = half)) == 4L)
  second <- datom_write(conn, data_of(4L), "t")
  check("then none", identical(second$action, "none"))
}

# --- The driver ------------------------------------------------------------------

install_020 <- function(dir) {
  lib <- Sys.getenv("DATOM_020_LIB", file.path(dir, "lib020"))
  dir.create(lib, showWarnings = FALSE, recursive = TRUE)
  have <- function() {
    tryCatch(as.character(utils::packageVersion("datom", lib.loc = lib)),
             error = function(e) "")
  }
  if (have() != "0.2.0") {
    utils::install.packages("datom", lib = lib,
                            repos = "https://cloud.r-project.org", quiet = TRUE)
  }
  if (have() != "0.2.0") {
    utils::install.packages(
      "https://cran.r-project.org/src/contrib/Archive/datom/datom_0.2.0.tar.gz",
      lib = lib, repos = NULL, type = "source", quiet = TRUE
    )
  }
  if (have() != "0.2.0") stop("could not install datom 0.2.0 into ", lib)
  lib
}

main <- function(args) {
  script <- script_path()
  source_root <- normalizePath(file.path(dirname(script), "..", "..", "..", ".."))

  if (length(args) > 0L) {
    phase <- args[[1L]]
    root <- args[[2L]]
    if (phase != "write-020" && phase != "write-dev") {
      suppressMessages(devtools::load_all(source_root, quiet = TRUE))
    }
    suppressMessages(switch(phase,
      "write-020" = write_020(root, args[[3L]]),
      "read-020" = read_020(root),
      "write-dev" = write_dev(root, args[[3L]]),
      "finish-dev" = finish_dev(root)
    ))
    cat("END", phase, "\n")
    return(invisible(NULL))
  }

  work <- tempfile("earlier-projects-")
  dir.create(work)
  lib <- install_020(work)
  dev_source <- file.path(work, "dev-source")
  dir.create(dev_source)
  archive <- file.path(work, "dev.tar")
  status <- system2("git", c("-C", shQuote(source_root), "archive", "-o",
                             shQuote(archive), "4932cd9"))
  if (status != 0L) stop("git archive of 4932cd9 failed")
  utils::untar(archive, exdir = dev_source)

  run <- function(phase, root, extra = character()) {
    out <- system2(file.path(R.home("bin"), "Rscript"),
                   shQuote(c(script, phase, root, extra)),
                   stdout = TRUE, stderr = TRUE)
    lines <- grep("^(CHECK|END) ", out, value = TRUE)
    writeLines(lines)
    # A child that did not reach its end ran nothing that can be trusted.
    if (!paste("END", phase) %in% trimws(lines)) {
      writeLines(utils::tail(out, 20L))
      return(c(lines, "CHECK FAIL: the phase did not finish"))
    }
    lines
  }
  root_a <- file.path(work, "a")
  root_b <- file.path(work, "b")
  lines <- c(
    run("write-020", root_a, lib), run("read-020", root_a),
    run("write-dev", root_b, dev_source), run("finish-dev", root_b)
  )
  passed <- sum(grepl("^CHECK PASS", lines))
  failed <- sum(grepl("^CHECK FAIL", lines))
  cat(sprintf("RESULT: %s (%d passed, %d failed)\n",
              if (failed == 0L && passed > 0L) "ALL PASS" else "FAILED",
              passed, failed))
}

main(commandArgs(TRUE))
