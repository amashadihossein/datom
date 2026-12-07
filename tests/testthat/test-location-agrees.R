# Writes go only where governance and the data repo agree (R3.6, R3.9, AC12,
# AC16): every write route stops before changing anything unless ref.json,
# project.yaml and the connection name the same location; connecting warns; the
# approve command (datom_repo_set_data_store()) lets the next write through.
#
# On a governed local project (helper-interrupt.R). Region and endpoint do not
# exist for a local folder, so the full field matrix on those two is in
# test-ref.R's unit tests of .datom_check_location_agrees(); here the matrix is
# root and prefix, each of the three records as the odd one out.

la_data <- function(n = 3L) data.frame(id = seq_len(n), val = letters[seq_len(n)])

la_snapshot <- function(fx) {
  list(clone = snapshot_clone(fx$repo), remote = snapshot_remote(fx),
       storage = snapshot_storage(fx))
}

# Make one record name a different location: "ref" (ref.json alone), "yaml"
# (project.yaml alone, committed as a teammate's push would arrive), or "conn"
# (the connection alone). `field` is "root" or "prefix".
la_make_odd <- function(fx, odd, field) {
  here <- .datom_location_record(fx$store$data)
  other <- here
  other[[field]] <- switch(field,
                           root = file.path(fx$root, "elsewhere"),
                           prefix = "elsewhere/")
  if (identical(odd, "ref")) {
    write_governed_ref(fx, other)
  } else if (identical(odd, "yaml")) {
    yaml_path <- file.path(fx$repo, ".datom", "project.yaml")
    cfg <- yaml::read_yaml(yaml_path)
    cfg$storage$data <- other
    yaml::write_yaml(cfg, yaml_path)
    git_commit_files(fx$repo, ".datom/project.yaml", "teammate edits the location",
                     push = FALSE)
  } else {
    fx$conn[[field]] <- other[[field]]
  }
  fx
}

test_that("a governed project whose three records agree writes as usual", {
  fx <- local_governed_project()
  expect_no_error(suppressMessages(datom_write(fx$conn, la_data(), "dm")))
  expect_equal(nrow(suppressMessages(datom_read(fx$conn, "dm"))), 3L)
})

test_that("datom_write() stops before changing anything when any one record names another location (R3.6, AC12)", {
  for (field in c("root", "prefix")) {
    for (odd in c("ref", "yaml", "conn")) {
      local({
        fx <- local_governed_project()
        suppressMessages(datom_write(fx$conn, la_data(3L), "dm"))
        fx <- la_make_odd(fx, odd, field)
        before <- la_snapshot(fx)
        err <- expect_error(
          suppressMessages(datom_write(fx$conn, la_data(5L), "dm")),
          class = "datom_location_disagrees",
          info = paste(field, odd)
        )
        expect_match(conditionMessage(err), paste0(field, ": ref.json"), fixed = TRUE,
                     info = paste(field, odd))
        expect_identical(la_snapshot(fx), before, info = paste(field, odd))
      })
    }
  }
})

test_that("every other write route stops on a disagreement: the check is in the entry check (R3.6)", {
  routes <- list(
    name_only = function(fx) datom_write(fx$conn, name = "dm"),
    mirror_all = function(fx) datom_write(fx$conn),
    validate_fix = function(fx) datom_validate(fx$conn, fix = TRUE)
  )
  for (nm in names(routes)) {
    local({
      fx <- local_governed_project()
      suppressMessages(datom_write(fx$conn, la_data(), "dm"))
      fx <- la_make_odd(fx, "ref", "prefix")
      before <- la_snapshot(fx)
      expect_error(suppressMessages(routes[[nm]](fx)),
                   class = "datom_location_disagrees", info = nm)
      expect_identical(la_snapshot(fx), before, info = nm)
    })
  }
})

test_that("datom_sync() stops on a disagreement before its publish (R3.6)", {
  skip_if_not_installed("rio")
  fx <- local_governed_project()
  fs::dir_create(file.path(fx$repo, "input_files"))
  utils::write.csv(la_data(), file.path(fx$repo, "input_files", "t1.csv"),
                   row.names = FALSE)
  scan <- suppressMessages(datom_sync_manifest(fx$conn))
  fx <- la_make_odd(fx, "ref", "prefix")
  before <- la_snapshot(fx)
  expect_error(suppressMessages(datom_sync(fx$conn, scan)),
               class = "datom_location_disagrees")
  expect_identical(la_snapshot(fx), before)
})

