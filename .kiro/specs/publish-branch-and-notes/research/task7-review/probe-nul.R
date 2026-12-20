# How R reads a note whose JSON text holds an escaped U+0000.
#   Rscript probe-nul.R
# R strings cannot hold NUL, so jsonlite ends the string at it: the rest of the note is lost.
# Compare probe-nul.py, which follows the README's rule in Python.
json <- '[{"data_sha":"d","notes":[{"text":"Rows erased\\u0000 -- do not use v2"}]}]'
h <- jsonlite::fromJSON(json, simplifyVector = FALSE)
cat("jsonlite", as.character(packageVersion("jsonlite")), "reads:", encodeString(h[[1]]$notes[[1]]$text, quote = '"'), "\n")
