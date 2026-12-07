# --- .datom_create_ref() -------------------------------------------------------

# Helper: make a composite store with mock S3 clients
# (defined at top so all tests below can use it)
make_test_store <- function(gov_bucket = "gov-bucket", gov_prefix = "gov/",
                             data_bucket = "data-bucket", data_prefix = "data/",
                             role = "reader") {
  gov_comp <- datom_store_s3(
    bucket = gov_bucket, prefix = gov_prefix, region = "us-east-1",
    access_key = "AK", secret_key = "SK", validate = FALSE
  )
  data_comp <- datom_store_s3(
    bucket = data_bucket, prefix = data_prefix, region = "us-east-1",
    access_key = "AK", secret_key = "SK", validate = FALSE
  )
  pat <- if (role == "developer") "ghp_fake" else NULL
  datom_store(governance = gov_comp, data = data_comp,
              github_pat = pat, validate = FALSE)
}

test_that("creates ref with current data location", {
  data_store <- datom_store_s3(
    bucket = "study-bucket", prefix = "trial/", region = "us-east-1",
    access_key = "AK", secret_key = "SK", validate = FALSE
  )

  ref <- .datom_create_ref(data_store)

  expect_equal(ref$current$root, "study-bucket")
  expect_equal(ref$current$prefix, "trial/")
  expect_equal(ref$current$region, "us-east-1")
  expect_equal(ref$previous, list())
})

test_that("creates ref with NULL prefix", {
  data_store <- datom_store_s3(
    bucket = "my-bucket", prefix = NULL, region = "eu-west-1",
    access_key = "AK", secret_key = "SK", validate = FALSE
  )

  ref <- .datom_create_ref(data_store)

  expect_equal(ref$current$root, "my-bucket")
  expect_null(ref$current$prefix)
  expect_equal(ref$current$region, "eu-west-1")
})

test_that("creates ref with local store component", {
  data_store <- datom_store_local(
    path = "/data/store", prefix = "proj/", validate = FALSE
  )

  ref <- .datom_create_ref(data_store)

  expect_match(ref$current$root, "data/store")
  expect_equal(ref$current$prefix, "proj/")
  expect_null(ref$current$region)
})


test_that("NULL prefix survives a JSON round-trip as NULL (not empty list)", {
  # Regression: a NULL prefix serializes to {} and reads back as an empty
  # list, which previously triggered a false migration. .datom_create_ref
  # must drop NULL fields and .datom_parse_ref must normalize empty-ish
  # values back to NULL.
  data_store <- datom_store_s3(
    bucket = "my-bucket", prefix = NULL, region = "us-east-1",
    access_key = "AK", secret_key = "SK", validate = FALSE
  )

  ref <- .datom_create_ref(data_store)

  ref_path <- withr::local_tempfile(fileext = ".json")
  jsonlite::write_json(ref, ref_path, auto_unbox = TRUE, pretty = TRUE)
  parsed <- .datom_parse_ref(
    jsonlite::read_json(ref_path, simplifyVector = FALSE),
    source = ref_path
  )

  expect_null(parsed$prefix)
  # The location must compare equal to the originating store (no migration).
  expect_true(identical(.datom_normalize_prefix(parsed$prefix),
                        .datom_normalize_prefix(data_store$prefix)))
})


test_that(".datom_normalize_prefix collapses empty-ish forms to NULL", {
  expect_null(.datom_normalize_prefix(NULL))
  expect_null(.datom_normalize_prefix(list()))
  expect_null(.datom_normalize_prefix(""))
  expect_null(.datom_normalize_prefix(NA_character_))
  expect_equal(.datom_normalize_prefix("trial/"), "trial/")
  expect_equal(.datom_normalize_prefix(list("trial/")), "trial/")
})


