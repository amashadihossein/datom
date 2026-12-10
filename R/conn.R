

# --- Exported connection functions --------------------------------------------


#' Get a Pointer to a datom Project
#'
#' Returns a pointer to the project, called a [connection][datom-package]
#' (`conn`): a record of which project you are working on, where its data is
#' kept, and whether you can write. Almost every other datom function takes it
#' as its first argument. Nothing stays open; it only checks once that the
#' storage (and, for a developer, the git repository) can be reached.
#' Developers pass `path` (their local copy) and `store`; readers, who have no
#' local copy, pass `store` and `project_name`.
#'
#' **Developer** (local repo + store): provide `path` and `store`. Reads
#' project identity from `.datom/project.yaml`; uses store for credentials and
#' S3 config. Cross-checks bucket/prefix between yaml and store. When git finds
#' no complete identity to commit with, a note says so (once per R session),
#' before anything is committed; no git config is changed.
#'
#' **Reader** (no local repo): provide `store` and `project_name`. Store
#' provides everything.
#'
#' @param path Path to datom repository. If provided, reads config from
#'   `.datom/project.yaml`.
#' @param store A `datom_store` object. Required for all connections.
#'   The data component provides bucket, prefix, region, and credentials.
#' @param project_name Project name. Required for readers (no local repo).
#'   Ignored when `path` is provided (read from yaml).
#'
#' @section The server address:
#' The address of an S3-compatible service is given to the store, as
#' `datom_store_s3(endpoint = )`, not to this function; see [datom_store_s3()].
#' When governance gives the data's location, the region it names is checked
#' here as the store's is when it is built: a region with no standard AWS
#' address, or `AWS_ENDPOINT_URL*` set with no endpoint, stops the connection.
#'
#' When the location comes from governance's `ref.json` and is not standard AWS
#' S3 (an `endpoint`, or a local folder), connecting says so. Readers have no
#' second record to check it against, so keep write access to the governance
#' store tight, with versioning and an audit log on it. A developer whose
#' `.datom/project.yaml` names a different location than `ref.json`, even after
#' the pull, is warned and connected; every write then stops until they agree
#' (see [datom_repo_set_data_store()]).
#'
#' A reader on datom before 0.3.0 ignores an `endpoint` that `ref.json` records
#' and goes to standard AWS. After governance moves data to another service
#' that kept the bucket name, such a reader can read the old copy, until its
#' sunset, with only the "Data was migrated" warning. Upgrade readers before
#' such a move.
#'
#' @return A `datom_conn` object.
#' @export
#'
#' @examples
#' # Offline, self-contained: a bare git repo stands in for GitHub and a
#' # local directory for object storage.
#' if (requireNamespace("git2r", quietly = TRUE)) {
#'   tmp <- tempfile("datom-example-")
#'   remote <- file.path(tmp, "remote.git")
#'   dir.create(remote, recursive = TRUE)
#'   git2r::init(remote, bare = TRUE)
#'
#'   store <- datom_store(
#'     data = datom_store_local(file.path(tmp, "storage")),
#'     data_repo_url = remote # a folder remote needs no token
#'   )
#'   datom_init_repo(file.path(tmp, "repo"), "example_project", store)
#'
#'   # Developer: local repo plus store.
#'   conn <- datom_get_conn(path = file.path(tmp, "repo"), store = store)
#'   print(conn)
#'
#'   # Reader: store plus project name, no local repo.
#'   reader_store <- datom_store(data = datom_store_local(file.path(tmp, "storage")))
#'   print(datom_get_conn(store = reader_store, project_name = "example_project"))
#'
#'   unlink(tmp, recursive = TRUE)
#' }
datom_get_conn <- function(path = NULL,
                          store = NULL,
                          project_name = NULL) {

  if (is.null(store)) {
    cli::cli_abort(c(
      "{.arg store} is required.",
      "i" = "Create one with {.code datom_store(governance = datom_store_s3(...), data = datom_store_s3(...))}."
    ))
  }

  if (!is_datom_store(store)) {
    cli::cli_abort("{.arg store} must be a {.cls datom_store} object.")
  }

  if (is.null(path)) {
    return(.datom_get_conn_reader(store, project_name))
  }

  conn <- .datom_get_conn_developer(path, store)

  # A writer with no git identity would otherwise learn so at the first
  # commit, which then carries the placeholder for good. Read only: removing
  # an old placeholder from the repo's config waits for that commit. The
  # result is dropped (the once-per-session note is the point), and nothing
  # here may stop a connection.
  if (identical(conn$role, "developer")) {
    tryCatch(
      .datom_git_signature(git2r::repository(as.character(path)), cleanup = FALSE),
      error = function(e) NULL
    )
  }

  conn
}


