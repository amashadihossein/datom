# The sweep (R5.6, R4a.1; AC8, AC11; design section 5).
#
# Every exported command that can reach storage runs on a real project (local
# store, folder git remote, governance attached, a set with members) with a
# stand-in in place of every storage request. The stand-in raises a real
# credential failure (`datom_credentials_failed`, built by .datom_cred_call())
# on the Nth request, N = 1, 2, 3..., until the command makes fewer than N
# requests. Three rules, so the test cannot pass with a fault in place:
#   1. The error that reaches the caller is the stand-in's failure itself, not
#      an error that carries it as its cause (testthat's default would match
#      a cause's class, and nearly every rewording keeps the original as one).
#   2. A run in which the stand-in fired and the command returned normally
#      fails: some handler swallowed the failure, or turned it into a warning.
#   3. The sweep of a command ends at the first N where the stand-in did not
#      fire.
# For the commands that write, the same call is then run again with the
# stand-in removed, and git and storage are compared with an uninterrupted run.
#
# The stand-in sits at the storage dispatch functions, above the S3 wrappers,
# because the handlers live above them; on the local backend no credential
# function exists, so this is the only way to drive one through every handler.
# --- the storage requests the stand-in replaces ---------------------------------
# The dispatch functions (`.datom_storage_*` that call a backend function) and
# the copy of one object, found from the loaded namespace: the files under R/
# are absent under R CMD check.
sw_roots <- function() {
  ns <- asNamespace("datom")
  fns <- Filter(function(n) is.function(get(n, envir = ns)), ls(ns, all.names = TRUE))
  backend <- setdiff(grep("^\\.datom_(s3|local)_", fns, value = TRUE),
                     c(".datom_s3_client", ".datom_s3_check_address",
                       ".datom_s3_standard_address", ".datom_s3_get_client"))
  dispatch <- Filter(function(n) {
    startsWith(n, ".datom_storage_") &&
      length(intersect(codetools::findGlobals(get(n, envir = ns), merge = TRUE), backend)) > 0L
  }, fns)
  c(dispatch, ".datom_copy_one")
}
sw_failure <- function() {
  tryCatch(.datom_cred_call(function() stop("session expired")), error = function(e) e)
}
# Replace every root with one that counts its calls and raises `failure` on
# call `n`. Returns the counter.
sw_local_stand_in <- function(n, failure, roots, env = parent.frame()) {
  ns <- asNamespace("datom")
  state <- new.env(parent = emptyenv())
  state$count <- 0L
  state$fired <- FALSE
  bindings <- lapply(stats::setNames(roots, roots), function(nm) {
    real <- get(nm, envir = ns)
    force(real)
    function(...) {
      state$count <- state$count + 1L
      if (state$count == n) {
        state$fired <- TRUE
        stop(failure)
      }
      real(...)
    }
  })
  do.call(local_mocked_bindings, c(bindings, list(.env = env)))
  state
}
# --- the test project -------------------------------------------------------------
sw_df <- function(n, tag) {
  data.frame(id = seq_len(n), val = rep(tag, n), stringsAsFactors = FALSE)
}
sw_quietly <- function(expr) suppressWarnings(suppressMessages(expr))
# A governed product repo with tables dm and ae, set "adam" holding dm, an
# input file folder for a sync, and a reader store that goes through
# governance. `product = FALSE` for the sync commands, which a product repo
# refuses: the same project without the set.
sw_project <- function(product = TRUE, env = parent.frame()) {
  fx <- if (product) {
    local_governed_project(mode = "product", set = "adam", env = env)
  } else {
    local_governed_project(env = env)
  }
  sw_quietly({
    datom_write(fx$conn, data = sw_df(3L, "a"), name = "dm")
    datom_write(fx$conn, data = sw_df(4L, "a"), name = "ae")
    fx$dm_version <- datom_history(fx$conn, "dm", short_hash = FALSE)$version[[1L]]
    fx$ae_version <- datom_history(fx$conn, "ae", short_hash = FALSE)$version[[1L]]
    fx$members <- list(datom_member(fx$conn, "dm", fx$dm_version,
                                    tags = list(type = "input")))
    if (product) {
      datom_write_set(fx$conn, fx$members)
      fx$set <- datom_get_set(fx$conn, "adam")
    }
  })
  fx$input <- file.path(fx$repo, "input_files")
  fs::dir_create(fx$input)
  fx$reader_store <- datom_store(governance = fx$store$governance, data = fx$store$data,
                                 validate = FALSE)
  fx
}
# A store for a teammate's clone of the governed project. datom opens the
# governance clone rather than cloning it when one exists at the store's path,
# so an empty one with the recorded remote stands in for the GitHub repo.
sw_teammate_store <- function(fx, name) {
  gov_clone <- file.path(fx$root, paste0("gov-clone-", name))
  fs::dir_create(gov_clone)
  git2r::remote_add(git2r::init(gov_clone), "origin", fx$gov_repo_url)
  datom_store(governance = fx$store$governance, data = fx$store$data,
              data_repo_url = fx$store$data_repo_url, gov_repo_url = fx$gov_repo_url,
              gov_local_path = gov_clone, validate = FALSE)
}

