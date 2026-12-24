# Reviews -- version-id

## Review of `fe9e4b2` (requirements)

**Reviewer**: Claude Code, handoff
`claudecode_office/inbox-kiro/2026-12-24-review-version-id-requirements/` (2026-12-24), code read and
run at `4932cd9`. **Verdict: good**; fold in its points and go on to the design. The review carries
the owner's approval (2026-12-24) of a text rule for metadata and text in tables. Set tags and
`message` are the reviewer's additions to it, which the owner was told of; the owner's instruction to
record the rule as decision 4 settles all of it. Open points A to C are settled.

**Re-run here** (2026-12-24, R 4.5.2, jsonlite 2.0.0, macOS): `text_rule.R` in a UTF-8 and a `C`
session (both self-checks pass); `text_survey.R` in all three sessions; probes for Latin-1-marked
text, the git author name, a Latin-1 CSV through `datom_sync()`, the door's error classes, the
brace names, the values of point 3, and pyarrow on a Latin-1 string; the four encoding lines in a
scratch worktree. Scripts in `research/requirements-review/`. Not re-run: "What I checked, and
holds" (builds against each other, all Unicode characters, speed, the suite on a patched copy), and
anything on Linux or Windows.

| # | Point | Outcome | Differs from the review |
|---|---|---|---|
| 1 | A rule for text: refuse what R cannot turn into UTF-8, store the rest as given in any session | Accepted: owner decision 4, R12, issue [#169](https://github.com/amashadihossein/datom/issues/169). Its table reproduced, with Python's `UnicodeDecodeError` on a stored Latin-1 value and R's sort refusing by the order of the values | Three parts left out, below |
| 1a | In a `C` session, marked text reaches local storage as `caf<U+00E9>` | True on Linux and when the locale is switched inside a running session. On macOS, a session **started** with `LC_ALL=C` writes `caf'e`, which looks like ordinary text, and `text_survey.R` then reports "as given" (it looks for `caf<`). Tests compare bytes | Yes |
| 1b | "Artifact and project names allow only plain letters, so nothing else needs the rule" | **Wrong, left out.** A write also stores the git author name and email in `version_history.json`. A Latin-1 `user.name` stops a write with `input string 1 is invalid UTF-8` after the data file is uploaded; in a `C` session a UTF-8 name is stored as `Jos<c3><a9>`. R12 covers it; open point D. The manifest holds only names, hashes, counts and dates, and the other `message` arguments go only into git commits | Yes |
| 1c | Four lines so that good text survives: `useBytes` in the local JSON write; mark UTF-8 on text read from S3, from a git commit, and the author's name | Three accepted. With all four, every `C`-session probe stores text as given and an identical write reports no change. **The author line is wrong as written and left out**: it marks the bytes UTF-8 without testing them, so in a `C` session a Latin-1 name, which writes today, stops the write partway with a `version_history.json` that does not parse. The name is tested first | Yes |
| 1d | Column names pasted into message text run as code (`R/utils-sha.R`, `R/hashable.R`) | Confirmed by a run. Fixed with R12 | No |
| 2 | Refuse an unknown method at the door rather than rely on the writer floor; the door's two `purrr` loops lose a refusal's class | Accepted: R7.3 and R7.4. Confirmed: `datom_vocabulary_unknown` and `datom_schema_unsupported` both reach the caller as `purrr_error_indexed` today | No |
| 3 | Values R3 did not settle: empty values, dates outside 1000-9999, `-0`, `integer64` | Accepted: R3.2-R3.4. Confirmed: `toJSON(-0)` writes `-0`, which reads back as `0`; both `integer64` traps. On this Mac year 99 prints `0099`; that Linux drops the zeros rests on `?strptime` | No |
| 4 | R3.7 said "before any hashing"; R10.3 asked for an imported table with parents | Both wrong, corrected: `datom_write()` hashes the data before it builds the metadata, and datom never writes an imported table with parents | No |
| 5 | Open points A (classed text), B (Python in CI), C (shared reader case) | Decisions 5-7 | No |
| 6 | Docs: names are part of the value; where the text rule goes | Accepted: R11. Confirmed that `tools::md5sum()` returns a named value | No |
| 7 | `prototype.diff` pastes a place into its refusal's text | Confirmed from the diff. R3.5 passes places as data | No |

**Found while checking, outside this spec**: `.datom_stop_switch_would_overwrite()` in
`R/repo-switch.R` formats each file name and hands the result to cli again as message text, so a
file whose name holds `{...}` runs as R code when `datom_repo_switch()` refuses. Confirmed with a
direct call. Not filed; raised with the owner.
