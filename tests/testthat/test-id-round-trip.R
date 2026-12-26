# A version id is the same from memory, the clone, storage and git, in any
# locale (R4.4, R10.3, R10.4).

cafe <- "caf\u00e9"

# Every kind of custom value a write accepts, with accented text in values and
# in a name. Names that hold accents go through setNames(), which keeps their
# encoding mark in a session without a UTF-8 locale.
every_kind <- function() {
  list(
    text = paste(cafe, "{x} \"q\" \\ /"),
    number = 0.1 + 0.2, small = 4e-05, large = 2^53, zero = -0, whole = 3L,
    flag = TRUE,
    date = as.Date("2026-01-02"),
    first_day = as.Date("1000-01-01"), last_day = as.Date("9999-12-31"),
    factor = factor(cafe),
    ordered = factor("lo", levels = c("lo", "hi"), ordered = TRUE),
    vector = c(1, 2), named = c(low = 0.1, high = 0.9),
    list = list("safety"),
    nested = list(a = list(b = c("x", "y"))),
    accent_name = stats::setNames(list(1), cafe),
    empty_vector = character(), empty_list = list(),
    empty_object = stats::setNames(list(), character())
  )
}

# The version `name` is at, which the write computed from memory and recorded.
# The clone's document, storage's, the version's snapshot and the document at
# the commit must all give that id, and history must name the commit.
expect_one_id <- function(fx, name) {
  history <- datom_history(fx$conn, name, short_hash = FALSE)
  id <- history$version[[1L]]
  rel <- paste0(name, "/metadata.json")
  commit <- unname(.datom_git_commit_shas_by_version(fx$repo, name)[id])
  documents <- list(
    clone = jsonlite::read_json(file.path(fx$repo, rel)),
    storage = .datom_storage_read_json(
      fx$conn, .datom_artifact_meta_key(name, "metadata")
    ),
    snapshot = .datom_storage_read_json(
      fx$conn, .datom_artifact_snapshot_key(name, id)
    ),
    git = .datom_metadata_at_commit(git2r::repository(fx$repo), commit, rel)
  )
  testthat::expect_identical(
    vapply(documents, .datom_compute_metadata_sha, ""),
    stats::setNames(rep(id, 4L), names(documents)),
    label = name
  )
  testthat::expect_identical(history$commit_sha[[1L]], commit, label = name)
  id
}

# An imported table, a table with every kind of custom value, a table derived
# from both, and a set, each checked every way. Returns their version ids.
write_one_of_each <- function(env = parent.frame()) {
  fx <- local_interrupt_project(env = env)
  input <- file.path(fx$repo, "input_files")
  dir.create(input, showWarnings = FALSE)
  # Plain ASCII: a session without a UTF-8 locale refuses anything else read
  # from a CSV.
  utils::write.csv(data.frame(id = 1:3, v = c("a", "b", "c")),
                   file.path(input, "imported.csv"), row.names = FALSE)
  suppressMessages(datom_sync(
    fx$conn, suppressMessages(datom_sync_manifest(fx$conn))
  ))

  custom <- suppressMessages(datom_write(
    fx$conn, stats::setNames(data.frame(1.5), cafe), "custom",
    metadata = every_kind(), message = cafe
  ))
  expect_identical(
    custom$metadata_sha,
    datom_history(fx$conn, "custom", short_hash = FALSE)$version[[1L]]
  )

  imported <- datom_parent(
    fx$conn, "imported",
    datom_history(fx$conn, "imported", short_hash = FALSE)$version[[1L]]
  )
  # What a hand-built record can carry: an extra lineage field, and values with
  # a class or a name.
  imported$source_lineage[[1L]]$note <- I(paste(cafe, "{y}"))
  other <- datom_parent(fx$conn, "custom", custom$metadata_sha)
  other$version <- c(named = other$version)
  derived <- suppressMessages(datom_write(
    fx$conn, data.frame(x = factor(cafe)), "derived",
    parents = list(other, imported)
  ))

  product <- local_interrupt_project(mode = "product", set = "s", env = env)
  table <- suppressMessages(datom_write(product$conn, data.frame(a = 1), "t"))
  member <- datom_member(product$conn, "t", table$metadata_sha,
                         tags = stats::setNames(list(cafe), cafe))
  set <- suppressMessages(datom_write_set(
    product$conn, list(member), tags = list(label = cafe), message = cafe
  ))

  ids <- c(
    imported = expect_one_id(fx, "imported"),
    custom = expect_one_id(fx, "custom"),
    derived = expect_one_id(fx, "derived"),
    table = expect_one_id(product, "t"),
    set = expect_one_id(product, "s")
  )
  expect_identical(unname(ids[c("derived", "set")]),
                   c(derived$metadata_sha, set$metadata_sha))
  ids
}