# A second local store and a reader connection on it, for copy and verify.
sw_other_conn <- function(fx, name = "storage-other") {
  .datom_build_init_conn("P", datom_store_local(file.path(fx$root, name)),
                         path = NULL, role = "reader")
}
# --- the commands -----------------------------------------------------------------
# Each entry takes a fresh project, does any setup the command needs (before
# the stand-in is in place), and returns the call to sweep. `writes = TRUE`
# marks the commands whose re-run is compared with an uninterrupted run.
sw_commands <- list(
  datom_add_member = function(fx) {
    function() datom_add_member(fx$set, "ae", version = fx$ae_version, conn = fx$conn)
  },
  datom_clone = function(fx) {
    store <- sw_teammate_store(fx, "clone2")
    function() datom_clone(file.path(fx$root, "clone2"), store)
  },
  datom_fetch_member = function(fx) function() datom_fetch_member(fx$conn, fx$set, "dm"),
  datom_get_conn = function(fx) function() datom_get_conn(fx$repo, fx$store),
  datom_get_conn_reader = function(fx) {
    function() datom_get_conn(store = fx$reader_store, project_name = "P")
  },
  datom_get_lineage = function(fx) function() datom_get_lineage(fx$conn, "dm"),
  datom_get_parents = function(fx) function() datom_get_parents(fx$conn, "dm"),
  datom_get_set = function(fx) function() datom_get_set(fx$conn, "adam"),
  datom_history = function(fx) function() datom_history(fx$conn, "dm"),
  datom_init_repo = function(fx) {
    store <- datom_store(data = datom_store_local(file.path(fx$root, "storage-q")),
                         data_repo_url = file.path(fx$root, "remote-q.git"))
    function() datom_init_repo(file.path(fx$root, "repo-q"), "Q", store, create_repo = TRUE)
  },
  datom_list = function(fx) function() datom_list(fx$conn),
  datom_member = function(fx) function() datom_member(fx$conn, "dm", fx$dm_version),
  datom_parent = function(fx) function() datom_parent(fx$conn, "dm", fx$dm_version),
  datom_projects = function(fx) function() datom_projects(fx$reader_store),
  datom_pull = function(fx) {
    b <- sw_quietly(datom_clone(file.path(fx$root, "repo2"), sw_teammate_store(fx, "repo2")))
    sw_quietly(datom_write(b, data = sw_df(6L, "t"), name = "ex"))
    function() datom_pull(fx$conn)
  },
  datom_read = function(fx) function() datom_read(fx$conn, "dm"),
  datom_repo_attach_governance = function(fx) {
    plain <- local_interrupt_project(project_name = "Plain", env = fx$env)
    function() {
      datom_repo_attach_governance(
        plain$conn, "https://github.com/acme/gov2.git",
        datom_store_local(file.path(plain$root, "gov-storage"))
      )
    }
  },
  datom_repo_commit = function(fx) {
    writeLines("build <- function() NULL", file.path(fx$repo, "build.R"))
    function() datom_repo_commit(fx$conn, "Add build script", paths = "build.R")
  },
  datom_repo_push = function(fx) {
    writeLines("x", file.path(fx$repo, "local.R"))
    git_commit_files(fx$repo, "local.R", "Local work", push = FALSE)
    function() datom_repo_push(fx$conn)
  },
  datom_repo_set_data_store = function(fx) {
    function() datom_repo_set_data_store(fx$conn, datom_store_local(file.path(fx$root, "moved")))
  },
  datom_status = function(fx) function() datom_status(fx$conn),
  datom_storage_copy = function(fx) {
    to <- sw_other_conn(fx)
    function() datom_storage_copy(fx$conn, to)
  },
  datom_storage_delete_prefix = function(fx) {
    function() datom_storage_delete_prefix(fx$conn, "dm")
  },
  datom_storage_list = function(fx) function() datom_storage_list(fx$conn),
  datom_storage_read_json = function(fx) {
    function() datom_storage_read_json(fx$conn, ".metadata/manifest.json")
  },
  datom_storage_verify = function(fx) {
    to <- sw_other_conn(fx)
    sw_quietly(datom_storage_copy(fx$conn, to))
    function() datom_storage_verify(fx$conn, to, mode = "content")
  },
  datom_structure_members = function(fx) function() datom_structure_members(fx$set, by = "type"),
  datom_summary = function(fx) function() datom_summary(fx$conn),
  datom_sync = function(fx) {
    utils::write.csv(sw_df(5L, "s"), file.path(fx$input, "t1.csv"), row.names = FALSE)
    utils::write.csv(sw_df(2L, "s"), file.path(fx$input, "t2.csv"), row.names = FALSE)
    preview <- sw_quietly(datom_sync_manifest(fx$conn))
    function() datom_sync(fx$conn, preview)
  },
  datom_sync_manifest = function(fx) {
    utils::write.csv(sw_df(5L, "s"), file.path(fx$input, "t1.csv"), row.names = FALSE)
    function() datom_sync_manifest(fx$conn)
  },
  datom_update_members = function(fx) {
    sw_quietly(datom_write(fx$conn, data = sw_df(7L, "b"), name = "dm"))
    function() datom_update_members(fx$set, fx$conn)
  },
  datom_validate = function(fx) function() datom_validate(fx$conn),
  datom_validate_fix = function(fx) function() datom_validate(fx$conn, fix = TRUE),
  datom_write = function(fx) function() datom_write(fx$conn, data = sw_df(9L, "w"), name = "dm"),
  datom_write_name_only = function(fx) function() datom_write(fx$conn, name = "dm"),
  datom_write_set = function(fx) {
    members <- c(fx$members, list(datom_member(fx$conn, "ae", fx$ae_version)))
    function() datom_write_set(fx$conn, members)
  }
)
# The exported function each entry sweeps.
sw_export_of <- function(entry) {
  sub("_(reader|name_only|fix)$", "", entry)
}
sw_writes <- c("datom_write", "datom_write_set", "datom_sync", "datom_validate_fix")
sw_import <- c("datom_sync", "datom_sync_manifest")
# Commands the call graph says can reach storage but that make no request in
# any state found: the git commands' only path is the repair of a merge
# conflict in the manifest, which reads the clone's copy; datom_sync_manifest()
# compares input files with the committed manifest; and
# datom_structure_members() is documented as a pure function of the set. They
# are swept all the same, so a request added to them later is covered.
sw_no_requests <- c("datom_pull", "datom_repo_commit", "datom_repo_push",
                    "datom_repo_set_data_store", "datom_structure_members",
                    "datom_sync_manifest")
