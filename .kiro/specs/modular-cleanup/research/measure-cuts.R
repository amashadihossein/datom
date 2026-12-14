# Size each passage proposed to move out of .github/copilot-instructions.md
# (task 2's cut list). Each passage is given by its first and last words; both
# must match exactly once, in order.
# Run from the datom folder: Rscript .kiro/specs/modular-cleanup/research/measure-cuts.R
text <- paste(readLines(".github/copilot-instructions.md", warn = FALSE), collapse = "\n")
cuts <- list(
  c("C1", "(amended Phase 18, 2026-05-02;", "required gov from day one)"),
  c("C2", "```\n.github/copilot-instructions.md  ", "requirements / design / tasks)\n```"),
  c("C3", "Added 2026-10-17. ", "Added 2026-10-17. "),
  c("C4", "Added 2026-08-23, from the datom-sets spec.", "because someone else upgraded datom."),
  c("C5", "A new build can always read old files, because", "ship inside the build that predates the change."),
  c("C6", "An older **reader** never asks", "outright (see \"The\nwriter refusals\" below)."),
  c("C7", "Accepted deliberately: writes are infrequent", "a miss costs corrupted data."),
  c("C8", "This is the only mechanism that helps builds", "looks like it worked."),
  c("C9", "Incrementing on an additive change refuses", "not at implementation time."),
  c("C10", "-- a frozen number cannot distinguish", "with the expected key missing."),
  c("C11", "Evidence-based, so no configuration", "somebody remembers to raise it."),
  c("C12", "A build that forgets a name meets", "the one direction that must always work."),
  c("C13", "A newer build's vocabulary is a superset", "protecting an\nunreachable state."),
  c("C14", "Aborting mid-pipeline leaves", "worse than the disagreement being prevented."),
  c("C15", "<!-- Deliberately not counted", "Derive the list. -->"),
  c("C16", "Hashing\n  everything-except-a-list means", "responding to real content."),
  c("C17", "Classifying a name ahead of the code", "no version moves\n  to signal the loss."),
  c("C18", "The reason is information loss", "without failing anything else."),
  c("C19", "A\n  recovery nobody is told about", "schema check exists to remove."),
  c("C20", "Added by #155 (spec `interrupted-commands`).", "Added by #155 (spec `interrupted-commands`)."),
  c("C21", "Added 2026-10-16, after issue #131", "the wrong price for a bug fix."),
  c("C22", "Translate legacy wording as you\nread:", "(the old \"delete the phase doc\" step does not apply)."),
  c("C23", "This is a convention rather than an anecdote", "found afterwards by probing."),
  c("C24", "That is not hypothetical:", "asked where the article was."),
  c("C25", "The datom-sets release block went", "which is the format to reuse.")
)
pos <- 1L
rows <- lapply(cuts, function(c) {
  starts <- gregexpr(c[2], text, fixed = TRUE)[[1]]
  if (length(starts) != 1 || starts[1] < 0) stop(c[1], ": start matches ", length(starts), " times")
  rest <- substring(text, starts)
  end <- regexpr(c[3], rest, fixed = TRUE)
  if (end < 0) stop(c[1], ": end not found")
  n <- end + attr(end, "match.length") - 1L
  data.frame(id = c[1], chars = n)
})
out <- do.call(rbind, rows)
print(out, row.names = FALSE)
cat("total to move:", sum(out$chars), "of", nchar(text), "characters (",
    round(100 * sum(out$chars) / nchar(text)), "% )\n")
