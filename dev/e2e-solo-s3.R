# dev/e2e-solo-s3.R
# ──────────────────────────────────────────────────────────────────────────────
# Solo-project end-to-end test (S3 backend, NO governance).
#
# Confirms datom is fully functional standalone on S3 after the gov-seam
# lift-out:
#   init -> write -> read -> derived table (parents + source_lineage) ->
#   custom metadata read back from S3 -> validate / status ->
#   datom_repo_delete (via sandbox_down)
#
# Mirrors the data-side feature coverage of the old gov-attached dev/e2e-test.R,
# minus everything that now lives in datomanager (datom_init_gov,
# datom_sync_dispatch, datom_decommission, governance.json, reader-via-gov).
#
# Usage (manual) -- works from ANY working directory:
#   source("~/projects/dev/datom/dev/e2e-solo-s3.R")
# Ensure credentials are visible first, e.g.:
#   Sys.setenv(GITHUB_PAT = system("gh auth token", intern = TRUE))
#   # AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (and AWS_SESSION_TOKEN for
#   # single sign-on keys) in the environment
#
# Two modes (s3-credential-function, decision B):
#   - keys passed directly to the store (the default);
#   - Sys.setenv(DATOM_E2E_CREDENTIALS = "function"): the store is built from
#     a credential function that returns the same keys with an expiration
#     15 min 10 s after each call. datom renews once 15 minutes or less are
#     left, so the run waits ~10 s and asserts the function was called again.
# In both modes the script reads the real keys first, then plants WRONG keys in
# the AWS_* variables for the whole run, to show on real S3 that a key in the
# environment never signs a request. The originals are put back at the end.
#
# Prerequisites:
#   - GITHUB_PAT (repo create/delete scope)
#   - AWS credentials with access to the data bucket below
#   - An existing S3 bucket (default: datom-test)
#
# A unique prefix isolates each run; teardown wipes the run's datom/ namespace
# under that prefix (the bucket itself -- caller-owned -- is never deleted) and
# deletes the GitHub repo + local clone. The local clone lands under
# ~/projects/dev/datom-test/solo-e2e-s3/.
# ──────────────────────────────────────────────────────────────────────────────

.datom_pkg_dir <- path.expand("~/projects/dev/datom")
if (!exists("sandbox_up")) {
  devtools::load_all(.datom_pkg_dir)
  source(file.path(.datom_pkg_dir, "dev", "dev-sandbox.R"))
}

base_dir  <- fs::path_expand("~/projects/dev/datom-test/solo-e2e-s3")
stamp     <- format(Sys.time(), "%Y%m%d%H%M%S")   # log only; not in any name
proj      <- "SOLO_E2E_S3"
# FIXED NAMES, and the pre-clean below is what makes that safe. Timestamped names
# isolate runs, but a run that dies before teardown then leaves a GitHub repo and
# an S3 prefix that nothing will ever collect -- and orphans are quiet, while a
# name collision is loud. With fixed names at most one set of leftovers can exist,
# the next run clears it, and anything left behind is named so you can spot it.
# Given up: concurrent runs, which a script one person runs by hand does not need.
repo_name <- "datom-solo-e2e-s3"
bucket    <- "datom-test"
prefix    <- "solo-e2e-s3/"
mode <- Sys.getenv("DATOM_E2E_CREDENTIALS", "keys")
stopifnot("DATOM_E2E_CREDENTIALS must be 'keys' or 'function'" =
            mode %in% c("keys", "function"))
# --- the real keys, read once; then wrong ones planted for the whole run -----
.e2e_env_names <- c("AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN")
.e2e_env_before <- Sys.getenv(.e2e_env_names, unset = NA)
real_ak  <- Sys.getenv("AWS_ACCESS_KEY_ID")
real_sk  <- Sys.getenv("AWS_SECRET_ACCESS_KEY")
real_tok <- Sys.getenv("AWS_SESSION_TOKEN")
real_tok <- if (nzchar(real_tok)) real_tok else NULL
stopifnot("AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY must be set" =
            nzchar(real_ak) && nzchar(real_sk))
.e2e_restore_env <- function() {
  for (nm in .e2e_env_names) {
    v <- .e2e_env_before[[nm]]
    if (is.na(v)) Sys.unsetenv(nm) else do.call(Sys.setenv, stats::setNames(list(v), nm))
  }
}
Sys.setenv(AWS_ACCESS_KEY_ID = "AKIAPLANTEDWRONGKEY0",
           AWS_SECRET_ACCESS_KEY = "planted-wrong-secret")