# --- Internal connection builders ---------------------------------------------

#' Build a datom_conn from Store Components
#'
#' Backend-aware helper that creates the appropriate client (S3 client or NULL)
#' and assembles a `datom_conn`. Used by `datom_init_repo()`,
#' `.datom_get_conn_developer()`, and `.datom_get_conn_reader()`.
#'
#' @param project_name Project name string.
#' @param data_store A store component (datom_store_s3 or datom_store_local).
#' @param path Local repo path (NULL for readers).
#' @param role One of "developer" or "reader".
#' @param gov_store A store component for governance (can be NULL). Each
#'   component's endpoint is its own (`data_store$endpoint`,
#'   `gov_store$endpoint`), so data and governance can sit on different
#'   services; a local component has none.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_build_init_conn <- function(project_name, data_store, path, role,
                                   gov_store = NULL,
                                   gov_local_path = NULL,
                                   data_repo_url = NULL,
                                   github_pat = NULL,
                                   github_api_url = NULL) {
  backend <- .datom_store_backend(data_store)
  data_root <- .datom_store_root(data_store)
  data_prefix <- data_store$prefix
  data_region <- .datom_store_region(data_store) %||% "us-east-1"
  endpoint <- if (backend == "s3") data_store$endpoint else NULL

  # A keys-form S3 component gets its client now; a function-form one carries
  # its id and function instead, and a client is built for each request.
  client <- if (backend == "s3" && is.null(data_store$cred_id)) {
    .datom_s3_client(
      data_store$access_key, data_store$secret_key,
      region = data_region, endpoint = endpoint,
      session_token = data_store$session_token
    )
  }

  # Governance store
  gov_root <- NULL
  gov_prefix <- NULL
  gov_region <- NULL
  gov_backend <- NULL
  gov_client <- NULL
  gov_endpoint <- NULL

  if (!is.null(gov_store)) {
    gov_backend <- .datom_store_backend(gov_store)
    gov_root <- .datom_store_root(gov_store)
    gov_prefix <- gov_store$prefix
    gov_region <- .datom_store_region(gov_store)

    if (gov_backend == "s3") {
      gov_endpoint <- gov_store$endpoint
      if (is.null(gov_store$cred_id)) {
        gov_client <- .datom_s3_client(
          gov_store$access_key, gov_store$secret_key,
          region = gov_region %||% "us-east-1", endpoint = gov_endpoint,
          session_token = gov_store$session_token
        )
      }
    }
  }

  new_datom_conn(
    project_name  = project_name,
    root          = data_root,
    prefix        = data_prefix,
    region        = data_region,
    client        = client,
    path          = path,
    role          = role,
    endpoint      = endpoint,
    gov_root      = gov_root,
    gov_prefix    = gov_prefix,
    gov_region    = gov_region,
    gov_backend   = gov_backend,
    gov_client    = gov_client,
    gov_endpoint  = gov_endpoint,
    gov_local_path = gov_local_path,
    backend       = backend,
    data_repo_url = data_repo_url,
    github_pat    = github_pat,
    github_api_url = github_api_url,
    cred_id       = if (backend == "s3") data_store$cred_id,
    credentials   = if (backend == "s3") data_store$credentials,
    gov_cred_id   = if (identical(gov_backend, "s3")) gov_store$cred_id,
    gov_credentials = if (identical(gov_backend, "s3")) gov_store$credentials
  )
}


