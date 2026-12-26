# dev/e2e-refused-push.R
# ------------------------------------------------------------------------------
# A push GitHub refuses: datom_write() must stop with datom_push_not_allowed and
# readers must see nothing new. The unit tests stand in for the refusal; only
# this run asks GitHub. Run it before a release.
#
# What it does, against a new PUBLIC throwaway repo (GitHub's free plan protects
# branches only in public repos):
#   init and write -> protect main -> write again (refused) -> lift the
#   protection -> re-run the same write (lands) -> delete the repo
#
# One token is enough. The protection is "Require a pull request before merging"
# with "Do not allow bypassing the above settings", which refuses the owner too.
#
# Needs a GitHub token with the repo and delete_repo scopes. No AWS: the data
# store is a local folder. The public repo's commits carry your git name and
# email until the run deletes it.
#
# Usage, from any working directory:
#   Sys.setenv(GITHUB_PAT = system("gh auth token", intern = TRUE))
#   source("~/projects/dev/datom/dev/e2e-refused-push.R")
# Success ends with: REFUSED_PUSH_E2E_RESULT: SUCCESS
# ------------------------------------------------------------------------------

.datom_pkg_dir <- path.expand("~/projects/dev/datom")
devtools::load_all(.datom_pkg_dir)

pat <- Sys.getenv("GITHUB_PAT")
if (!nzchar(pat)) stop("Set GITHUB_PAT first (see the header of this script).")

base_dir  <- fs::path_expand("~/projects/dev/datom-test/refused-push-e2e")
if (fs::dir_exists(base_dir)) fs::dir_delete(base_dir)
fs::dir_create(base_dir)

proj      <- "REFUSED_PUSH_E2E"
repo_name <- paste0("datom-refused-push-e2e-", format(Sys.time(), "%Y%m%d%H%M%S"))
repo_dir  <- fs::path(base_dir, repo_name)
data_dir  <- fs::path(base_dir, "data")
fs::dir_create(data_dir)
data_store <- datom::datom_store_local(path = data_dir, validate = FALSE)

# ---- GitHub calls ----
full_name <- paste0(datom:::.datom_github_username(pat), "/", repo_name)

gh <- function(path, method = "GET", body = NULL) {
  req <- httr2::request(paste0("https://api.github.com/repos/", full_name, path)) |>
    httr2::req_headers(Authorization = paste("Bearer", pat),
                       Accept = "application/vnd.github+json") |>
    httr2::req_method(method) |>
    httr2::req_error(body = datom:::.datom_github_error_body)
  if (!is.null(body)) req <- httr2::req_body_json(req, body)
  httr2::req_perform(req)
}

gh_create <- function() {
  datom:::.datom_create_github_repo(repo_name, pat, private = FALSE)
}
gh_protect <- function() {
  gh("/branches/main/protection", "PUT", list(
    required_status_checks = NULL,
    enforce_admins = TRUE,
    required_pull_request_reviews = list(required_approving_review_count = 0L),
    restrictions = NULL
  ))
}
gh_unprotect <- function() gh("/branches/main/protection", "DELETE")
gh_head <- function() httr2::resp_body_json(gh("/branches/main"))$commit$sha
gh_delete <- function() datom:::.datom_delete_github_repo(full_name, pat)
# ---- end of GitHub calls ----

clone_head <- function() {
  git2r::revparse_single(git2r::repository(repo_dir), "HEAD")$sha
}

# GitHub can report a branch's old tip for a few seconds after a push.
wait_for_head <- function(sha, tries = 10L) {
  if (identical(gh_head(), sha)) return(TRUE)
  if (tries == 0L) return(FALSE)
  Sys.sleep(2)
  wait_for_head(sha, tries - 1L)
}

created <- FALSE
ok <- FALSE

tryCatch({

  cat("\n=== SETUP: a public repo and one table ===\n")
  url <- gh_create()
  created <- TRUE
  store <- datom::datom_store(governance = NULL, data = data_store,
                              data_repo_url = url, github_pat = pat,
                              validate = FALSE)
  datom::datom_init_repo(path = repo_dir, project_name = proj, store = store)
  conn <- datom::datom_get_conn(path = repo_dir, store = store)
  datom::datom_write(conn, data.frame(x = 1), "dm")

  reader <- datom::datom_get_conn(
    store = datom::datom_store(governance = NULL, data = data_store,
                               validate = FALSE),
    project_name = proj
  )
  stopifnot("reader should see v1" = datom::datom_read(reader, "dm")$x == 1)
  clone_before <- clone_head()
  stopifnot("GitHub should hold the first write" = wait_for_head(clone_before))

  cat("\n=== PROTECT main ===\n")
  gh_protect()

  cat("\n=== WRITE (expect datom_push_not_allowed) ===\n")
  refused <- tryCatch(
    {
      datom::datom_write(conn, data.frame(x = 2), "dm")
      NULL
    },
    error = function(e) e
  )
  if (is.null(refused)) stop("The write reported success on a protected branch.")
  cat(conditionMessage(refused), "\n")
  stopifnot(
    "the stop should be datom_push_not_allowed" =
      inherits(refused, "datom_push_not_allowed"),
    "GitHub's main should not have moved" = identical(gh_head(), clone_before),
    "readers should still read v1" = datom::datom_read(reader, "dm")$x == 1,
    "readers should see one version" =
      nrow(datom::datom_history(reader, "dm")) == 1L,
    "the clone's commit should be taken back" =
      identical(clone_head(), clone_before),
    "the clone should be clean" =
      length(unlist(git2r::status(git2r::repository(repo_dir)))) == 0L
  )
  cat("Refused, nothing new for readers, clone as it was.\n")

  cat("\n=== LIFT THE PROTECTION, run the same write again ===\n")
  gh_unprotect()
  datom::datom_write(conn, data.frame(x = 2), "dm")
  stopifnot(
    "readers should now read v2" = datom::datom_read(reader, "dm")$x == 2,
    "the clone should have a new commit" =
      !identical(clone_head(), clone_before),
    "GitHub should hold that commit" = wait_for_head(clone_head())
  )

  ok <- TRUE

}, finally = {
  cat("\n=== TEARDOWN ===\n")
  if (created) {
    tryCatch(
      {
        gh_delete()
        cat("Deleted the repo ", repo_name, ".\n", sep = "")
      },
      error = function(e) {
        cat("COULD NOT DELETE the public repo ", repo_name, ": ",
            conditionMessage(e), "\nDelete it on GitHub by hand.\n", sep = "")
      }
    )
  }
  if (fs::dir_exists(base_dir)) try(fs::dir_delete(base_dir), silent = TRUE)
})

if (!ok) stop("REFUSED_PUSH_E2E_RESULT: FAILED (see the messages above).")
cat("\nREFUSED_PUSH_E2E_RESULT: SUCCESS\n")