if (!is.null(real_tok)) Sys.setenv(AWS_SESSION_TOKEN = "planted-wrong-token")
# Everything from here to the main block puts the environment back if it stops;
# the main block's `finally` does so after it.
.e2e_setup_ok <- FALSE
tryCatch({
# --- the credential function (function mode) ---------------------------------
cred_calls <- new.env()
cred_calls$times <- as.POSIXct(character())
e2e_credentials <- function() {
  cred_calls$times <- c(cred_calls$times, Sys.time())
  list(access_key = real_ak, secret_key = real_sk, session_token = real_tok,
       expiration = Sys.time() + 15 * 60 + 10)
}
store <- if (identical(mode, "function")) {
  sandbox_store(bucket = bucket, prefix = prefix, region = "us-east-1",
                github_org = NULL, credentials = e2e_credentials)
} else {
  sandbox_store(bucket = bucket, prefix = prefix, region = "us-east-1",
                github_org = NULL, access_key = real_ak, secret_key = real_sk,
                session_token = real_tok %||% "")
}
cat("\nMode:", if (identical(mode, "function")) "credential function" else "keys passed directly",
    "| AWS_ACCESS_KEY_ID in the environment:", Sys.getenv("AWS_ACCESS_KEY_ID"), "\n")
stopifnot("store unexpectedly has governance" = is.null(store$governance))

# --- PRE-CLEAN: make a failed previous run harmless --------------------------
# Both halves are needed and they fail differently: a leftover GitHub repo makes
# datom_init_repo() refuse the duplicate name, and a leftover prefix trips the
# namespace-occupied check. Clean both every time rather than trying to work out
# whether the last run finished.
cat("\n=== PRE-CLEAN (leftovers from a previous run) ===\n")
local({
  full <- tryCatch(.sandbox_repo_full_name(list(github_org = NULL),
                                           repo_name = repo_name),
                   error = function(e) NA_character_)
  if (!is.na(full) &&
      system2("gh", c("repo", "view", shQuote(full)),
              stdout = FALSE, stderr = FALSE) == 0L) {
    cat("deleting leftover repo", full, "\n")
    try(.sandbox_gh_repo_delete(full, "leftover data repo"), silent = FALSE)
  } else {
    cat("no leftover repo\n")
  }
})
try(.sandbox_wipe_storage(store, "data"), silent = FALSE)
if (fs::dir_exists(base_dir)) fs::dir_delete(base_dir)
fs::dir_create(base_dir)

.e2e_setup_ok <- TRUE
}, finally = if (!.e2e_setup_ok) .e2e_restore_env())