#' Check the Address of a Location Taken From `ref.json`
#'
#' The checks [datom_store_s3()] makes when a store is built
#' ([.datom_s3_check_address()]), made at connect on the location governance
#' gave, with that source, so a refusal names the way out that works there
#' (governance records the endpoint; unset the variable) rather than the
#' store's `endpoint` argument, which plays no part once `ref.json` is read.
#'
#' Runs before [.datom_data_component_for()] builds anything. That rebuild calls
#' [datom_store_s3()], whose own checks would pass the same location again; run
#' first here, the refusal a user sees is this one. A keys store whose location
#' `ref.json` moved, and one whose location `ref.json` repeats, are checked here
#' too (the variable may have been set after the store was built). Only for S3:
#' a local folder has no address.
#'
#' @param ref_location The location record `ref.json` gave.
#' @return Invisibly `NULL`. Aborts on either refusal.
#' @keywords internal
.datom_check_ref_address <- function(ref_location) {
  if (!identical(ref_location$type, "s3")) return(invisible(NULL))
  .datom_s3_check_address(ref_location$region, ref_location$endpoint,
                          source = "ref.json")
}


#' The Data Store Component a Connection Uses, Given `ref.json`
#'
#' With governance, `ref.json` is the location every connection uses (R3.4,
#' DD1); the store supplies only credentials. So a component is built for the
#' location `ref.json` names, of the kind its `type` names (decision A):
#'
#' - the store's own component, when it already names that exact location;
#' - a local folder: [datom_store_local()], which needs no credentials, so any
#'   store connects to it;
#' - S3: [datom_store_s3()] at `ref.json`'s bucket, prefix, region and
#'   endpoint, with the store's keys. A store with no S3 credentials (a local
#'   store) stops before connecting, naming the location.
#'
#' Until 0.3.0 only a credentials-only store was rebuilt (always as S3), and a
#' store naming a bucket kept its own client with bucket, prefix and region
#' copied onto the connection afterwards, so it kept its own endpoint.
#'
#' @param store_data The store's data component.
#' @param ref_location The location record `ref.json` gave.
#' @return A store component.
#' @keywords internal
.datom_data_component_for <- function(store_data, ref_location) {
  .datom_check_ref_address(ref_location)

  if (!is_datom_store_s3_creds(store_data) &&
      .datom_location_same(ref_location, .datom_location_record(store_data))) {
    return(store_data)
  }

  type <- ref_location$type
  if (identical(type, "local")) {
    return(datom_store_local(path = ref_location$root,
                             prefix = ref_location$prefix, validate = FALSE))
  }
  if (!identical(type, "s3")) {
    cli::cli_abort(c(
      "Governance's {.file ref.json} names a data location of type {.val {type}}, which this datom cannot use.",
      "i" = "A newer datom may support it."
    ))
  }
  if (identical(.datom_store_backend(store_data), "local")) {
    cli::cli_abort(
      c(
        "Governance's {.file ref.json} names an S3 data location, but the store has no S3 credentials.",
        "x" = "Bucket {.val {ref_location$root}}, region {.val {ref_location$region}}.",
        "i" = "Connect with an S3 data store for it, e.g. {.fn datom_store_s3_creds}."
      ),
      class = "datom_location_needs_s3_store"
    )
  }
  if (!is.null(store_data$cred_id)) {
    # The function form keeps the store's id, so the keys it already holds
    # serve this location too and the function is not called again.
    rebuilt <- datom_store_s3(
      bucket      = ref_location$root,
      prefix      = ref_location$prefix,
      region      = ref_location$region,
      endpoint    = ref_location$endpoint,
      credentials = store_data$credentials,
      validate    = FALSE
    )
    rebuilt$cred_id <- store_data$cred_id
    return(rebuilt)
  }
  datom_store_s3(
    bucket        = ref_location$root,
    prefix        = ref_location$prefix,
    region        = ref_location$region,
    access_key    = store_data$access_key,
    secret_key    = store_data$secret_key,
    session_token = store_data$session_token,
    endpoint      = ref_location$endpoint,
    validate      = FALSE
  )
}


