#' The S3 Client for One Storage Request
#'
#' Every request to S3 storage gets its client here, and nowhere else: no code
#' outside this function, the connection constructors and [.datom_conn_for()]
#' reads a connection's stored client. Keeping one place matters because a
#' connection built from a credential function holds no client to read, and a
#' direct read would then find nothing and quietly skip its request or check.
#'
#' Callers get the client **before** their `tryCatch()`, so a failure to get
#' one reaches the caller as itself rather than reworded as a failed upload or
#' download.
#'
#' @param conn A `datom_conn` (or the scoped connection [.datom_conn_for()]
#'   returns).
#' @return The client the connection was built with, or `NULL` when it has
#'   none.
#' @keywords internal
.datom_s3_get_client <- function(conn) {
  conn$client
}