env <- NULL
ok  <- FALSE
tryCatch({
  # ---- INIT + WRITE (populate two months of example data) ----
  cat("\n=== INIT + WRITE (sandbox_up, solo S3, populate) ===\n")
  env <- sandbox_up(
    store,
    project_name = proj,
    repo_name    = repo_name,
    base_dir     = base_dir,
    populate     = TRUE,
    n_months     = 2L
  )
  conn <- env$conn
  stopifnot("conn should be solo (gov_root NULL)" = is.null(conn$gov_root))
  stopifnot("conn should be solo (gov_backend NULL)" = is.null(conn$gov_backend))
  stopifnot("conn backend should be s3" = identical(conn$backend, "s3"))

  # ---- READ imported tables ----
  cat("\n=== READ imported tables ===\n")
  tbls <- datom_list(conn)
  print(tbls)
  stopifnot("expected dm + ex tables" = all(c("dm", "ex") %in% tbls$name))

  dm <- datom_read(conn, "dm")
  ex <- datom_read(conn, "ex")
  cat("dm rows:", nrow(dm), " | ex rows:", nrow(ex), "\n")
  stopifnot("dm should have rows" = nrow(dm) > 0)

  # Imported tables: parents NULL, source_lineage self-entry present
  stopifnot("imported dm should have NULL parents" = is.null(datom_get_parents(conn, "dm")))
  dm_lineage <- datom_get_lineage(conn, "dm", depth = "source")
  ex_lineage <- datom_get_lineage(conn, "ex", depth = "source")
  stopifnot("dm self-lineage has 1 entry" = length(dm_lineage) == 1L)
  stopifnot("ex self-lineage has 1 entry" = length(ex_lineage) == 1L)

  # ---- WRITE a derived table with resolved parent records ----
  # Parents are declared with datom_parent(), which reads each parent's
  # authoritative data_sha and source_lineage from its own snapshot.
  # datom_write() derives the derived table's source_lineage as the union of
  # those parents' lineages -- there is no public source_lineage argument.
  cat("\n=== WRITE derived table (datom_parent records) ===\n")
  dm_meta <- datom_history(conn, "dm")
  ex_meta <- datom_history(conn, "ex")

  summary_trt_by_sex <- ex |>
    dplyr::select(STUDYID, USUBJID, EXTRT) |>
    dplyr::left_join(x = dm) |>
    dplyr::group_by(SEX, EXTRT) |>
    dplyr::summarise(n = dplyr::n(), .groups = "drop")

  datom_write(
    conn,
    data    = summary_trt_by_sex,
    name    = "summary_trt_by_sex",
    message = "Derived: summary of treatment by sex",
    parents = list(
      datom_parent(conn, "dm", dm_meta$version[1]),
      datom_parent(conn, "ex", ex_meta$version[1])
    )
  )

  # ---- VERIFY lineage (recompute recipe) ----
  # Replaces the removed datom_validate_lineage(): read each recorded parent
  # through a conn scoped to that parent's project (here the single solo
  # conn), union their source_lineage, and compare to the recorded value.
  cat("\n=== VERIFY lineage (recompute recipe) ===\n")
  src <- datom_get_lineage(conn, "summary_trt_by_sex", depth = "source")
  par <- datom_get_lineage(conn, "summary_trt_by_sex", depth = "parents")
  stopifnot("source has 2 entries"  = length(src) == 2L)
  stopifnot("parents has 2 entries" = length(par) == 2L)

  parents_rec <- datom_get_parents(conn, "summary_trt_by_sex")
  parent_sls  <- lapply(parents_rec, function(p) {
    datom_get_lineage(conn, p$table, version = p$version,
                      depth = "source")
  })
  recomputed <- datom_lineage_union(parent_sls)
  key3 <- function(e) paste(e$project, e$table, e$version_sha, sep = "\t")
  stopifnot("recomputed union matches recorded source_lineage" =
              identical(sort(vapply(recomputed, key3, character(1))),
                        sort(vapply(src, key3, character(1)))))

  # ---- CUSTOM METADATA through the S3 writer and reader ----
  # A number that needs 17 digits and accented text, which the unit tests only
  # send to a mocked S3 client.
  cat("\n=== WRITE custom metadata, read it back from S3 ===\n")
  custom <- list(alpha = 0.05, dose = 0.1 + 0.2, site = "caf\u00e9")
  write_custom <- function() {
    datom_write(conn, data = summary_trt_by_sex, name = "custom_meta",
                metadata = custom)
  }
  write_custom()
  stored <- .datom_storage_read_json(
    conn, .datom_artifact_meta_key("custom_meta", "metadata")
  )
  recorded <- datom_history(conn, "custom_meta", short_hash = FALSE)$version[[1L]]
  stopifnot(
    "custom metadata read from S3 is not what was written" =
      identical(stored$custom, custom),
    "the document in S3 does not give the recorded version id" =
      identical(.datom_compute_metadata_sha(stored), recorded),
    "the same write again should record nothing" =
      identical(write_custom()$action, "none")
  )

  # ---- KEY RENEWAL (function mode) ----
  # The function's keys are due for renewal 10 s after each call; wait until
  # that has passed since the first call, so the requests below renew them.
  if (identical(mode, "function")) {
    cat("\n=== KEY RENEWAL: waiting until the first keys are due ===\n")
    first <- cred_calls$times[[1L]]
    wait <- 11 - as.numeric(difftime(Sys.time(), first, units = "secs"))
    if (wait > 0) Sys.sleep(wait)
  }
  # ---- VALIDATE / STATUS ----
  cat("\n=== VALIDATE + STATUS ===\n")
  datom_validate(conn)
  datom_status(conn)
  if (identical(mode, "function")) {
    cat("credential function calls so far:", length(cred_calls$times), "\n")
    stopifnot("the credential function should have been called again" =
                length(cred_calls$times) > 1L)
  }

  # ---- datom_projects must fail cleanly on a solo conn (no governance) ----
  # By design (.datom_require_gov), the guard names datomanager as guidance --
  # it points the user to gov_attach() in the companion package. This is the
  # spec-sanctioned UX (design Component 8 / Task 5.2), distinct from C1's
  # "no hard dependency on datomanager".
  cat("\n=== datom_projects() on solo conn (expect clean gov guard) ===\n")
  pe <- tryCatch({ datom_projects(conn); NA_character_ },
                 error = function(e) conditionMessage(e))
  cat("datom_projects error:", pe, "\n")
  stopifnot("datom_projects should error on solo conn" = !is.na(pe))
  stopifnot("gov error should mention governance" =
              grepl("governance", pe, ignore.case = TRUE))
  stopifnot("gov error should point to gov_attach" =
              grepl("gov_attach", pe, fixed = TRUE))

  ok <- TRUE
  cat("\n=== ALL SOLO S3 E2E ASSERTIONS PASSED ===\n")
}, finally = {
  cat("\n=== TEARDOWN (sandbox_down -> datom_repo_delete + S3 namespace wipe) ===\n")
  if (!is.null(env)) try(sandbox_down(env, confirm = FALSE), silent = FALSE)
  if (fs::dir_exists(base_dir)) try(fs::dir_delete(base_dir), silent = TRUE)
  .e2e_restore_env()
})
.e2e_mode_label <- if (identical(mode, "function")) {
  paste0("credential function, called ", length(cred_calls$times), " times")
} else {
  "keys passed directly"
}
if (!ok) stop("SOLO_E2E_S3_RESULT: FAILED (", .e2e_mode_label,
              "; see messages above; teardown attempted).")
cat("\nSOLO_E2E_S3_RESULT: SUCCESS (", .e2e_mode_label, ")\n", sep = "")