test_that("datom_write_set() stops on a disagreement (R3.6)", {
  fx <- local_governed_project(mode = "product", set = "adam")
  suppressMessages(datom_write(fx$conn, data = datom_example_data("dm"), name = "dm"))
  version <- datom_history(fx$conn, "dm", short_hash = FALSE)$version[[1L]]
  members <- list(datom_member(fx$conn, "dm", version, tags = list(type = "input")))
  fx <- la_make_odd(fx, "ref", "prefix")
  before <- la_snapshot(fx)
  expect_error(
    suppressMessages(datom_write_set(fx$conn, members, tags = list(description = "x"))),
    class = "datom_location_disagrees"
  )
  expect_identical(la_snapshot(fx), before)
})

test_that("a write stops when ref.json cannot be read (R3.6)", {
  fx <- local_governed_project()
  fs::file_delete(file.path(fx$gov_dir, "datom", "projects", "P", "ref.json"))
  before <- la_snapshot(fx)
  expect_error(suppressMessages(datom_write(fx$conn, la_data(), "dm")),
               class = "datom_location_unverified")
  expect_identical(la_snapshot(fx), before)
})

test_that("after a change to ref.json alone, connecting warns and connects; the approve command lets the next write through (R3.6, AC12)", {
  fx <- local_governed_project()
  suppressMessages(datom_write(fx$conn, la_data(3L), "dm"))
  # Governance moves the data: the bytes are copied, then ref.json switched.
  new_dir <- file.path(fx$root, "moved-storage")
  fs::dir_copy(file.path(fx$root, "storage"), new_dir)
  new_store <- datom_store_local(new_dir, validate = FALSE)
  write_governed_ref(fx, .datom_location_record(new_store))

  w <- expect_warning(
    conn <- suppressMessages(datom_get_conn(fx$repo, fx$store)),
    class = "datom_location_disagrees_at_connect"
  )
  expect_equal(conn$root, new_store$path)
  expect_error(suppressMessages(datom_write(conn, la_data(4L), "lb")),
               class = "datom_location_disagrees")

  suppressMessages(datom_repo_set_data_store(conn, new_store))
  expect_no_error(suppressMessages(datom_write(conn, la_data(4L), "lb")))
  expect_true(fs::dir_exists(file.path(new_dir, "datom", "lb")))
})

test_that("a credentials-only developer after a change to ref.json alone: pulls, warns, connects, approves, writes (decision C)", {
  fx <- local_governed_project()
  creds <- datom_store(governance = fx$store$governance,
                       data = datom_store_s3_creds(access_key = "AKIA", secret_key = "sec"),
                       data_repo_url = fx$store$data_repo_url,
                       gov_repo_url = fx$gov_repo_url)
  new_dir <- file.path(fx$root, "moved-storage")
  dir.create(new_dir)
  new_store <- datom_store_local(new_dir, validate = FALSE)
  write_governed_ref(fx, .datom_location_record(new_store))

  pulled <- 0L
  real_pull <- .datom_git_pull
  local_mocked_bindings(.datom_git_pull = function(...) {
    pulled <<- pulled + 1L
    real_pull(...)
  })
  expect_warning(
    conn <- suppressMessages(datom_get_conn(fx$repo, creds)),
    class = "datom_location_disagrees_at_connect"
  )
  expect_gte(pulled, 1L)
  expect_equal(conn$root, new_store$path)

  suppressMessages(datom_repo_set_data_store(conn, new_store))
  expect_no_error(suppressMessages(datom_write(conn, la_data(), "dm")))
})

test_that("a proper move needs no approval: ref.json and project.yaml both moved, the reconnect writes (R3.6)", {
  fx <- local_governed_project()
  new_dir <- file.path(fx$root, "moved-storage")
  dir.create(new_dir)
  new_store <- datom_store_local(new_dir, validate = FALSE)
  # The move: governance's ref.json and the data repo's project.yaml.
  suppressMessages(datom_repo_set_data_store(fx$conn, new_store))
  write_governed_ref(fx, .datom_location_record(new_store))

  expect_no_warning(conn <- suppressMessages(datom_get_conn(fx$repo, fx$store)))
  expect_no_error(suppressMessages(datom_write(conn, la_data(), "dm")))
})

