# Build dev/conventions-background.md from the passages task 2 moves out of
# .github/copilot-instructions.md and dev/README.md, copied verbatim from the
# committed versions (each given by its first and last words, matched once).
# Run from the datom folder after the edits:
#   Rscript .kiro/specs/modular-cleanup/research/build-background.R
from_git <- function(path) {
  paste(system2("git", c("show", paste0("HEAD:", path)), stdout = TRUE), collapse = "\n")
}
instr <- from_git(".github/copilot-instructions.md")
readme <- from_git("dev/README.md")

grab <- function(text, start, end) {
  s <- gregexpr(start, text, fixed = TRUE)[[1]]
  if (length(s) != 1 || s[1] < 0) stop("start matches ", length(s), " times: ", start)
  rest <- substring(text, s)
  e <- regexpr(end, rest, fixed = TRUE)
  if (e < 0) stop("end not found: ", end)
  substr(rest, 1, e + attr(e, "match.length") - 1L)
}

sections <- list(
  list("Schema evolution", "Where the section \"Schema Evolution and Forward Compatibility\" came from.",
       grab(instr, "Added 2026-08-23, from the datom-sets spec.", "because someone else upgraded datom.")),
  list("Why forward compatibility is a writer-side problem", NULL,
       grab(instr, "**Forward compatibility is a writer-side problem.**", "ship inside the build that predates the change.")),
  list("Reader and writer guarantees", NULL,
       grab(instr, "**Reader compatibility and writer compatibility are separate guarantees.**", "free *for\nwhom*.")),
  list("Why additive-only forces a writer upgrade", NULL,
       grab(instr, "Accepted deliberately: writes are infrequent", "a miss costs corrupted data.")),
  list("Why dual-write, and its danger", NULL,
       grab(instr, "This is the only mechanism that helps builds", "looks like it worked.")),
  list("Why increment only on a break", NULL,
       grab(instr, "Incrementing on an additive change refuses", "perfectly well.")),
  list("Why the manifest's number is not frozen", NULL,
       grab(instr, "a frozen number cannot distinguish", "with the expected key missing.")),
  list("Why the vocabulary check is primary", NULL,
       grab(instr, "Evidence-based, so no configuration", "somebody remembers to raise it.")),
  list("Why the vocabulary list is append-only", NULL,
       grab(instr, "A build that forgets a name meets", "the one direction that must always work.")),
  list("Why no directional logic", NULL,
       grab(instr, "A newer build's vocabulary is a superset", "unreachable state.")),
  list("Why the pitfalls heading has no count", NULL,
       grab(instr, "<!-- Deliberately not counted", "Derive the list. -->")),
  list("Why identity hashing uses an allowlist", NULL,
       grab(instr, "Hashing\n  everything-except-a-list means", "responding to real content.")),
  list("Why classify a field only when it is written", NULL,
       grab(instr, "Classifying a name ahead of the code", "to signal the loss.")),
  list("Why unknown fields are preserved", NULL,
       grab(instr, "The reason is information loss", "without failing anything else.")),
  list("Why rigor matches risk", NULL,
       grab(instr, "Added 2026-10-16, after issue #131", "the wrong price for a bug fix.")),
  list("Why guards are probed", NULL,
       grab(instr, "This is a convention rather than an anecdote", "found afterwards by probing.")),
  list("Why NEWS never cites dev/ or .kiro/", NULL,
       grab(instr, "That is not hypothetical:", "asked where the article was.")),
  list("The NEWS slimming precedent", NULL,
       grab(instr, "The datom-sets release block went", "which is the format to reuse.")),
  list("Legacy phase docs", "From the README's old \"Spec Completion Procedure\".",
       grab(readme, "**Rule**: Kiro specs persist as durable documentation", "migrate their content and remove them.)"))
)

dates <- c(
  "- Governance on demand: \"(amended Phase 18, 2026-05-02; supersedes the Phase-16 lock that required gov from day one)\".",
  "- Working beside datom-py: added 2026-10-17.",
  "- Schema Evolution and Forward Compatibility: added 2026-08-23, from the datom-sets spec.",
  "- Commands that change state: a re-run finishes the job: \"Added by #155 (spec `interrupted-commands`).\"",
  "- Rigor matches risk: added 2026-10-16, after #131."
)

body <- unlist(lapply(sections, function(s) {
  c(paste("##", s[[1]]), "", if (!is.null(s[[2]])) c(s[[2]], ""), s[[3]], "")
}))
out <- c(
  "# Conventions: background",
  "",
  "The reasons and history behind rules in `.github/copilot-instructions.md`, moved here so the",
  "always-loaded file holds the rules themselves. Each rule there points at its heading here. Not",
  "loaded by any steering rule; read a section when its rule is in question. The text of each",
  "section is as it stood in the instructions before the move (modular-cleanup task 2), so a",
  "section can begin mid-sentence.",
  "",
  "## Where sections came from",
  "",
  dates,
  "",
  body
)
writeLines(out, "dev/conventions-background.md")
cat("wrote dev/conventions-background.md:", length(sections), "sections,",
    sum(nchar(out)) + length(out), "characters\n")