#' A Developer's Store Must Name the Location `project.yaml` Records
#'
#' Runs only when the connection uses the store's own location: no governance
#' attached, or `ref.json` could not be read (decision D). Compares every field
#' (bucket or folder, prefix, region, endpoint) and stops on a difference. With
#' `ref.json` read the store's location is not used, so it is not compared.
#'
#' @param store_data The store's data component.
#' @param cfg The parsed `project.yaml`.
#' @param yaml_path Its path, for messages.
#' @return Invisibly `NULL`.
#' @keywords internal
.datom_check_store_matches_config <- function(store_data, cfg, yaml_path) {
  storage <- cfg$storage
  if (is.null(storage)) return(invisible(NULL))
  recorded <- storage$data %||% storage
  if (is.null(recorded$root)) return(invisible(NULL))
  store_record <- .datom_location_record(store_data)
  if (.datom_location_same(store_record, recorded)) return(invisible(NULL))

  diff <- .datom_location_diff(store_record, recorded, c("store", "project.yaml"))
  cli::cli_abort(c(
    "Store/config mismatch: the store and {.file project.yaml} name different data locations.",
    stats::setNames(diff, rep("x", length(diff))),
    "i" = "Ensure the store matches the project configuration.",
    "i" = "Two projects can share a bucket under different prefixes."
  ))
}