test_that(".datom_parse_ref round-trips a battery of gov-state ref structures", {
  # Feature: gov-seam-liftout, Property 3: gov state read round-trip (C8) --
  # datom retains the governance *read* surface; the ref parser is the gov-state
  # reader. Every ref.json structure must survive a JSON write/read round-trip
  # and parse back to its intended data location.
  battery <- list(
    full_s3 = list(
      current  = list(root = "data-bucket", prefix = "trial/",
                      region = "us-west-2"),
      expected = list(root = "data-bucket", prefix = "trial/",
                      region = "us-west-2")
    ),
    null_prefix = list(
      current  = list(root = "my-bucket", region = "eu-west-1"),
      expected = list(root = "my-bucket", prefix = NULL, region = "eu-west-1")
    ),
    empty_prefix = list(
      current  = list(root = "b", prefix = "", region = "us-east-1"),
      expected = list(root = "b", prefix = NULL, region = "us-east-1")
    ),
    missing_region = list(
      current  = list(root = "b2", prefix = "p/"),
      expected = list(root = "b2", prefix = "p/", region = "us-east-1")
    ),
    # A local folder has no region (R3.9). Until 0.3.0 the parse gave every
    # location one, which the comparer would read as a difference from every
    # local store.
    local_root = list(
      current  = list(type = "local", root = "/data/store", prefix = "proj/"),
      expected = list(root = "/data/store", prefix = "proj/", region = NULL)
    ),
    nested_prefix = list(
      current  = list(root = "bucket", prefix = "a/b/c/", region = "ap-south-1"),
      expected = list(root = "bucket", prefix = "a/b/c/", region = "ap-south-1")
    )
  )

  for (nm in names(battery)) {
    ref_in <- list(current = battery[[nm]]$current, previous = list())

    ref_path <- withr::local_tempfile(fileext = ".json")
    jsonlite::write_json(ref_in, ref_path, auto_unbox = TRUE, pretty = TRUE)
    parsed <- .datom_parse_ref(
      jsonlite::read_json(ref_path, simplifyVector = FALSE),
      source = ref_path
    )

    exp <- battery[[nm]]$expected
    expect_equal(parsed$root, exp$root, info = paste0("case: ", nm))
    expect_equal(.datom_normalize_prefix(parsed$prefix),
                 .datom_normalize_prefix(exp$prefix),
                 info = paste0("case: ", nm))
    expect_equal(parsed$region, exp$region, info = paste0("case: ", nm))
  }
})

# --- One shape for a location record (R3.9, decision 17) ---------------------

test_that("the parse of a created ref.json equals the store's record, for a local and an S3 store", {
  stores <- list(
    local = datom_store_local(path = withr::local_tempdir(), prefix = "proj/",
                              validate = FALSE),
    local_no_prefix = datom_store_local(path = withr::local_tempdir(),
                                        validate = FALSE),
    s3 = datom_store_s3(bucket = "b", prefix = "p/", region = "eu-west-2",
                        access_key = "K", secret_key = "S", validate = FALSE),
    s3_endpoint = datom_store_s3(bucket = "b", access_key = "K", secret_key = "S",
                                 endpoint = "https://minio.example.org",
                                 validate = FALSE)
  )
  for (nm in names(stores)) {
    ref_path <- withr::local_tempfile(fileext = ".json")
    jsonlite::write_json(.datom_create_ref(stores[[nm]]), ref_path,
                         auto_unbox = TRUE, pretty = TRUE)
    parsed <- .datom_parse_ref(jsonlite::read_json(ref_path, simplifyVector = FALSE),
                               source = ref_path)
    expect_identical(parsed, .datom_location_record(stores[[nm]]), info = nm)
  }
})

test_that("a location record: a local folder has no region or endpoint; S3 has a region, and an endpoint only when given", {
  loc <- .datom_location_record(datom_store_local(path = "/data", validate = FALSE))
  expect_identical(names(loc), c("type", "root"))
  s3 <- .datom_location_record(datom_store_s3(bucket = "b", access_key = "K",
                                              secret_key = "S", validate = FALSE))
  expect_identical(names(s3), c("type", "root", "region"))
  expect_error(.datom_location_record(datom_store_s3_creds(access_key = "K",
                                                           secret_key = "S")),
               "names no data location")
})

