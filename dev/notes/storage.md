# Engineering notes: storage block

The storage block: S3 and local backends, credentials, store objects, storage keys.
Loaded when one of the block's `R/` files is open (`.kiro/steering/notes-storage.md`). Every note, and where it lives: `dev/engineering-notes.md`.

- **`paws.storage` has no STS**: `sts` is in `paws.security.identity`, not `paws.storage`. Validation uses `HeadBucket` only (validates both credentials and bucket access).

- **Storage abstraction**: Business logic must call `.datom_storage_*()`, never `.datom_s3_*()` or `.datom_local_*()` directly. The dispatch layer in `R/utils-storage.R` routes based on `conn$backend`.

- **Two key shapes, and mixing them double-prefixes silently**: `.datom_build_storage_key(prefix, ...)` returns a **FULL** key (`{prefix}/datom/{...}`) and is **backend-internal** -- called only from `.datom_s3_*()` / `.datom_local_*()`, which prepend the prefix themselves. The `.datom_storage_*()` dispatch layer takes **RELATIVE** keys (everything after `{prefix}/datom/`). So business logic must never pass `.datom_build_storage_key()` output to `.datom_storage_*()`: the result is `{prefix}/datom/{prefix}/datom/...`, and because the write succeeds at a wrong location nothing errors. Build relative keys with the helpers in `R/utils-path.R`: `.datom_artifact_payload_key(name, sha, kind)`, `.datom_artifact_meta_key(name, which)`, `.datom_artifact_snapshot_key(name, metadata_sha)`. They also apply the `.datom_validate_name()` / `.datom_validate_sha()` guards -- several former call sites omitted them, and an unvalidated value spliced into a key escapes the namespace on the local backend via `fs::path()`.

- **Payload key vs snapshot key are different directories**: `{name}/{data_sha}.{parquet|json}` is the payload, addressed by **content**; `{name}/.metadata/{metadata_sha}.json` is the versioned metadata snapshot, addressed by **version**. For a set both end in `.json`, which is precisely why they are easy to confuse -- use the two distinct helpers rather than assembling either by hand.

- **Never read a connection's client; ask for one**: get it with `.datom_s3_get_client(conn)` (data) or `.datom_s3_get_client(.datom_conn_for(conn, "gov"))` (governance), before any `tryCatch()` around the request. A keys-form connection holds `client` and `gov_client`; a function-built one holds neither, only `cred_id`/`credentials` (and `gov_cred_id`/`gov_credentials`), and the accessor builds a client per request (s3-credential-function). `test-credentials.R` fails if anything else reads `$client` or `$gov_client`. `.datom_conn_for(conn, "gov")` replaced the former `.datom_gov_conn()` helper.

- **`conn$root` is backend-neutral**: S3: root = bucket name. Local: root = directory path.

- **`conn$client` is NULL for the local backend, and for a function-built S3 connection**: `.datom_local_*()` functions use `conn$root` + `conn$prefix` directly via `fs::`. Never check `is.null(conn$client)` to determine backend, or to decide whether to make a request — use `conn$backend`, and get a client through `.datom_s3_get_client()`.

- **`datom_store_local$path` vs `datom_store_s3$bucket`**: Store components have backend-specific field names. Use `.datom_store_root()` accessor for backend-neutral access.

- **`.datom_storage_delete_prefix()` local backend returns `1L`, not object count**: The local backend removes the directory and returns `1L` (removed) or `0L` (not found). The S3 backend returns the count of deleted objects. Tests and callers that expect a file count will fail -- use structural checks (`dir_exists`) to verify deletion on local.

- **Backend labels should be lookup-based, not binary**: Prefer `c(s3 = "S3", local = "local")[conn$backend] %||% conn$backend` over `if (conn$backend == "s3") ... else ...`. New backends (GCS, etc.) become one-line additions. Applies to UI strings; dispatch still uses `switch()` in `utils-storage.R`.

- **Storage list dispatch returns full keys**: `.datom_storage_list_objects(conn, prefix)` and the S3/local backends both return keys in their full storage-key form (`"{prefix}/datom/..."`), NOT relative to the prefix arg. Callers extract project names / paths via regex; do not assume relative-to-prefix output.

