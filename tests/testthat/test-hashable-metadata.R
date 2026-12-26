# datom-mv1, the version id computed from values (R1, R2.2). The vectors in
# fixtures/mv1_vectors.json fix the method: a mismatch is a bug in the package,
# and the file is never edited.

mv1_vectors <- function() {
  jsonlite::read_json(testthat::test_path("fixtures", "mv1_vectors.json"))
}

# The id the package gives a vector's document, named as datom would name it.
vector_id <- function(vector) {
  doc <- jsonlite::parse_json(vector$document)
  doc$version_algo <- "datom-mv1"
  .datom_compute_metadata_sha(doc)
}

# The id over one custom value.
custom_id <- function(x) .datom_mv1_id(list(custom = x))

test_that("the package gives the pinned id for all 35 vectors", {
  vectors <- mv1_vectors()
  expect_length(vectors, 35L)
  names <- vapply(vectors, function(v) v$name, "")
  expect_identical(
    stats::setNames(vapply(vectors, vector_id, ""), names),
    stats::setNames(vapply(vectors, function(v) v$version_id, ""), names)
  )
})

test_that("the package matches the standalone mv1 reference", {
  candidates <- c(
    file.path("dev", "datom_mv1_reference.R"),
    testthat::test_path("..", "..", "dev", "datom_mv1_reference.R"),
    testthat::test_path("dev", "datom_mv1_reference.R")
  )
  hit <- candidates[file.exists(candidates)]
  skip_if(length(hit) == 0, "reference script absent (e.g. CRAN, dev/ Rbuildignored)")
  ref <- new.env()
  # The script reads a file named on the command line when run; not here.
  ref$commandArgs <- function(...) character()
  sys.source(hit[[1]], envir = ref)

  expect_setequal(.datom_metadata_identity_fields,
                  get("identity", envir = ref, inherits = FALSE))

  data <- data.frame(id = 1:3, val = c("a", "b", "c"))
  documents <- list(
    .datom_build_metadata(data, "sha"),
    .datom_build_metadata(data["id"], "sha"),
    .datom_build_metadata(
      data, "sha", table_type = "imported", original_file_sha = "f00d",
      parents = list(list(source = "P", table = "t", version = "v",
                          data_sha = "d")),
      source_lineage = list(list(project = "P", table = "t",
                                 version_sha = "d")),
      custom = list(n = c(0.1 + 0.2, -0, 4e-05), named = c(b = 2, a = 1),
                    one = list("x"), none = list(),
                    nothing = stats::setNames(list(), character()),
                    accent = "caf\u00e9", flag = TRUE)
    ),
    .datom_build_set_metadata(
      list(members = list(list(id = list(project = "P", name = "dm",
                                         kind = "table", version = "v"))))
    )
  )
  for (document in documents) {
    parsed <- jsonlite::parse_json(.datom_to_json(document))
    expect_identical(.datom_compute_metadata_sha(document),
                     ref$version_id(parsed))
    expect_identical(.datom_compute_metadata_sha(parsed),
                     ref$version_id(parsed))
  }
})

test_that("a document is hashed by the method it names", {
  meta <- list(data_sha = "abc", hash_algo = "datom-cv1", kind = "table")
  before_mv1 <- .datom_compute_metadata_sha(meta)
  mv1 <- .datom_compute_metadata_sha(c(meta, version_algo = "datom-mv1"))

  expect_identical(before_mv1, .datom_metadata_sha_from_fields(meta))
  expect_identical(mv1, .datom_mv1_id(meta))
  expect_false(identical(mv1, before_mv1))

  err <- expect_error(
    .datom_compute_metadata_sha(c(meta, version_algo = "datom-mv9")),
    class = "datom_version_algo_unknown"
  )
  text <- gsub("\\s+", " ", cli::ansi_strip(conditionMessage(err)))
  expect_match(text, "datom-mv9", fixed = TRUE)
  expect_match(text, paste("Installed datom is",
                           utils::packageVersion("datom")), fixed = TRUE)
})

test_that("a value is encoded by its shape", {
  # A vector of length other than one is an array; one value is not.
  expect_identical(custom_id(c("a", "b")), custom_id(list("a", "b")))
  expect_identical(custom_id(character()), custom_id(list()))
  expect_false(identical(custom_id("a"), custom_id(list("a"))))
  # A number is its double; TRUE is not 1.
  expect_identical(custom_id(1L), custom_id(1))
  expect_identical(custom_id(-0), custom_id(0))
  expect_false(identical(custom_id(1), custom_id(TRUE)))
  # An object is not an array, and its order does not count.
  expect_false(identical(custom_id(stats::setNames(list(), character())),
                         custom_id(list())))
  expect_identical(custom_id(list(a = 1, b = 2)), custom_id(list(b = 2, a = 1)))
  expect_false(identical(custom_id(list(1, 2)), custom_id(list(2, 1))))
  # A lone column name is a list of one, in `colnames` only.
  expect_identical(.datom_mv1_id(list(colnames = "x")),
                   .datom_mv1_id(list(colnames = list("x"))))
})

test_that("how text is marked does not change the id", {
  # e-acute marked Latin-1 is one byte, which compares after the UTF-8 bytes of
  # e-circumflex; its own UTF-8 bytes compare before them.
  acute <- iconv("\u00e9", "UTF-8", "latin1")
  expect_identical(Encoding(acute), "latin1")

  expect_identical(custom_id(acute), custom_id("\u00e9"))
  expect_identical(
    custom_id(stats::setNames(list(1, 2), c("\u00ea", acute))),
    custom_id(stats::setNames(list(1, 2), c("\u00ea", "\u00e9")))
  )
})

test_that("a value with no rule is refused rather than hashed some way", {
  refused <- list(
    named_vector = c(a = 1, b = 2),
    named_scalar = c(a = "x"),
    missing = NA,
    missing_in_a_vector = c("a", NA),
    nan = NaN,
    blank_name = stats::setNames(list(1), ""),
    missing_name = stats::setNames(list(1, 2), c("a", NA)),
    repeated_name = list(a = 1, a = 2),
    classed = factor("a"),
    matrix = matrix(1),
    complex = 1i,
    a_function = mean
  )
  for (name in names(refused)) {
    expect_error(custom_id(refused[[name]]), class = "datom_mv1_unencodable",
                 label = name)
  }
})