test_that(".datom_location_same: a missing field and an empty one are equal; any field that differs is not", {
  base <- list(type = "s3", root = "b", prefix = "p/", region = "us-east-1")
  expect_true(.datom_location_same(list(type = "s3", root = "b", region = "us-east-1"),
                                   list(type = "s3", root = "b", prefix = "",
                                        region = "us-east-1", endpoint = list())))
  # No type is read as S3, the only backend before type was written; no
  # region as us-east-1, as before.
  expect_true(.datom_location_same(list(root = "b", prefix = "p/"), base))
  # A local folder ignores a region an older parse gave it.
  expect_true(.datom_location_same(list(type = "local", root = "/d", region = "us-east-1"),
                                   list(type = "local", root = "/d")))
  for (field in c("type", "root", "prefix", "region", "endpoint")) {
    other <- base
    other[[field]] <- switch(field, type = "local", root = "b2", prefix = "q/",
                             region = "eu-west-1", endpoint = "https://minio.example.org")
    expect_false(.datom_location_same(base, other), info = field)
    diff <- .datom_location_diff(base, other, c("a", "b"))
    expect_true(any(grepl(paste0("^", field, ":"), diff)), info = field)
  }
  # A field outside the location fields is not part of where the data is.
  expect_true(.datom_location_same(c(base, extra = "x"), base))
})


# --- .datom_resolve_ref() -----------------------------------------------------

test_that("resolves current data location from ref.json", {
  ref_data <- list(
    current = list(
      root = "data-bucket",
      prefix = "proj/",
      region = "us-west-2"
    ),
    previous = list()
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  result <- .datom_resolve_ref(gov_conn)

  expect_equal(result$root, "data-bucket")
  expect_equal(result$prefix, "proj/")
  expect_equal(result$region, "us-west-2")
})

test_that("resolves with NULL prefix in ref", {
  ref_data <- list(
    current = list(
      root = "data-bucket",
      region = "us-east-1"
    ),
    previous = list()
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  result <- .datom_resolve_ref(gov_conn)

  expect_equal(result$root, "data-bucket")
  expect_null(result$prefix)
  expect_equal(result$region, "us-east-1")
})

test_that("resolves with missing region defaults to us-east-1", {
  ref_data <- list(
    current = list(root = "data-bucket", prefix = "p/"),
    previous = list()
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  result <- .datom_resolve_ref(gov_conn)

  expect_equal(result$region, "us-east-1")
})

test_that("emits warning when previous migration entries exist", {
  ref_data <- list(
    current = list(root = "new-bucket", prefix = "p/", region = "us-east-1"),
    previous = list(
      list(
        root = "old-bucket",
        prefix = "old/",
        region = "us-east-1",
        migrated_at = "2026-01-15T00:00:00Z",
        sunset_at = "2026-04-15T00:00:00Z"
      )
    )
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  expect_warning(
    result <- .datom_resolve_ref(gov_conn),
    "migrated"
  )

  expect_equal(result$root, "new-bucket")
})

test_that("warning includes sunset date", {
  ref_data <- list(
    current = list(root = "new-bucket", prefix = "p/", region = "us-east-1"),
    previous = list(
      list(root = "old-bucket", sunset_at = "2026-06-01")
    )
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  expect_warning(
    .datom_resolve_ref(gov_conn),
    "2026-06-01"
  )
})

test_that("no warning when previous is empty list", {
  ref_data <- list(
    current = list(root = "bucket", prefix = "p/", region = "us-east-1"),
    previous = list()
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  expect_no_warning(
    .datom_resolve_ref(gov_conn)
  )
})

test_that("errors when ref.json is unreadable", {
  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) {
      cli::cli_abort("Network error")
    }
  )

  expect_error(
    .datom_resolve_ref(gov_conn),
    "ref\\.json"
  )
})

test_that("errors when current.root is missing", {
  ref_data <- list(
    current = list(prefix = "p/"),
    previous = list()
  )

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  expect_error(
    .datom_resolve_ref(gov_conn),
    "current\\.root"
  )
})

test_that("errors when current is NULL", {
  ref_data <- list(previous = list())

  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) ref_data
  )

  expect_error(
    .datom_resolve_ref(gov_conn),
    "current\\.root"
  )
})

test_that("reads from correct key", {
  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) {
      captured_key <<- key
      list(
        current = list(root = "b", prefix = "p/", region = "us-east-1"),
        previous = list()
      )
    }
  )

  .datom_resolve_ref(gov_conn)

  expect_equal(captured_key, "projects/test-project/ref.json")
})