test_that("a governance clone behind storage: connect follows storage and the write goes through (decision E)", {
  clone_dir <- withr::local_tempdir()
  fx <- local_governed_project(store_gov_local_path = clone_dir)
  # The clone still names the old location; storage and project.yaml the new.
  old_record <- .datom_location_record(fx$store$data)
  clone_ref <- file.path(clone_dir, "projects", "P", "ref.json")
  dir.create(dirname(clone_ref), recursive = TRUE)
  jsonlite::write_json(list(current = old_record, previous = list()), clone_ref,
                       auto_unbox = TRUE)
  new_dir <- file.path(fx$root, "moved-storage")
  dir.create(new_dir)
  new_store <- datom_store_local(new_dir, validate = FALSE)
  suppressMessages(datom_repo_set_data_store(fx$conn, new_store))
  write_governed_ref(fx, .datom_location_record(new_store))

  conn <- suppressMessages(datom_get_conn(fx$repo, fx$store))
  expect_equal(conn$root, new_store$path)
  expect_no_error(suppressMessages(datom_write(conn, la_data(), "dm")))
})

test_that("after a move off MinIO, from S3 to a local folder, or onto MinIO, approved once, the write check passes (R3.9, AC16)", {
  # The write check is what a write meets first; a full S3 write needs a fake
  # S3 service, so the approved move is checked at that check. The local move
  # above carries a real write through.
  minio <- datom_store_s3(bucket = "b", access_key = "K", secret_key = "S",
                          endpoint = "https://minio.example.org", validate = FALSE)
  aws <- datom_store_s3(bucket = "b", region = "eu-west-1", access_key = "K",
                        secret_key = "S", validate = FALSE)
  moves <- list(
    off_minio = list(from = minio, to = aws),
    s3_to_local = list(from = aws, to = NULL),
    onto_minio = list(from = aws, to = minio)
  )
  for (nm in names(moves)) {
    local({
      fx <- local_governed_project()
      to <- moves[[nm]]$to %||%
        datom_store_local(fs::dir_create(file.path(fx$root, "local-dest")), validate = FALSE)
      # Start the clone at the move's source, as datom_init_repo() would have.
      yaml_path <- file.path(fx$repo, ".datom", "project.yaml")
      cfg <- yaml::read_yaml(yaml_path)
      cfg$storage$data <- .datom_location_record(moves[[nm]]$from)
      yaml::write_yaml(cfg, yaml_path)
      git_commit_files(fx$repo, ".datom/project.yaml", "at the source", push = FALSE)
      # Governance moves the data; the connection follows ref.json.
      write_governed_ref(fx, .datom_location_record(to))
      conn <- fx$conn
      rec <- .datom_location_record(to)
      conn$backend <- rec$type
      conn$root <- rec$root
      conn$prefix <- rec$prefix
      conn$region <- rec$region %||% "us-east-1"
      conn$endpoint <- rec$endpoint
      expect_error(.datom_check_location_agrees(conn),
                   class = "datom_location_disagrees", info = nm)

      local_mocked_bindings(.datom_push_naming_unpublished = function(...) invisible(character()))
      suppressMessages(datom_repo_set_data_store(conn, to))
      expect_no_error(.datom_check_location_agrees(conn), message = nm)
      # Nothing of the old location is left behind.
      recorded <- yaml::read_yaml(yaml_path)$storage$data
      expect_identical(recorded, rec, info = nm)
    })
  }
})
test_that("the 'Data was migrated' warning shows at connect, not at every write", {
  # ref.json records an earlier location: connecting says so once; the write
  # check reads ref.json again and must not repeat it on every write.
  fx <- local_governed_project()
  path <- write_governed_ref(fx, .datom_location_record(fx$store$data))
  ref <- jsonlite::read_json(path)
  ref$previous <- list(list(type = "local", root = "/old/place", sunset_at = "2099-01-01"))
  jsonlite::write_json(ref, path, auto_unbox = TRUE, pretty = TRUE)
  expect_warning(
    conn <- suppressMessages(datom_get_conn(fx$repo, fx$store)),
    "Data was migrated from"
  )
  warned <- character()
  withCallingHandlers(
    suppressMessages(datom_write(conn, data = data.frame(id = 1:3), name = "dm")),
    warning = function(w) {
      warned <<- c(warned, conditionMessage(w))
      invokeRestart("muffleWarning")
    }
  )
  expect_false(any(grepl("Data was migrated", warned, fixed = TRUE)))
})
