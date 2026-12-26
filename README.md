
<!-- README.md is generated from README.Rmd. Please edit that file -->

# datom <img src="man/figures/logo.svg" align="right" height="139" alt="" />

<!-- badges: start -->

[![Lifecycle:
experimental](https://img.shields.io/badge/lifecycle-experimental-orange.svg)](https://lifecycle.r-lib.org/articles/stages.html#experimental)
[![R-CMD-check](https://github.com/amashadihossein/datom/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/amashadihossein/datom/actions/workflows/R-CMD-check.yaml)
[![Codecov test
coverage](https://codecov.io/gh/amashadihossein/datom/graph/badge.svg)](https://app.codecov.io/gh/amashadihossein/datom)
<!-- badges: end -->

## Version control for your data

Data keeps changing. A new extract arrives, a derivation gets fixed, a
file is overwritten, and soon nobody can say which data last month’s
result came from.

datom gives every table a history you can keep beside the code that made
it. You write a table and it gets a version. Anyone can read that exact
version later.

<picture>
<source media="(prefers-color-scheme: dark)" srcset="man/figures/how-it-works-dark.svg">
<img src="man/figures/how-it-works.svg" width="100%" alt="Your code and the history of your tables go to storage_code. The data goes to storage_data. Anyone can read any version.">
</picture>

The usual answer is a commercial platform: a warehouse, a lakehouse, a
managed database. That is a lot to take on for this problem. You pay for
the license, the compute and the people who run it, for as long as you
stay.

datom is one R package and a folder, or an S3 bucket when a team needs
one. There is no server to run and nothing else to install. Your data
stays in open Parquet files that you own, so you can stop using datom
and still have everything.

Its main use today is [clinical
data](https://amashadihossein.github.io/datom/articles/clinical-data.html),
where every number may have to be explained years later.

## What you get

|  |  |
|----|----|
| **Go back to any version** | Nothing is overwritten. Last year’s report can still read last year’s data. |
| **Keep code and data together** | Save your script beside the data it made. Go back to a version and find both. |
| **Know where a table came from** | Each table can record the exact versions it was made from. |
| **Run it again, safely** | Same data, no new version. A script you run twice leaves no mess. |
| **Release tables together** | Pin a set of tables at exact versions. Reports stay on it until you move them. |
| **Share without set-up** | Readers need access to the storage and nothing else. |

## Try it now

No account, no token, no cloud. Paste this into R:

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