test_that("uses explicit project_name argument over conn$project_name", {
  gov_conn <- mock_datom_conn("gov-client", root = "gov-bucket", prefix = "gov")

  captured_key <- NULL
  local_mocked_bindings(
    .datom_storage_read_json = function(conn, key) {
      captured_key <<- key
      list(
        current = list(root = "b", prefix = "p/", region = "us-east-1"),
        previous = list()
      )
    }
  )

  .datom_resolve_ref(gov_conn, project_name = "explicit-name")

  expect_equal(captured_key, "projects/explicit-name/ref.json")
})


# =============================================================================
# .datom_resolve_ref_from_clone()
# =============================================================================

test_that(".datom_resolve_ref_from_clone reads from local clone", {
  dir <- withr::local_tempdir()
  proj_dir <- fs::path(dir, "projects", "myproj")
  fs::dir_create(proj_dir)
  jsonlite::write_json(
    list(
      current = list(root = "data-bucket", prefix = "data/", region = "us-east-1"),
      previous = list()
    ),
    fs::path(proj_dir, "ref.json"),
    auto_unbox = TRUE
  )

  result <- .datom_resolve_ref_from_clone(as.character(dir), "myproj")
  expect_equal(result$root, "data-bucket")
  expect_equal(result$prefix, "data/")
})

test_that(".datom_resolve_ref_from_clone errors when ref.json missing", {
  dir <- withr::local_tempdir()
  expect_error(
    .datom_resolve_ref_from_clone(as.character(dir), "myproj"),
    "ref.json"
  )
})


# =============================================================================
# Role-aware ref resolution: clone vs storage
# =============================================================================

test_that("developer with a governance clone reads ref.json from governance storage first (decision E)", {
  gov_clone <- withr::local_tempdir()
  proj_dir <- fs::path(gov_clone, "projects", "p")
  fs::dir_create(proj_dir)
  jsonlite::write_json(
    list(
      current = list(root = "data-bucket", prefix = "data/", region = "us-east-1"),
      previous = list()
    ),
    fs::path(proj_dir, "ref.json"),
    auto_unbox = TRUE
  )

  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/",
                           role = "developer")

  storage_called <- FALSE
  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      storage_called <<- TRUE
      list(root = "WRONG", prefix = "WRONG/", region = "us-east-1")
    }
  )

  # (path = NULL: no clone to compare with, so the store-is-out-of-date
  # warning a reader gets is expected here.)
  result <- suppressWarnings(.datom_resolve_data_location(
    store, role = "developer",
    project_name = "p",
    path = NULL,
    gov_local_path = as.character(gov_clone)
  ))

  # Decision E: governance storage first, the source the write check reads,
  # so a clone that is behind cannot leave the connection at an old location.
  expect_equal(result$root, "WRONG")
  expect_true(storage_called)
})

test_that("developer reads the governance clone only when governance storage cannot be read, and says writes stop (decision E)", {
  gov_clone <- withr::local_tempdir()
  proj_dir <- fs::path(gov_clone, "projects", "p")
  fs::dir_create(proj_dir)
  jsonlite::write_json(
    # The store's own location, so the only warning is the clone's.
    list(current = list(type = "s3", root = "data-bucket", prefix = "data/",
                        region = "us-east-1"),
         previous = list()),
    fs::path(proj_dir, "ref.json"), auto_unbox = TRUE
  )
  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/",
                           role = "developer")
  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      stop("governance storage unreachable")
    }
  )

  w <- expect_warning(
    result <- .datom_resolve_data_location(
      store, role = "developer", project_name = "p", path = NULL,
      gov_local_path = as.character(gov_clone)
    ),
    class = "datom_ref_from_clone"
  )
  # From the clone: the fallback with neither readable returns NULL instead.
  expect_equal(result$root, "data-bucket")
  msg <- conditionMessage(w)
  expect_match(msg, "governance clone", fixed = TRUE)
  expect_match(msg, "governance storage unreachable", fixed = TRUE)
  expect_match(msg, "Writes stop until governance storage can be read", fixed = TRUE)
  expect_no_match(msg, "store-configured", fixed = TRUE)
})

