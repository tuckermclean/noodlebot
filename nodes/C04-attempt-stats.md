# C04 — attempt-stats

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C03, U02 | C05, C07, P05, W07 | M |

**Owns:** `scheduler/attempt_stats.py` (new), `scheduler/attempt_stats.test.sh` (new), `scheduler/report-c04.test.sh` (new) and their lines in the `Makefile`'s `TESTS`, the fixtures `scheduler/testdata/attempt-stats/` (new); in `scheduler/testdata/report-w05.golden`, the added block of the Monday overview's `Models & attempts` heading and `no role runs recorded` (owner's answer on issue #296, 2026-12-11); in `scheduler/report.py`, the attempt-stats line of the morning overview; in the README, the line of the section on watching the loop that names `attempt_stats.py`.
**Resolves:** #296

## Purpose
After this node the owner can decide model tiers from data: a script computes, from the role-run ledgers C03 writes,
how often each model's attempts pass the first time and at each later attempt, why they fail, how many slices reach
the strongest-model attempt or stop to ask, what a completed slice costs in all its attempts and reviews, and how often
the reviewer rejects each implementer model's work. It prints them for any date range, and the log issue carries a
weekly line of them. Changing a model tier is not part of it.

## Tests
- `scheduler/attempt_stats.test.sh` (new): `attempt_stats.py` on fixture ledgers under
  `scheduler/testdata/attempt-stats/` (two repositories in a scratch runtime root's `~/.config/noodlebot/repos`, slices
  that pass at attempts 1, 2 and 4, a stopped slice, a slice with an unknown cost, `unrecorded` and `abandoned` runs,
  runs on two implementer models and on either side of a date range, a malformed line, and a directory at one ledger's path), every expected figure worked out by hand in the
  fixture's README.
- `scheduler/report-c04.test.sh` (new): `report.py`'s morning overview with a fixed clock (`NOODLEBOT_NOW`) on a
  Monday and on another day, against the fake forge, as `scheduler/report-log.test.sh` does.
- Exercise ownership of labeled and unlabeled rows on shared ledger paths, count malformed lines once, and
  check that the weekly overview uses the same ownership rules.
- The existing `scheduler/report*.test.sh`, unchanged, at the node's base and head.

## Changes
1. **The figures (`scheduler/attempt_stats.py`, new).** From the ledgers (`role-runs.jsonl` in each listed
   repository's state folder), per repository, role and model and over all of them, for the runs whose `started` falls
   in the range (local dates, both ends included; a slice counts in the range of its last run):
   - implementer attempts: the pass rate at attempt 1 (the first-attempt pass rate) and at each attempt number 1–4
     (attempts at that number that were `green`, over attempts at that number with an outcome other than `unrecorded`);
   - the fail rate by reason: the share of those attempts that were `gate_failed`, `review_rejected` and `abandoned`;
   - slices: the share that reached attempt 4 and the share that stopped, over slices with a slice line;
   - the cost per completed slice: the mean `cost_usd` of passed slices whose cost is known, with the number of passed
     slices left out for an unknown cost;
   - reviewers: the share of slice reviews that were `request_changes`, per model of the implementer attempt reviewed;
   - for every figure, the counts it is made from.
   Slice figures are grouped by the model of the slice's first implementer attempt (the tier being weighed). An
   unknown cost or token count is skipped, never counted as 0; a run with an unknown model is grouped under `unknown`.
   Use the canonical repository identity from a row's `repo` label when present. Assign an unlabeled row to the
   ledger's owner when there is a single identifiable owner. A ledger is shared when multiple configured
   repositories map to it or its labeled rows identify more than one repository. Exclude unlabeled rows whose
   ownership is ambiguous.
   *AC-1, AC-2, AC-3, AC-4.*
2. **The command.** `attempt_stats.py [--repo <owner/name>] [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--json]` prints a
   table of change 1's figures (by default every listed repository and the last 7 days), or with `--json` one object
   `{"version": 1, "since", "until", "repos", "groups": [...], "skipped": {"ledgers": [...], "lines": <n>}}`, the form
   the API (P05) and the site (W07) reuse; a bad date or an unknown repository exits 2 with a message. A missing ledger
   is a repository with no runs, not a skip. A ledger that exists but cannot be read (a directory at its path, no read
   permission) is skipped and its repository named in `skipped.ledgers`; a malformed line is skipped and counted in
   `skipped.lines`; neither stops the command. Read and parse each shared ledger once per statistics request.
   Count each malformed line and each unlabeled row with ambiguous ownership once in `skipped.lines`.
   A function `stats(root, repos, since, until)` returns the same object. Standard library only. *AC-1, AC-5.*
3. **The weekly line.** The morning overview of a log issue whose date is a Monday gets, after the summary,
   `**Models & attempts, <since> to <until>:**` and one line per implementer model of the last 7 days (the first-attempt
   pass rate, the fail rate by reason, the share reaching attempt 4 and stopped, the cost per completed slice, with the
   slice count), or `no role runs recorded` when there are none. It covers the log issue's own repository only
   (`report.py`'s `--repo`, its ledger in the `--state` folder), using change 1's ownership rules even when the
   ledger is shared. Each repository has its own log issue. Other days'
   overviews have no such line. The computation failed when `stats()` raises or names that repository's ledger in
   `skipped.ledgers` (unreadable); then stderr gets one line and the overview is posted without the heading. A missing
   ledger is no failure: it gives `no role runs recorded`. *AC-6.*
4. **The README.** The section on watching the loop names `scheduler/attempt_stats.py` and its date range options.
   *AC-5.*

## Gate
- **C04-AC-1** — On the fixture ledgers, `attempt_stats.py --json` gives each implementer model's pass rate at attempts 1, 2, 3 and 4 and its counts equal to the fixture's expected values, `unrecorded` attempts left out of the counts. *Verify:* `sh scheduler/attempt_stats.test.sh`.
- **C04-AC-2** — The fail rate by reason (`gate_failed`, `review_rejected`, `abandoned`), the shares of slices reaching attempt 4 and stopping (the stopped slice counted), and the reviewer's `request_changes` rate per implementer model equal the fixture's expected values. *Verify:* `sh scheduler/attempt_stats.test.sh`.
- **C04-AC-3** — The cost per completed slice is the mean of the passed slices' costs over all their attempts and reviews (the fixture's expected value), the stopped slice and the slice with an unknown cost are left out of it, and the output counts the one left out for an unknown cost; no figure counts an unknown cost as 0 (a variant ledger with that slice's cost 0 gives a different mean). *Verify:* `sh scheduler/attempt_stats.test.sh`.
- **C04-AC-4** — Figures are given per repository, per role and per model and over all; `--repo` limits them to one repository; `--since` and `--until` keep only the runs in the range, both ends included (the fixture's runs either side of it are left out). *Verify:* `sh scheduler/attempt_stats.test.sh`.
- **C04-AC-5** — With no options the command prints a table of the last 7 days for every listed repository; a bad date and an unknown repository exit 2 with a message; a missing ledger gives no runs and no skip; an unreadable ledger (a directory at its path) and a malformed line are skipped, counted in `skipped`, and do not stop it; the README names the command and its options. *Verify:* `sh scheduler/attempt_stats.test.sh`; the README by review.
- **C04-AC-6** — With the clock on a Monday the morning overview has the `Models & attempts` heading for the last 7 days and one line per implementer model of the log issue's own repository with the figures of change 3, none from a second listed repository's ledger (or `no role runs recorded` with an empty or missing ledger); on a Tuesday it has none; with a directory at the ledger's path (unreadable) the overview is still posted, without the heading, and stderr has one line; the other report tests pass as at the node's base. *Verify:* `sh scheduler/report-c04.test.sh`, `sh scheduler/report-log.test.sh`.

## Risks
- Small numbers: a week holds few slices per model, so rates swing; the output gives the counts with each rate.
- A slice whose node is still running has no slice line yet: it counts in the attempt figures, not in the slice ones.
- No overview on a Monday (the loop stopped that day) means no weekly line that week; the command still gives it.
