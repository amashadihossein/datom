# A name or config value in braces run as R code by a message. Run from the datom repo root.
options(crayon.enabled = FALSE)
suppressMessages(pkgload::load_all(".", quiet = TRUE))
say <- function(f) tryCatch({ f(); "no error" }, error = function(e) paste("->", gsub("\\s+", " ", conditionMessage(e))))
cat("switch stop, file name in braces:\n", say(function() .datom_stop_switch_would_overwrite("main", "{stop('ran-as-code')}.txt")), "\n")
diff <- say(function() .datom_location_diff(list(type = "s3", root = "b", prefix = "a"), list(type = "s3", root = "b", prefix = "{stop('ran-as-code')}"), c("store", "project.yaml")))
print(.datom_location_diff(list(type = "s3", root = "b", prefix = "a"), list(type = "s3", root = "b", prefix = "{stop('ran-as-code')}"), c("store", "project.yaml")))