test_that("with neither storage nor the clone readable, the store's own location is used, under the older warning", {
  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/",
                           role = "developer")
  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      stop("governance storage unreachable")
    }
  )
  expect_warning(
    result <- .datom_resolve_data_location(
      store, role = "developer", project_name = "p", path = NULL,
      gov_local_path = as.character(withr::local_tempdir())
    ),
    "store-configured data location"
  )
  expect_null(result)
})

test_that("reader (no gov_local_path) reads ref from storage", {
  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/",
                           role = "reader")

  storage_called <- FALSE
  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      storage_called <<- TRUE
      list(root = "data-bucket", prefix = "data/", region = "us-east-1")
    }
  )

  result <- .datom_resolve_data_location(
    store, role = "reader",
    project_name = "p",
    path = NULL,
    gov_local_path = NULL
  )

  expect_equal(result$root, "data-bucket")
  expect_true(storage_called)
})

test_that("developer reads governance storage when the clone has no ref.json", {
  gov_clone <- withr::local_tempdir()  # exists but no projects/p/ref.json

  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/",
                           role = "developer")

  storage_called <- FALSE
  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      storage_called <<- TRUE
      list(root = "data-bucket", prefix = "data/", region = "us-east-1")
    }
  )

  result <- .datom_resolve_data_location(
    store, role = "developer",
    project_name = "p",
    path = NULL,
    gov_local_path = as.character(gov_clone)
  )

  expect_true(storage_called)
  expect_equal(result$root, "data-bucket")
})


# =============================================================================
# Phase 13: .datom_resolve_data_location()
# =============================================================================

test_that("returns NULL when no governance store present", {
  data_comp <- datom_store_s3(
    bucket = "b", access_key = "AK", secret_key = "SK", validate = FALSE
  )
  store <- structure(
    list(governance = NULL, data = data_comp, role = "reader"),
    class = "datom_store"
  )

  result <- .datom_resolve_data_location(store, role = "reader")
  expect_null(result)
})

test_that("returns ref location when no migration (S3)", {
  store <- make_test_store(
    gov_bucket = "gov-bucket",
    data_bucket = "data-bucket", data_prefix = "data/"
  )

  ref_data <- list(
    current = list(root = "data-bucket", prefix = "data/", region = "us-east-1"),
    previous = list()
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) list(root = "data-bucket", prefix = "data/", region = "us-east-1")
  )

  result <- .datom_resolve_data_location(store, role = "reader", project_name = "p")
  expect_equal(result$root, "data-bucket")
  expect_equal(result$prefix, "data/")
})

test_that("reader: warns on migration mismatch", {
  store <- make_test_store(
    data_bucket = "old-bucket", data_prefix = "old/"
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) list(root = "new-bucket", prefix = "new/", region = "us-east-1")
  )

  expect_warning(
    result <- .datom_resolve_data_location(store, role = "reader", project_name = "p"),
    "migrated"
  )
  expect_equal(result$root, "new-bucket")
})

test_that("warns with store root in migration warning", {
  store <- make_test_store(
    data_bucket = "old-bucket", data_prefix = "old/"
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) list(root = "new-bucket", prefix = "new/", region = "us-east-1")
  )

  expect_warning(
    .datom_resolve_data_location(store, role = "reader", project_name = "p"),
    "old-bucket"
  )
})