- **httr2 errors from GitHub calls are classed; classify by class, not message**: a failed `req_perform()` raises `httr2_http_<status>` (then `httr2_http`, `httr2_error`), so `.datom_create_github_repo()` picks its token-permission hint with `inherits(e, c("httr2_http_403", "httr2_http_404"))` (`.datom_delete_github_repo()` still greps the message; do not copy that). Tests get the real classes from `httr2::resp_check_status(httr2::response(status_code = 403))` inside the `req_perform` stub. **Creating a repo and pushing to it need different permissions**: a fine-grained token needs Administration (write) to create but Contents (write) to push; a classic token needs `repo` for both (datom's repos are private). Only the create hint exists (#70). A push hint was deliberately not built: git2r push errors are unclassed libgit2 text, so it would have to match the message.

- **`.datom_storage_rel_key()` strips the prefix literally, not as a regex**: use `startsWith()` + `substring()`, never `sub(paste0("^", ns_root), ...)`. Prefixes may contain regex metacharacters (`.`, `+`, `(`), which corrupt a regex-based strip in `datom_storage_copy()`/`datom_storage_verify()`.

- **`.datom_mask_secret(secret, reveal_prefix = TRUE)`**: default reveals the first 4 chars (fine for GitHub PATs — `ghp_`/`github_pat_` is a public type tag, and AWS access-key `AKIA` prefix is an identifier, not entropy). The `datom_store_s3`/`datom_store_s3_creds` print methods pass `reveal_prefix = FALSE` for `secret_key` and `session_token` so those are masked fully. `datom_store` objects hold plaintext credentials in memory — SECURITY.md warns against `saveRDS()`/`.RData` of stores.

### `fs::dir_ls()` hides datom's storage metadata, because every bit of it is under a dot

`fs::dir_ls(recurse = TRUE)` defaults to `all = FALSE`, so it omits dotfiles and everything under a
dot-directory. datom's storage layout puts the manifest at `{prefix}/datom/.metadata/manifest.json`
and every versioned snapshot under `{name}/.metadata/`, so a listing of a local-backend store shows
the parquet files and **nothing else** -- which reads as "the mirror never ran" and sends you into
the write path looking for a bug that is not there. Pass `all = TRUE`, or test the specific path with
`fs::file_exists()`. Cost an hour on 2026-09-19 while building a fixture that had to corrupt the
manifest.

### S3 credentials and the data location: failure modes and their guards

From the s3-credential-function spec (requirements R4b, design section 10), copied here at its
completion so later changes keep the guards. "Help" is where the user is told.

| # | Failure mode | Guard (test file) | Help |
|---|---|---|---|
| FM1 | Keys expire during a session; datom renews them | `test-credentials.R` (renewal at 15 minutes) | |
| FM2 | A single sign-on login expired before a command | `test-credentials.R`, `test-credential-sweep.R` | `?datom_store_s3` |
| FM3 | The login expires partway through a write; a re-run finishes it | `test-credential-sweep.R` (re-run compared with an uninterrupted run) | `?datom_store_s3` |
| FM4 | The login expires during `datom_sync()`; it says what it synced | `test-credential-handlers.R` | `?datom_store_s3` |
| FM5 | Code reads a function-built connection's client directly and skips in silence | `test-credentials.R` (no read of `$client` outside the accessor) | |
| FM6 | paws starts searching the machine even when handed keys | `test-credentials.R` (wrong keys planted; requests seen at paws's HTTP step) | |
| FM7 | `AWS_ENDPOINT_URL*` or `endpoint_url` in `~/.aws/config` redirects requests | `test-utils-s3.R`, `test-store.R` | `?datom_store_s3` |
| FM8 | The function returns malformed or expired keys, or raises | `test-credentials.R` | `?datom_store_s3` |
| FM9 | The local clock is off by more than 15 minutes | | `?datom_store_s3` |
| FM10 | A saved session holds a function-built store or connection: no key in it | `test-credentials.R` (serialise and `.RData`, marker search) | `?datom_store_s3` |
| FM11 | A saved session holds keys passed directly | | `?datom_store_s3` |
| FM12 | A connection sent to a fresh-process worker calls the function there | `test-credentials.R` (`callr`) | `?datom_store_s3` |
| FM13 | Keys kept in the user's own variables or written inside the function | | `?datom_store_s3` |
| FM14 | The function returns keys with 15 minutes or less left: called before every request | `test-credentials.R` | `?datom_store_s3` |
| FM15 | A handler or `purrr` loop added later rewords or swallows a credential failure | `test-credential-handlers.R` (code-reading, fail-closed), `test-credential-sweep.R` | |
| FM16 | The login expires during `datom_init_repo()` after its push | `test-credential-sweep.R`, `test-init-interrupted.R` | `?datom_store_s3` |
| FM17 | `ref.json` and `project.yaml` name different locations | `test-location-agrees.R` | `?datom_get_conn`, `?datom_repo_set_data_store` |
| FM18 | `ref.json` sends readers somewhere other than standard AWS | `test-location-agrees.R` (the message) | `?datom_get_conn` |
| FM19 | An older datom meets a location with an `endpoint` | `test-writer-floor.R` (writes); reads not stopped | `?datom_write`, `?datom_get_conn`, NEWS |
| FM20 | A teammate raises the floor while this clone's write runs; it lands | | `?datom_write` |
| FM21 | A repo no 0.3.0 build has touched has no floor | | `?datom_write` |

Each guard's probe result is in the commit message that ran it. The probe scripts were removed
after the spec, except `research/coverage_review_probes.R`, kept as the template; each removed
one is in the commit that added it, named in that spec's `tasks.md`.