# --- comparing with an uninterrupted run ------------------------------------------
# What a reader and the next writer see: every key in storage, the versions the
# stored manifest and the committed manifest name, the clone level with the
# remote, and no unfinished datom work. Version ids are content-addressed, so
# two runs of the same command on two fresh projects agree.
sw_state <- function(fx) {
  store_dir <- file.path(fx$root, "storage")
  keys <- sort(as.character(fs::path_rel(
    fs::dir_ls(store_dir, recurse = TRUE, type = "file", all = TRUE), store_dir
  )))
  versions <- function(manifest) {
    vapply(manifest$artifacts, function(a) as.character(a$current_version), character(1))
  }
  stored <- .datom_storage_read_json(fx$conn, ".metadata/manifest.json")
  committed <- jsonlite::fromJSON(.datom_git_head_file(fx$repo, ".datom/manifest.json"),
                                  simplifyVector = FALSE)
  repo <- git2r::repository(fx$repo)
  list(
    keys = keys[!grepl("(^|/)\\.[^/]*\\.tmp$", keys)],
    stored = versions(stored)[order(names(versions(stored)))],
    committed = versions(committed)[order(names(versions(committed)))],
    level = identical(unname(snapshot_remote(fx)),
                      as.character(git2r::revparse_single(repo, "HEAD")$sha)),
    unfinished = .datom_unfinished_files(fx$conn)
  )
}
# --- one command's sweep ------------------------------------------------------------
sw_sweep <- function(entry, roots, failure, max_n = 300L) {
  make <- sw_commands[[entry]]
  expected <- NULL
  if (entry %in% sw_writes) {
    expected <- local({
      fx <- sw_project(product = !entry %in% sw_import)
      fx$env <- environment()
      run <- make(fx)
      sw_quietly(run())
      sw_state(fx)
    })
  }
  n <- 0L
  repeat {
    n <- n + 1L
    if (n > max_n) stop(entry, ": more than ", max_n, " storage requests")
    outcome <- local({
      fx <- sw_project(product = !entry %in% sw_import)
      fx$env <- environment()
      run <- make(fx)
      # The stand-in lasts for this block only.
      broken <- local({
        stand_in <- sw_local_stand_in(n, failure, roots)
        res <- tryCatch(list(value = sw_quietly(run())), error = function(e) list(error = e))
        list(fired = stand_in$fired, res = res)
      })
      if (broken$fired && entry %in% sw_writes) {
        # The same call again, with the stand-in gone.
        broken$rerun <- tryCatch({
          sw_quietly(run())
          sw_state(fx)
        }, error = function(e) e)
      }
      broken
    })
    if (!outcome$fired) {
      # Rule 3: fewer than n requests. The command must have succeeded.
      expect_null(outcome$res$error, label = paste0(entry, ", unbroken (", n, " requests)"))
      return(n - 1L)
    }
    err <- outcome$res$error
    # Rule 2: fired and returned normally.
    expect_false(is.null(err), label = paste0(entry, " returned normally after failure ", n))
    # Rule 1: the failure itself, not wrapped.
    if (!is.null(err)) {
      expect_true(identical(err, failure),
                  label = paste0(entry, " at request ", n, " gave <",
                                 paste(class(err), collapse = "/"), "> ",
                                 substr(conditionMessage(err), 1, 120)))
    }
    if (entry %in% sw_writes) {
      expect_false(inherits(outcome$rerun, "error"),
                   label = paste0(entry, " re-run after failure ", n, ": ",
                                  if (inherits(outcome$rerun, "error")) conditionMessage(outcome$rerun)))
      if (!inherits(outcome$rerun, "error")) {
        expect_identical(outcome$rerun, expected,
                         label = paste0(entry, " re-run after failure ", n))
      }
    }
  }
}
# --- the tests -----------------------------------------------------------------------
test_that("the sweep's list holds every exported function that can reach storage", {
  skip_if_not_installed("codetools")
  ns <- asNamespace("datom")
  fns <- Filter(function(n) is.function(get(n, envir = ns)), ls(ns, all.names = TRUE))
  graph <- lapply(stats::setNames(fns, fns), function(n) {
    intersect(codetools::findGlobals(get(n, envir = ns), merge = TRUE), fns)
  })
  reaches <- stats::setNames(fns %in% sw_roots(), fns)
  repeat {
    before <- sum(reaches)
    reaches <- vapply(fns, function(n) reaches[[n]] || any(reaches[graph[[n]]]), logical(1))
    if (sum(reaches) == before) break
  }
  exports <- intersect(getNamespaceExports("datom"), fns)
  exports <- exports[!grepl("^(print|format|summary)\\.", exports)]
  reaching <- sort(exports[reaches[exports]])
  # datom_store_s3()'s only request is the bucket check, through its own client
  # (task 7's tests).
  listed <- c(unique(vapply(names(sw_commands), sw_export_of, character(1))), "datom_store_s3")
  expect_identical(setdiff(reaching, listed), character())
})
test_that("the stand-in replaces the storage dispatch and the copy of one object", {
  skip_if_not_installed("codetools")
  roots <- sw_roots()
  expect_true(all(c(".datom_storage_read_json", ".datom_storage_write_json",
                    ".datom_storage_upload_absent", ".datom_storage_list_objects",
                    ".datom_storage_byte_size", ".datom_storage_content_hash",
                    ".datom_copy_one") %in% roots))
  expect_false(".datom_storage_rel_key" %in% roots)
})
for (entry in names(sw_commands)) {
  test_that(paste0(entry, "(): a credential failure at any storage request reaches the caller as itself"), {
    skip_on_cran()
    skip_if_not_installed("codetools")
    if (entry %in% c("datom_sync", "datom_sync_manifest")) skip_if_not_installed("rio")
    requests <- sw_sweep(entry, sw_roots(), sw_failure())
    # Each command reaches storage in this project, so the sweep covered it.
    if (entry %in% sw_no_requests) {
      expect_identical(requests, 0L)
    } else {
      expect_gt(requests, 0L)
    }
  })
}