test_that("developer: auto-pulls and succeeds when project.yaml agrees after pull", {
  dir <- withr::local_tempdir()
  datom_dir <- fs::path(dir, ".datom")
  fs::dir_create(datom_dir)
  yaml::write_yaml(
    list(
      project_name = "p",
      storage = list(
        data = list(type = "s3", root = "new-bucket", prefix = "new/", region = "us-east-1")
      )
    ),
    fs::path(datom_dir, "project.yaml")
  )

  store <- make_test_store(
    data_bucket = "old-bucket", data_prefix = "old/",
    role = "developer"
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) list(root = "new-bucket", prefix = "new/", region = "us-east-1"),
    .datom_git_pull = function(path, pat = NULL) invisible(NULL)
  )

  # Should succeed without error or warning (project.yaml already matches ref)
  result <- expect_no_warning(
    .datom_resolve_data_location(store, role = "developer", project_name = "p", path = as.character(dir))
  )
  expect_equal(result$root, "new-bucket")
})

test_that("developer: the config arriving in the migration pull is format-checked", {
  # This re-read is the ONE copy of project.yaml that the connection-time gate
  # cannot see: the gate runs on the file as it was before the pull, and the pull
  # replaces it. Without a check here, a config written by a newer datom and
  # arriving in a migration pull is the one config never checked -- so the probe
  # starts from a config this build can read and has the pull replace it with one
  # it cannot.
  dir <- withr::local_tempdir()
  datom_dir <- fs::path(dir, ".datom")
  fs::dir_create(datom_dir)

  # The clone starts at the old location, as a clone not yet pulled after a
  # move: ref.json is compared with project.yaml (decision C), so a clone that
  # already named the new location would have nothing to pull.
  config_at <- function(schema_version, root = "new-bucket", prefix = "new/") {
    cfg <- list(
      project_name = "p",
      storage = list(
        data = list(type = "s3", root = root, prefix = prefix,
                    region = "us-east-1")
      )
    )
    if (!is.null(schema_version)) cfg$schema_version <- schema_version
    yaml::write_yaml(cfg, fs::path(datom_dir, "project.yaml"))
  }

  config_at(.datom_project_schema, root = "old-bucket", prefix = "old/")

  store <- make_test_store(
    data_bucket = "old-bucket", data_prefix = "old/",
    role = "developer"
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) {
      list(root = "new-bucket", prefix = "new/", region = "us-east-1")
    },
    # What a pull from a collaborator on a newer datom looks like.
    .datom_git_pull = function(path, pat = NULL) {
      config_at(.datom_project_schema + 1L)
      invisible(NULL)
    }
  )

  err <- expect_error(
    .datom_resolve_data_location(store, role = "developer", project_name = "p",
                                 path = as.character(dir)),
    class = "datom_schema_unsupported"
  )
  expect_match(conditionMessage(err), "project.yaml", fixed = TRUE)
  expect_match(conditionMessage(err),
               paste0("supports up to v", .datom_project_schema))
})

test_that("developer: warns, not stops, when project.yaml still disagrees after pull (R3.6)", {
  dir <- withr::local_tempdir()
  datom_dir <- fs::path(dir, ".datom")
  fs::dir_create(datom_dir)
  # project.yaml points to stale bucket (won't change after pull mock)
  yaml::write_yaml(
    list(
      project_name = "p",
      storage = list(
        data = list(type = "s3", root = "stale-bucket", prefix = "data/", region = "us-east-1")
      )
    ),
    fs::path(datom_dir, "project.yaml")
  )

  store <- make_test_store(
    data_bucket = "old-bucket", data_prefix = "data/",
    role = "developer"
  )

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) list(root = "new-bucket", prefix = "data/", region = "us-east-1"),
    .datom_git_pull = function(path, pat = NULL) invisible(NULL)
  )

  # Until 0.3.0 this stopped. Connecting now warns, so the developer can
  # connect and approve the change; every write stops until the two agree.
  w <- expect_warning(
    result <- suppressMessages(.datom_resolve_data_location(
      store, role = "developer", project_name = "p", path = as.character(dir)
    )),
    class = "datom_location_disagrees_at_connect"
  )
  expect_equal(result$root, "new-bucket")
  msg <- conditionMessage(w)
  expect_match(msg, "root: ref.json new-bucket, project.yaml stale-bucket", fixed = TRUE)
  expect_match(msg, "datom_repo_set_data_store", fixed = TRUE)
})

