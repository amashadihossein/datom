# Simulate the planned moves on the measured call graph (modular-cleanup, design research).
# Run measure.R first; it saves the call graph to /tmp/modular-measure.rds.
x <- readRDS("/tmp/modular-measure.rds")$edges

block_names <- c("foundation", "storage", "git", "documents", "governance", "write_protocol",
                 "connection", "tables", "sets", "lineage", "sync", "inspect", "repo_admin")
file_block <- c(
  "utils-validate.R" = 1, "utils-path.R" = 1, "hashable.R" = 1, "hashable-set.R" = 1,
  "manifest-upgrade.R" = 1, "lineage.R" = 1, "datom-package.R" = 1, "example-data.R" = 1,
  "utils-local.R" = 2, "credentials.R" = 2, "utils-s3.R" = 2, "utils-storage.R" = 2,
  "store.R" = 2, "storage.R" = 2,
  "utils-git.R" = 3,
  "utils-sha.R" = 4, "version-commit.R" = 4, "forward-compat.R" = 4, "manifest-rebuild.R" = 4,
  "manifest.R" = 4, "conn-class.R" = 4,
  "governance_json.R" = 5, "ref.R" = 5, "utils-gov.R" = 5, "projects.R" = 5,
  "heal.R" = 6, "pull-push.R" = 6, "write-steps.R" = 6,
  "conn.R" = 7, "read_write.R" = 8,
  "set.R" = 9, "set-draft.R" = 9, "set-edit.R" = 9, "set-members.R" = 9, "member.R" = 9,
  "sync-set.R" = 9,
  "lineage-commands.R" = 10, "sync.R" = 11,
  "validate.R" = 12, "query.R" = 12, "summary.R" = 12, "repo.R" = 13
)

moves <- list(
  "conn-class.R" = c("new_datom_conn", ".datom_conn_for", ".datom_require_gov", "is_datom_conn",
                     "print.datom_conn"),
  "conn.R" = c(".datom_render_readme", ".datom_follow_ref_in_clone",
               ".datom_resolve_data_location"),
  "heal.R" = ".datom_push_metadata_s3",
  "lineage-commands.R" = c("datom_parent", ".datom_parents_from_set", "datom_get_parents",
                           "datom_get_lineage"),
  "manifest.R" = c(".datom_read_manifest", ".datom_manifest_skeleton", ".datom_manifest_summary",
                   ".datom_manifest_names_at", ".datom_clone_artifact_names",
                   ".datom_notify_manifest_upgraded", ".datom_declared_project",
                   ".datom_manifest_rows", ".datom_artifacts_of_kind",
                   ".datom_declared_artifact_kind"),
  "pull-push.R" = c(".datom_git_pull", ".datom_stop_pull_blocked", ".datom_reset_floor_leftover",
                    ".datom_git_push"),
  "read_write.R" = ".datom_sync_metadata",
  "store.R" = ".datom_store_constructor_snippet",
  "utils-git.R" = ".datom_git_ahead",
  "utils-sha.R" = c(".datom_parent_record", ".datom_check_namespace_free"),
  "utils-validate.R" = c(".datom_is_text_scalar", ".datom_validate_tag_map",
                         ".datom_drop_empty_tags", ".datom_check_repo_address",
                         ".datom_git_address_kind"),
  "write-steps.R" = c(".datom_commit_and_publish", ".datom_store_data_file", ".datom_read_metadata",
                      ".datom_write_metadata_local", ".datom_resolve_version",
                      ".datom_resolve_document_sha", ".datom_lookup_history_document_sha",
                      ".datom_lookup_history_object_sha", ".datom_build_set_metadata",
                      ".datom_check_artifact_kind", ".datom_check_project_field",
                      ".datom_sync_data_metadata", ".datom_update_manifest_entry",
                      ".datom_repair_results", ".datom_report_repair",
                      ".datom_repair_restore_payloads", ".datom_restore_set_payload",
                      ".datom_stop_payload_restore_failed", ".datom_check_write_entry",
                      ".datom_writer_floor_gate")
)

all_fns <- unique(c(x$from, x$to))
file_of <- setNames(c(x$from_file, x$to_file), c(x$from, x$to))
file_of <- file_of[!duplicated(names(file_of))]
missing <- setdiff(unlist(moves), names(file_of))
if (length(missing)) cat("planned moves with no calls in or out (fine, or a typo):", missing, "\n")
for (dest in names(moves)) file_of[intersect(moves[[dest]], names(file_of))] <- dest

x$fb <- file_block[file_of[x$from]]
x$tb <- file_block[file_of[x$to]]
w <- x[x$tb > x$fb, ]
cat("functions moved:", length(unlist(moves)), "\n")
cat("wrong-way calls left:", nrow(w), "\n")
if (nrow(w)) print(data.frame(from = w$from, from_file = file_of[w$from], to = w$to,
                              to_file = file_of[w$to], row.names = NULL))
