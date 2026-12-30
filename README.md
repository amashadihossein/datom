
<!-- README.md is generated from README.Rmd. Please edit that file -->

# datom <img src="man/figures/logo.svg" align="right" height="139" alt="" />

<!-- badges: start -->

[![Lifecycle:
experimental](https://img.shields.io/badge/lifecycle-experimental-orange.svg)](https://lifecycle.r-lib.org/articles/stages.html#experimental)
[![R-CMD-check](https://github.com/amashadihossein/datom/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/amashadihossein/datom/actions/workflows/R-CMD-check.yaml)
[![Codecov test
coverage](https://codecov.io/gh/amashadihossein/datom/graph/badge.svg)](https://app.codecov.io/gh/amashadihossein/datom)
<!-- badges: end -->

## Versioned, Traceable Tabular Data

Analytical data changes. A new extract brings updates to dozens of
tables, a derivation gets fixed by a colleague, a handful of files are
overwritten, and soon it is hard to say for sure which data was behind
last month’s ad hoc analysis.

datom gives every table a history, kept beside the code that made it,
whether that is an R script, a SQL query or a YAML specification. Save a
table and its code together, and both are versioned. Track a single
table, or a whole set of related ones. Anyone on your team can point to
an exact version and get it back later.

<picture>
<source media="(prefers-color-scheme: dark)" srcset="man/figures/how-it-works-dark.svg">
<img src="man/figures/how-it-works.svg" width="100%" alt="Your code and the history of your tables go to storage_code. The data goes to storage_data. Anyone can read any version of a table from there: here, version 1, shown with the code saved with it.">
</picture>

datom aims to cover what often takes a mix of commercial and custom
solutions, using tools your team already has or can get for free: R, and
storage for data and code. Python can read what you write. There is no
server to run and nothing else to install. Your data stays in a standard
file format that you own, under the security and access policies you
already manage.

Its main use today is [clinical
data](https://amashadihossein.github.io/datom/articles/clinical-data.html),
where every number may have to be explained years later.

## What you get

|  |  |
|----|----|
| **Go back to any version** | Nothing is overwritten. Last year’s report can still read last year’s data. |
| **Keep code and data together** | Save the script or specification beside the data it made. Go back to a version and find both. |
| **Know where a table came from** | Each table can record the exact versions it was made from. |
| **Run it again, safely** | Same data, no new version. A script you run twice leaves no mess. |
| **Release tables together** | Pin a set of tables at exact versions. Reports stay on it until you move them. |
| **Share without set-up** | Readers need access to the storage and nothing else. |

## Try it now

Start with folders on your computer. Lasting, shared projects can keep
their history on
[GitHub](https://amashadihossein.github.io/datom/articles/team-on-github.html)
and their data on
[S3](https://amashadihossein.github.io/datom/articles/start-on-s3.html).

``` r
# install.packages("datom")
library(datom)

# Three folders. Put them where you like; here, somewhere temporary.
home         <- file.path(tempdir(), "my-first-datom")
storage_code <- file.path(home, "storage_code")  # your code, every change
storage_data <- file.path(home, "storage_data")  # the data itself
workspace    <- file.path(home, "workspace")     # where you work
dir.create(home)

# Set up the project, once.
store <- datom_store(
  data          = datom_store_local(storage_data),
  data_repo_url = storage_code
)
datom_init_repo(workspace, project_name = "my_project",
                store = store, create_repo = TRUE)
conn <- datom_get_conn(workspace, store)

# Write January's data, then February's.
january  <- datom_example_data("dm", cutoff_date = "2026-01-28")
february <- datom_example_data("dm", cutoff_date = "2026-02-28")
datom_write(conn, january,  name = "dm", message = "January extract")
datom_write(conn, february, name = "dm", message = "February extract")

# Read the latest, or go back to January.
versions <- datom_history(conn, "dm")
nrow(datom_read(conn, "dm"))
nrow(datom_read(conn, "dm", version = versions$version[2]))
```

Next: [get
started](https://amashadihossein.github.io/datom/articles/getting-started.html),
[work as a team on
GitHub](https://amashadihossein.github.io/datom/articles/team-on-github.html),
[store data on
S3](https://amashadihossein.github.io/datom/articles/start-on-s3.html),
or [read it from
Python](https://amashadihossein.github.io/datom/articles/serve-set-python.html).

**Is datom right for you?** Each table should fit in memory, but a
collection can be far larger. datom is not a database. See [where it
fits, and how it compares to other
packages](https://amashadihossein.github.io/datom/articles/is-datom-right.html).

The development version is on GitHub:
`pak::pak("amashadihossein/datom@dev")`.