test_that("warns (not errors) when ref.json is unreadable at conn time", {
  store <- make_test_store(data_bucket = "data-bucket", data_prefix = "data/")

  local_mocked_bindings(
    .datom_s3_client = function(...) list(),
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) cli::cli_abort("Network timeout")
  )

  expect_warning(
    result <- .datom_resolve_data_location(store, role = "reader", project_name = "p"),
    "Could not resolve ref[.]json"
  )
  expect_null(result)
})


# =============================================================================
# .datom_check_location_agrees() (write-time check, R3.6)
# =============================================================================
#
# Replaces .datom_check_ref_current(), which compared ref.json with the
# connection only (root and prefix). These are its unit tests, rewritten: the
# check now also compares project.yaml, over every field. The write routes are
# tested end to end in test-location-agrees.R.

agree_conn <- function(root = "data-bucket", prefix = "data/", region = "us-east-1",
                       yaml_data = list(type = "s3", root = "data-bucket",
                                        prefix = "data/", region = "us-east-1"),
                       env = parent.frame()) {
  dir <- withr::local_tempdir(.local_envir = env)
  fs::dir_create(fs::path(dir, ".datom"))
  yaml::write_yaml(list(project_name = "p", storage = list(data = yaml_data)),
                   fs::path(dir, ".datom", "project.yaml"))
  new_datom_conn(
    project_name = "p", root = root, prefix = prefix, region = region,
    client = NULL, path = as.character(dir), role = "developer",
    gov_root = "gov-bucket", gov_prefix = "gov/", gov_region = "us-east-1",
    gov_client = NULL, backend = "s3"
  )
}

agreeing_ref <- function(...) {
  function(gov_conn, project_name = NULL, ...) {
    utils::modifyList(list(type = "s3", root = "data-bucket", prefix = "data/",
                           region = "us-east-1"), list(...))
  }
}

test_that("passes when ref.json, project.yaml and the connection agree", {
  conn <- agree_conn()
  local_mocked_bindings(.datom_resolve_ref = agreeing_ref())
  expect_no_error(.datom_check_location_agrees(conn))
})

test_that("stops when ref.json differs from the connection, naming the field", {
  for (field in c("root", "prefix", "region", "endpoint")) {
    moved <- switch(field, root = list(root = "new-bucket"), prefix = list(prefix = "new/"),
                    region = list(region = "eu-west-1"),
                    endpoint = list(endpoint = "https://minio.example.org"))
    conn <- agree_conn(yaml_data = utils::modifyList(
      list(type = "s3", root = "data-bucket", prefix = "data/", region = "us-east-1"), moved
    ))
    local_mocked_bindings(.datom_resolve_ref = do.call(agreeing_ref, moved))
    err <- expect_error(.datom_check_location_agrees(conn),
                        class = "datom_location_disagrees", info = field)
    expect_match(conditionMessage(err), paste0(field, ": ref.json"), fixed = TRUE,
                 info = field)
  }
})

test_that("stops when project.yaml differs from ref.json and the connection", {
  conn <- agree_conn(yaml_data = list(type = "s3", root = "data-bucket",
                                      prefix = "other/", region = "us-east-1"))
  local_mocked_bindings(.datom_resolve_ref = agreeing_ref())
  err <- expect_error(.datom_check_location_agrees(conn),
                      class = "datom_location_disagrees")
  msg <- conditionMessage(err)
  expect_match(msg, "prefix: ref.json data/, project.yaml other/", fixed = TRUE)
  # Both ways out are named.
  expect_match(msg, "datom_get_conn", fixed = TRUE)
  expect_match(msg, "datom_repo_set_data_store", fixed = TRUE)
})

test_that("stops on any ref failure at write time, saying why", {
  conn <- agree_conn()
  local_mocked_bindings(
    .datom_resolve_ref = function(gov_conn, project_name = NULL, ...) cli::cli_abort("timeout")
  )
  err <- expect_error(.datom_check_location_agrees(conn),
                      class = "datom_location_unverified")
  expect_match(conditionMessage(err), "Cannot write", fixed = TRUE)
  expect_match(conditionMessage(err), "orphaning", fixed = TRUE)
})

