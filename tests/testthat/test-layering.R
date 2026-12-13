# datom's functions are grouped into blocks, listed bottom to top in
# layering/blocks.txt. A function may call its own block and earlier blocks,
# never a later one. Calls that still go the wrong way are listed in
# layering/allowed-calls.txt; that list may only shrink.
# Helpers: helper-layering.R.

test_that("no call goes to a later block unless it is on the allowed list", {
  skip_on_cran()
  skip_if_not_installed("codetools")
  # setup.R swaps .datom_s3_client for a network guard and keeps the real one.
  originals <- if (exists(".datom_s3_client_orig")) {
    list(.datom_s3_client = .datom_s3_client_orig)
  } else {
    list()
  }
  graph <- layering_graph(originals = originals)
  # Without source references (a plain R CMD check, or an install without
  # R_KEEP_PKG_SOURCE) no function has a file, so there is nothing to place.
  if (all(is.na(graph$file_of))) skip("no source references kept")
  blocks <- layering_read_blocks(test_path("layering", "blocks.txt"))
  allowed <- layering_read_allowed(test_path("layering", "allowed-calls.txt"))
  expect_identical(layering_problems(graph, blocks, allowed), character())
})

# The refusals, on a made-up package of three files in two blocks.
fake_blocks <- function() {
  list(
    order = c("low", "high"),
    file_block = c("a.R" = "low", "b.R" = "high", "c.R" = "high"),
    purpose = list(low = character(), high = character())
  )
}
fake_graph <- function(edges = data.frame(from = "hi", to = "lo")) {
  list(
    fns = c("lo", "hi", "hi2"),
    file_of = c(lo = "a.R", hi = "b.R", hi2 = "c.R"),
    edges = edges
  )
}

test_that("the layering check passes a call to an earlier block", {
  expect_identical(layering_problems(fake_graph(), fake_blocks(), character()), character())
})

test_that("the layering check refuses a new wrong-way call", {
  g <- fake_graph(data.frame(from = "lo", to = "hi"))
  expect_match(layering_problems(g, fake_blocks(), character()),
               "^wrong-way call lo -> hi: \\[low\\] calls \\[high\\]")
  expect_identical(layering_problems(g, fake_blocks(), "lo -> hi"), character())
})

test_that("the layering check refuses an allowed call that no longer goes the wrong way", {
  expect_match(layering_problems(fake_graph(), fake_blocks(), "lo -> hi"),
               "lists lo -> hi, which is no longer a wrong-way call")
})

test_that("the layering check refuses a file missing from the block list", {
  b <- fake_blocks()
  b$file_block <- b$file_block[names(b$file_block) != "c.R"]
  expect_identical(layering_problems(fake_graph(), b, character()),
                   "c.R holds functions but is not in blocks.txt")
})

test_that("the layering check refuses a listed file that holds no function", {
  b <- fake_blocks()
  b$file_block <- c(b$file_block, "gone.R" = "low")
  expect_identical(layering_problems(fake_graph(), b, character()),
                   "gone.R is in blocks.txt but holds no function")
})

test_that("the layering check refuses when some functions have no source file", {
  g <- fake_graph()
  g$file_of[["hi2"]] <- NA_character_
  expect_match(layering_problems(g, fake_blocks(), character()),
               "^no source file for 1 of 3 functions.*hi2$")
})

test_that("each block's notes steering rule lists exactly that block's files", {
  # .kiro/ is not shipped, so this runs under devtools::test() only.
  steering <- test_path("..", "..", ".kiro", "steering")
  notes <- test_path("..", "..", "dev", "notes")
  if (!dir.exists(steering) || !dir.exists(notes)) skip("no .kiro/steering or dev/notes here")
  blocks <- layering_read_blocks(test_path("layering", "blocks.txt"))
  expect_identical(layering_notes_problems(steering, notes, blocks), character())
})

test_that("the notes-pattern check refuses a missing, extra or absent file", {
  dir <- withr::local_tempdir()
  steering <- file.path(dir, "steering")
  notes <- file.path(dir, "notes")
  dir.create(steering)
  dir.create(notes)
  lapply(file.path(notes, c("low.md", "high.md")), function(f) writeLines("x", f))
  writeLines(c("---", "fileMatchPattern: ['**/R/a.R', '**/R/gone.R']", "---"),
             file.path(steering, "notes-low.md"))
  b <- list(order = c("low", "high"), file_block = c("a.R" = "low", "z.R" = "low", "b.R" = "high"))
  expect_setequal(layering_notes_problems(steering, notes, b), c(
    "notes-low.md does not list z.R",
    "notes-low.md lists gone.R, not in [low]",
    "dev/notes/high.md has no steering rule notes-high.md"
  ))
})

test_that("blocks.txt is read in order, with purposes, and refuses a file listed twice", {
  path <- withr::local_tempfile(lines = c(
    "# comment", "[low]", "> The bottom.", "a.R", "", "[empty]", "[high]", "b.R"
  ))
  b <- layering_read_blocks(path)
  expect_identical(b$order, c("low", "empty", "high"))
  expect_identical(b$file_block, c("a.R" = "low", "b.R" = "high"))
  expect_identical(b$purpose$low, "The bottom.")
  path2 <- withr::local_tempfile(lines = c("[low]", "a.R", "[high]", "a.R"))
  expect_error(layering_read_blocks(path2), "listed twice: a.R")
})