#' Build Connection from Local Repo + Store (Developer Path)
#'
#' Reads `.datom/project.yaml` for project identity and cross-checks against
#' the store config. Uses the store for credentials.
#'
#' @param path Path to datom repository.
#' @param store A `datom_store` object.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_get_conn_developer <- function(path, store) {
  path <- fs::path_abs(path)

  yaml_path <- fs::path(path, ".datom", "project.yaml")
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort(c(
      "No datom config found at {.path {yaml_path}}.",
      "i" = "Run {.code datom_init_repo()} to initialize, or check your path."
    ))
  }

  cfg <- yaml::read_yaml(yaml_path)

  # Refuse a config whose format this build does not know, before a single field
  # is read out of it. Absent means v1 -- every repo written so far -- so nothing
  # existing changes behaviour, and an unrecognised KEY is still tolerated
  # (see .datom_check_project_schema() for why that is deliberate).
  #
  # Reader-role connections never reach this parse: a reader has no clone and
  # never opens this file. That is the right scope rather than a gap -- the harm
  # this prevents is a WRITE into a repo whose policy this build cannot read --
  # but it does mean "one gate covers every role" would be wrong here.
  .datom_check_project_schema(cfg, source = yaml_path)

  project_name <- cfg$project_name
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("Invalid {.file project.yaml}: missing {.field project_name}.")
  }

  # The check of the store against project.yaml is not made here, before
  # ref.json is read, but below, and only when the connection uses the store's
  # own location (decisions C and D): with governance, ref.json is the location.

  role <- store$role

  # --- Governance attachment detection (four-state matrix) -------------------
  # governance.json (in the local clone) is the canonical gov-attachment signal.
  # project.yaml no longer carries governance coordinates, so it cannot be
  # consulted for attachment state.
  gov_json <- .datom_read_governance_json_local(path)
  has_gov_json  <- !is.null(gov_json)
  has_gov_store <- !is.null(store$governance)

  if (has_gov_json && !has_gov_store) {
    cli::cli_abort(c(
      "Project {.val {project_name}} is gov-attached but no governance store was supplied.",
      "i" = "Add {.code governance = datom_store_*(...)} to your {.fn datom_store} call.",
      "i" = "Supply credentials only -- data location is auto-resolved from {.fn ref.json}.",
      "i" = "Gov repo:     {.url {gov_json$gov_repo_url}}",
      "i" = "Gov storage:  {gov_json$gov_storage$type} / {gov_json$gov_storage$root}"
    ))
  }

  if (!has_gov_json && has_gov_store) {
    cli::cli_warn(c(
      "Project {.val {project_name}} has no governance attached.",
      "i" = "The governance store credentials supplied will be ignored.",
      "i" = "Governance is attached with {.fn gov_attach} from the datomanager package, which is planned and not yet released."
    ))
  }

  # Effective governance store: NULL when no gov.json (includes warn case above)
  effective_gov_store <- if (has_gov_json) store$governance else NULL

  if (has_gov_json && has_gov_store) {
    # Cross-check gov_repo_url from governance.json against store, when supplied
    expected_url <- store$gov_repo_url
    recorded_url <- gov_json$gov_repo_url
    if (!is.null(expected_url) && nzchar(expected_url) &&
        !identical(expected_url, recorded_url)) {
      cli::cli_abort(c(
        "Governance URL mismatch for project {.val {project_name}}.",
        "x" = "governance.json: {.url {recorded_url}}",
        "x" = "store gov_repo_url: {.url {expected_url}}",
        "i" = "Run {.fn datom_pull} to sync your local clone, or check your store."
      ))
    }
  }

  # gov_local_path: derive only when gov is actually attached; otherwise NULL.
  gov_local_path <- if (!is.null(effective_gov_store)) {
    .datom_resolve_or_default_gov_path(store, as.character(path))
  } else {
    NULL
  }

  # Resolve data location via ref.json, only when governance is attached: the
  # lookup is given the store's governance part only then, so a project with
  # no governance.json never follows another governance's ref.json.
  ref_store <- store
  ref_store$governance <- effective_gov_store
  ref_location <- .datom_resolve_data_location(
    ref_store, role,
    project_name = project_name,
    path = as.character(path),
    gov_local_path = gov_local_path
  )

  if (is.null(ref_location)) {
    # The store's own location is the one used (no governance attached, or
    # ref.json could not be read): it must be the one project.yaml records.
    if (is_datom_store_s3_creds(store$data)) {
      cli::cli_abort(c(
        "Cannot connect: {.fn datom_store_s3_creds} data store has no location.",
        "x" = "Project {.val {project_name}} has no governance attached to give one.",
        "i" = "Pass a data store that names the location, e.g. {.fn datom_store_s3} or {.fn datom_store_local}."
      ))
    }
    .datom_check_store_matches_config(store$data, cfg, yaml_path)
    effective_data_store <- store$data
    migrated <- FALSE
  } else {
    # ref.json is the location; the store supplies only credentials.
    effective_data_store <- .datom_data_component_for(store$data, ref_location)
    migrated <- !is_datom_store_s3_creds(store$data) &&
      !.datom_location_same(ref_location, .datom_location_record(store$data))
    .datom_note_location_source(ref_location, store$data, project_name)
  }

  conn <- .datom_build_init_conn(
    project_name, effective_data_store,
    if (role == "developer") as.character(path) else NULL,
    role,
    gov_store = effective_gov_store,
    gov_local_path = gov_local_path
  )

  # Populate identity fields from store and git remote
  conn$github_pat <- store$github_pat
  conn$github_api_url <- store$github_api_url

  # The repo's declared minimum writer version is deliberately NOT copied onto
  # the connection: the write check reads it from project.yaml on every write
  # (.datom_check_writer_floor()), because a pull -- the one every write makes,
  # or the migration pull above -- can raise it after this parse.

  # The repo's declared mode, for the ONE consumer that only reports: the mode
  # line in datom_status(). Absent means an ordinary data repo.
  #
  # Everything that AUTHORISES A WRITE reads the file itself instead, and the two
  # must not be merged: a gate has to see the file as it is now, because a hand
  # edit or a pull can replace it after this parse. See
  # .datom_refuse_import_on_product() and .datom_check_set_write_gates(), and the
  # rule that decides which source a new site uses -- does it authorise a write?
  # then it reads the file.
  conn$mode <- cfg$mode
  conn$data_repo_url <- tryCatch({
    repo <- git2r::repository(as.character(path))
    remotes <- git2r::remotes(repo)
    if (length(remotes) > 0L) git2r::remote_url(repo, remotes[[1L]]) else NULL
  }, error = function(e) NULL)

  # Validate data store reachability
  .datom_check_data_reachable(conn, migrated = migrated)

  # Validate git remote reachability
  .datom_check_git_reachable(conn)

  conn
}