test_that("a version id is the same from memory, clone, storage and git, in any locale", {
  skip_if_no_git2r()
  skip_if_not_installed("rio")

  utf8 <- write_one_of_each()
  withr::local_locale(c(LC_CTYPE = "C"))
  expect_identical(write_one_of_each(), utf8)
})

test_that("no id depends on how the session sorts", {
  # testthat sorts as the C locale does, "B" before "a". Most sessions do not.
  doc <- list(custom = list(alpha = 1, Beta = 2), version_algo = "datom-mv1")
  tags <- list(alpha = c("a", "B"), Beta = list("a", "B"))
  member <- function(name) {
    list(id = list(project = "P", name = name, kind = "table", version = "v"))
  }
  made <- function() {
    list(.datom_compute_metadata_sha(doc), .datom_sv1_map(tags),
         .datom_tidy_tag_map(tags),
         .datom_order_set_members(list(member("a"), member("B"))))
  }
  as_c <- withr::with_collate("C", made())
  suppressWarnings(withr::local_collate("en_US.UTF-8"))
  skip_if_not(identical(sort(c("B", "a")), c("a", "B")),
              "no locale here sorts a before B")
  expect_identical(made(), as_c)
})

# --- Generated values -----------------------------------------------------------

random_text <- function() {
  pool <- c(1:31, 32:126, 0xC0:0x17F, 0x3B1:0x3C9, 0x4E00:0x4E40,
            0x1F600:0x1F620, 0x2028, 0x2029, 0xFEFF)
  intToUtf8(sample(pool, sample(0:12, 1L), replace = TRUE))
}

# Three names that cannot collide or be blank.
random_names <- function() paste0(1:3, c(random_text(), random_text(), random_text()))

random_number <- function() {
  switch(sample(6L, 1L),
    {
      bits <- readBin(as.raw(sample(0:255, 8L, replace = TRUE)), "double",
                      endian = "little")
      if (is.finite(bits)) bits else 0.5
    },
    stats::runif(1L),
    signif(stats::runif(1L), sample(1:17, 1L)) * 10^sample(-20:20, 1L),
    as.double(sample(-1000000:1000000, 1L)),
    sample(c(-0, 2^53, 1e15, 1e5, .Machine$double.xmax, 2^-1074), 1L),
    sample.int(.Machine$integer.max, 1L)
  )
}

random_numbers <- function(n) {
  vapply(seq_len(n), function(i) as.double(random_number()), numeric(1L))
}

random_value <- function(depth = 0L) {
  nests <- if (depth < 2L) 2 else 0
  kind <- sample(
    c("number", "numbers", "text", "flag", "date", "factor", "named", "list",
      "object", "empty"),
    1L, prob = c(4, 3, 3, 1, 1, 1, 2, nests, nests, 1)
  )
  switch(kind,
    number = random_number(),
    numbers = random_numbers(sample(2:6, 1L)),
    text = random_text(),
    flag = sample(c(TRUE, FALSE), 1L),
    date = as.Date("1000-01-01") + sample.int(3000000L, 1L),
    factor = factor(random_text()),
    named = stats::setNames(random_numbers(3L), random_names()),
    list = lapply(seq_len(sample(0:4, 1L)), function(i) random_value(depth + 1L)),
    object = stats::setNames(
      lapply(1:3, function(i) random_value(depth + 1L)), random_names()
    ),
    empty = list(character(), list(),
                 stats::setNames(list(), character()))[[sample(3L, 1L)]]
  )
}

# The numbers in a value, in order, as the doubles they stand for.
numbers_in <- function(x) {
  if (is.list(x)) return(unlist(lapply(x, numbers_in), use.names = FALSE))
  # Adding zero: -0 is stored as 0.
  if (is.numeric(x)) return(as.double(x) + 0)
  NULL
}

count_values <- function(x) {
  if (is.list(x)) return(sum(vapply(x, count_values, numeric(1L))))
  1
}

test_that("hundreds of generated values keep their id and numbers through a write", {
  skip_if_no_git2r()
  withr::local_seed(20261224)
  fx <- local_interrupt_project()
  custom <- stats::setNames(
    lapply(seq_len(300L), function(i) random_value()), paste0("v", seq_len(300L))
  )

  written <- suppressMessages(
    datom_write(fx$conn, data.frame(a = 1), "t", metadata = custom)
  )

  expect_identical(expect_one_id(fx, "t"), written$metadata_sha)
  read <- list(
    clone = jsonlite::read_json(file.path(fx$repo, "t", "metadata.json"))$custom,
    storage = .datom_storage_read_json(
      fx$conn, .datom_artifact_meta_key("t", "metadata")
    )$custom
  )
  numbers <- numbers_in(custom)
  for (copy in names(read)) {
    expect_identical(writeBin(numbers_in(read[[copy]]), raw()),
                     writeBin(numbers, raw()), label = copy)
  }
  # What reached the write, so the test cannot pass on refused or empty input.
  expect_gt(count_values(read$clone), 500)
  expect_gt(length(numbers), 200)
})
