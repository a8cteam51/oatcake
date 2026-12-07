# Grading the summaries

A keyword check (`score.py`) sees whether a decision is mentioned. It can't see a summary that gets a
number, a name or an owner wrong. So every summary is also read against the transcript, blind:
`blind.py hide` gives each one a label, and the grader doesn't know which model wrote it.

Give each batch to its own grader. That can be a person or a model (in Claude Code, one subagent per
batch, run at the same time). Use the prompt below with the two paths filled in. Save each report as
a file, then add them up with `blind.py tally`.

---

You are fact-checking AI-written meeting summaries against the meeting transcript. The call is
invented test data (placeholder names); nothing here is real.

Files (read-only; do not create or edit any file):
- Transcript: `<grade dir>/transcript.md` (a ~35-minute call, timestamps like [12:34])
- Summaries: every .md file in `<grade dir>/batchN/` (labelled S01, S02, …). Each was written by a
  different model from the same transcript. You don't know which model wrote which, and that's
  deliberate.

Read the whole transcript first. Then check every factual claim in each summary against it: names,
who said or decided what, numbers, amounts, dates, counts, decisions and their reasons, and who owns
which commitment. Be exhaustive and strict. A summary that compresses correctly is fine; do not
penalise style, length, headings or structure.

Classify each error:
- SERIOUS: would mislead someone acting on these notes. Examples: a wrong or invented number, amount,
  date or person; a decision stated wrongly; an idea that was rejected or later reversed presented as
  agreed; a commitment given to the wrong owner; content that isn't in the call at all.
- MINOR: imprecise but not misleading. Examples: an incidental remark given to the wrong speaker, a
  slightly loose paraphrase, an over-confident word.

Return only this report as your final message, one block per summary, in label order:

### S01
SERIOUS (n):
- "exact quote from the summary" — transcript: "exact quote" [mm:ss]
MINOR (n):
- "exact quote from the summary" — transcript: "exact quote" [mm:ss]
Rejected or reversed ideas shown as agreed: none / list
Important decisions missing: none / brief list
Verdict: one sentence on how far a reader could trust it.

After the blocks, add a ranking from most to least trustworthy, one line each with its serious and
minor counts.