#' Build Connection from Store (Reader Path)
#'
#' Constructs a connection from a store object and project_name.
#' Uses the data component of the store for S3 configuration.
#'
#' @param store A `datom_store` object.
#' @param project_name Project name string.
#' @return A `datom_conn` object.
#' @keywords internal
.datom_get_conn_reader <- function(store, project_name) {
  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required for reader connections (no local repo).")
  }

  # Resolve data location via ref.json (if governance store present).
  # Readers do not have a gov clone -- always read via gov storage client.
  ref_location <- .datom_resolve_data_location(
    store, store$role,
    project_name = project_name,
    path = NULL,
    gov_local_path = NULL
  )

  # ref.json, when read, is the location; the store supplies only credentials.
  # (A credentials-only store with no ref.json has stopped inside the lookup.)
  if (is.null(ref_location)) {
    effective_data_store <- store$data
    migrated <- FALSE
  } else {
    effective_data_store <- .datom_data_component_for(store$data, ref_location)
    migrated <- !is_datom_store_s3_creds(store$data) &&
      !.datom_location_same(ref_location, .datom_location_record(store$data))
    .datom_note_location_source(ref_location, store$data, project_name)
  }

  conn <- .datom_build_init_conn(
    project_name, effective_data_store, NULL, store$role,
    gov_store = store$governance,
    gov_local_path = NULL
  )

  conn$github_api_url <- store$github_api_url

  # --- Data-first gov-discovery probe (Style B) ------------------------------
  # When the reader supplied no governance store, probe the data storage for
  # governance.json. If present, the project is gov-attached but the reader
  # bypassed it -- warn (do not abort): the conn is usable but the data
  # coordinates may go stale after a migration.
  if (is.null(store$governance)) {
    gov_json <- tryCatch(
      .datom_storage_read_governance_json(conn),
      error = function(e) {
        .datom_pass_credentials(e)
        NULL
      }
    )
    if (!is.null(gov_json)) {
      cli::cli_warn(c(
        "Project {.val {project_name}} has governance attached, but you connected with data-store credentials only.",
        "i" = "Connection resolved using supplied coordinates; these may go stale after a data migration.",
        "i" = "To stay current, rebuild your store with {.code governance = datom_store_*(...)} and pass credentials only.",
        "i" = "Gov repo:    {.url {gov_json$gov_repo_url}}",
        "i" = "Gov storage: {gov_json$gov_storage$type} / {gov_json$gov_storage$root}"
      ))
    }
  }

  # Validate data store reachability
  .datom_check_data_reachable(conn, migrated = migrated)

  conn
}


#' Resolve Data Location via Ref (Conn-Time Helper)
#'
#' Called during `datom_get_conn()` for both readers and developers when a
#' governance store is given. Reads `ref.json`, the location every connection
#' uses (R3.4, DD1), and returns it as a location record.
#'
#' **Where `ref.json` is read** (decision E): from governance storage first,
#' for a developer as for a reader, the same source the write check reads, so
#' a connection and a write cannot disagree because a developer's governance
#' clone is behind (datom cannot update that clone). The clone is read only
#' when storage cannot be, with a warning of its own; when neither can be
#' read, the store's own location is used, with the older warning.
#'
#' **A developer's move detection compares `ref.json` with `project.yaml`**,
#' not with the store (decision C): the store's own location is not used once
#' `ref.json` is read, and a credentials-only store names none. On a
#' difference the clone is pulled and the two compared again; if they still
#' differ, this stops, naming every field that differs.
#'
#' **The caller decides whether governance is attached** (no `governance.json`
#' in the clone means none): a developer's call passes a store whose
#' `governance` is set only then, so a project with no governance never
#' follows another governance's `ref.json`.
#'
#' @param store A `datom_store` object.
#' @param role `"developer"` or `"reader"`.
#' @param project_name Project name (required when governance is present).
#' @param path Local repo path (developers only; NULL for readers).
#' @param gov_local_path Absolute path to the local gov clone (developers
#'   only; NULL for readers or when the clone does not yet exist).
#' @return A location record from `ref.json`, or NULL when there is no
#'   governance or `ref.json` could not be read (the store's location is then
#'   used).
#' @keywords internal
.datom_resolve_data_location <- function(store, role, project_name = NULL,
                                          path = NULL, gov_local_path = NULL) {
  # No governance component -> skip ref resolution
  if (is.null(store$governance)) return(NULL)

  if (is.null(project_name) || !nzchar(project_name)) {
    cli::cli_abort("{.arg project_name} is required when a governance store is configured.")
  }

  ref_location <- .datom_read_ref_location(store, project_name, gov_local_path)

  if (is.null(ref_location)) {
    # Credentials-only store has no fallback location; abort rather than
    # silently proceeding with a NULL root.
    if (is_datom_store_s3_creds(store$data)) {
      cli::cli_abort(c(
        "Cannot connect: {.fn datom_store_s3_creds} data store has no location.",
        "x" = "ref.json could not be resolved for project {.val {project_name}}.",
        "i" = "Ensure governance is reachable and the gov clone is up to date (e.g. {.code datomanager::gov_pull()})."
      ))
    }
    return(NULL)
  }

  if (role == "developer" && !is.null(path)) {
    .datom_follow_ref_in_clone(store, path, ref_location)
  } else if (!is_datom_store_s3_creds(store$data) &&
             !.datom_location_same(ref_location, .datom_location_record(store$data))) {
    # Reader: the connection follows ref.json; say the store is out of date,
    # naming every field that moved (a move of the region or endpoint alone
    # leaves the bucket the same, so naming only the bucket said nothing).
    diff <- .datom_location_diff(ref_location, .datom_location_record(store$data),
                                 c("ref.json", "your store"))
    cli::cli_warn(c(
      "Data has been migrated to a new location.",
      stats::setNames(diff, rep("i", length(diff))),
      "i" = "Update your store config to stop this warning."
    ))
  }

  ref_location
}