# =============================================================================
# A wrong project name on a gov-attached reader connection
# =============================================================================
#
# CHARACTERIZATION, NOT A GUARANTEE. This test records behaviour datom has today
# and that nothing in the recorded-project-name work changes: recording the
# writer's project name fixes what goes INTO a stored document, and this is a
# wrong name steering the CONNECTION, which is a different failure with a
# different fix. It is written down because it is the one case in that family
# that returns wrong bytes rather than a wrong label, and because reasoning about
# it from the code alone had been the only evidence.
#
# The situation: a reader means project A, has A's location in their store, and
# types B's name. With no governance attached the name is never used for
# resolution and the read is correct. With governance attached the name selects
# which `ref.json` is read, B is registered, and the connection is repointed at
# B's namespace -- reported as a data MIGRATION, which is exactly what a genuine
# migration looks like, so the message does not distinguish the two.
#
# If this test starts failing because the connection is no longer repointed, that
# is the hazard being fixed and the test should become the assertion of the fix.

# One real datom project: local store, real repo, one table with recognisable
# values. Heavier than the mocked tests above on purpose -- the claim is that data
# comes back from the wrong namespace, which no mock can show.
ref_local_project <- function(root, label, values, env = parent.frame()) {
  store_dir <- fs::path(root, paste0("store-", label))
  repo_dir  <- fs::path(root, paste0("repo-", label))
  bare_dir  <- fs::path(root, paste0("remote-", label, ".git"))
  fs::dir_create(c(store_dir, bare_dir))
  git2r::init(bare_dir, bare = TRUE)

  store <- datom_store(
    data = datom_store_local(as.character(store_dir)),
    github_pat = "ref-test-token",
    data_repo_url = as.character(bare_dir),
    validate = FALSE
  )

  suppressMessages({
    datom_init_repo(as.character(repo_dir), label, store)
    conn <- datom_get_conn(as.character(repo_dir), store)
    datom_write(conn, data = data.frame(id = 1:3, v = values), name = "dm")
  })

  list(store_dir = as.character(store_dir), conn = conn)
}

test_that("a reader's mistyped project name can resolve another project's data", {
  skip_if_not_installed("git2r")

  root <- withr::local_tempdir()
  a <- ref_local_project(root, "project-a", c("A1", "A2", "A3"))
  b <- ref_local_project(root, "project-b", c("B1", "B2", "B3"))

  # Governance storage with only project-b registered. The `datom/` segment is
  # mandatory in every storage key, which is why it appears in the path.
  gov_dir <- fs::path(root, "gov")
  fs::dir_create(fs::path(gov_dir, "datom", "projects", "project-b"))
  jsonlite::write_json(
    list(current = list(type = "local", root = b$store_dir), previous = list()),
    fs::path(gov_dir, "datom", "projects", "project-b", "ref.json"),
    auto_unbox = TRUE
  )

  # The reader's own store holds project-a's location -- what they meant to read.
  reader_store <- datom_store(
    data = datom_store_local(as.character(a$store_dir)),
    governance = datom_store_local(as.character(gov_dir)),
    validate = FALSE
  )

  conn <- NULL
  expect_warning(
    conn <- datom_get_conn(store = reader_store, project_name = "project-b"),
    "migrated"
  )

  # The connection now points at project-b's namespace, not the one the reader
  # configured.
  expect_identical(fs::path(conn$root), fs::path(b$store_dir))

  # And the data that comes back is project-b's.
  expect_identical(datom_read(conn, "dm")$v, c("B1", "B2", "B3"))

  # For contrast: the same mistyped label with NO governance store reads project
  # a's data correctly, because the name is then never used to resolve a location.
  # This is what makes the hazard specific to a gov-attached reader.
  plain_store <- datom_store(
    data = datom_store_local(as.character(a$store_dir)),
    validate = FALSE
  )
  plain <- datom_get_conn(store = plain_store, project_name = "project-b")
  expect_identical(datom_read(plain, "dm")$v, c("A1", "A2", "A3"))
})