#' A Developer's Clone Follows `ref.json`
#'
#' Compares `ref.json` with the clone's `project.yaml` (decision C). When they
#' differ the clone is pulled, since a proper move updates `project.yaml` too,
#' and the two are compared again. A clone with no `storage.data` has nothing
#' to compare.
#'
#' @param store A `datom_store` object (for the GitHub token).
#' @param path The clone.
#' @param ref_location The location `ref.json` gave.
#' @return Invisibly `NULL`. Stops when the two still differ after the pull.
#' @keywords internal
.datom_follow_ref_in_clone <- function(store, path, ref_location) {
  yaml_path <- fs::path(path, ".datom", "project.yaml")
  recorded <- function() {
    if (!fs::file_exists(yaml_path)) return(NULL)
    cfg <- yaml::read_yaml(yaml_path)
    # The pull below may replace this file, so the copy checked when the
    # connection started is not necessarily the one read here. A
    # `min_writer_version` the pull brings in needs nothing here: the write
    # check reads it from this file on every write.
    .datom_check_project_schema(cfg, source = yaml_path)
    cfg$storage$data
  }

  before <- recorded()
  if (is.null(before) || .datom_location_same(ref_location, before)) {
    return(invisible(NULL))
  }

  cli::cli_alert_info("ref.json and project.yaml name different data locations -- pulling git to sync.")
  tryCatch(
    .datom_git_pull(path, pat = store$github_pat),
    error = function(e) {
      .datom_pass_credentials(e)
      cli::cli_abort(c(
        "Failed to auto-pull git after detecting migration.",
        "i" = "ref.json points to {.val {ref_location$root}} but {.file project.yaml} names {.val {before$root %||% \"<none>\"}}.",
        "i" = "Git pull error: {conditionMessage(e)}"
      ), parent = e)
    }
  )

  after <- recorded()
  if (is.null(after) || .datom_location_same(ref_location, after)) {
    return(invisible(NULL))
  }
  # Connecting warns rather than stops (R3.6, a deliberate loosening the owner
  # accepted on 2026-11-11), so the developer can connect and approve the change:
  # reads change nothing, and every write stops until the two agree.
  diff <- .datom_location_diff(ref_location, after, c("ref.json", "project.yaml"))
  cli::cli_warn(
    c(
      "ref.json and project.yaml name different data locations, even after git pull.",
      stats::setNames(diff, rep("x", length(diff))),
      "i" = "This connection uses ref.json's location; writes stop until \\
             {.file project.yaml} agrees.",
      "i" = "If the change is expected, approve it once with \\
             {.code datom_repo_set_data_store(conn, <store for the new location>)}."
    ),
    class = "datom_location_disagrees_at_connect"
  )
  invisible(NULL)
}
