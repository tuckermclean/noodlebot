# W07 — site-stats

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C04, W01, W02, W03, W06 | none | M |

**Owns:** in `scheduler/site.py`, the build of `stats.json` (the daily counters of the public repositories' role runs); `scheduler/site-stats-schema.json` (new); `scheduler/site-w07.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the fixtures `scheduler/testdata/site-w07/` (new); in `site/`, the Models & attempts view (its route `#/models`, its link in the page shell, its rendering and its styles in `site/views.js`, `site/app.js` and `site/style.css`) and its tests `site/test/stats.test.mjs` (new) with their fixtures.
**Resolves:** #296

## Purpose
After this node the status site shows the attempt stats (C04) next to the throttle and the activity: a **Models &
attempts** panel with, per model and role, the first-attempt pass rate and the pass rate by attempt number, the fail
rate by reason, the share of slices reaching attempt 4 or stopping to ask, and the cost per completed slice, for a
repository and a date range the visitor picks. The publish step carries the figures to the gist as daily counters, so
the page can sum any range without a server; a gist without them (an older one, or before any role run) shows "no data
yet".

## Tests
- `scheduler/site-w07.test.sh` (new): `site.py build` on a fixture runtime root (`scheduler/testdata/site-w07/`) with
  role-run ledgers for a public and a private repository, and on W01's fixture (no ledger), as
  `scheduler/site.test.sh` does.
- `site/test/stats.test.mjs` (new): the view rendered from fixture `stats.json` data, from an empty one and with none,
  with the DOM helpers of `site/test/`, run by `site/site.test.sh`.
- The existing `scheduler/site.test.sh` (W01's exact file list and schema names among its checks) and every
  `site/test/*.test.mjs`, unchanged, at the node's base and head.

## Changes
1. **The counters (`site.py build`).** When at least one public repository (W01's visibility rule) has a role-run
   ledger with a line, the build writes `stats.json`: for each public repository, local day of the last 90 days, role
   and model, the counts `attempt_stats.py` builds its figures from (attempts and passes by attempt number, failures by
   reason, slices passed, reaching attempt 4 and stopped, the known cost of passed slices and their count, slices left
   out for an unknown cost, slice reviews and their `request_changes`), taken from C04's code, under the schema
   `scheduler/site-stats-schema.json`, sorted-key JSON like the other files. No private repository's figures, no label,
   path, session id or text from a ledger is written. With no such ledger, no `stats.json` is written and the build's
   output is as before. The publish step sends it as it sends every built file. *AC-1, AC-2.*
2. **The view (`site/`).** A route `#/models`, linked from the page shell, shows a table per role with a row per model:
   the first-attempt pass rate, the pass rate at attempts 1–4, the fail rate by reason (gate, review), the share
   reaching attempt 4 and the share stopped, and the cost per completed slice, each rate with its counts; a repository
   filter (all, or one) and a date range (from and to, within the published days, default the last 7) recompute it
   from the counters, kept in the route's query like the explorer's state. A figure with a count of 0 shows a dash,
   never 0%. *AC-3, AC-4.*
3. **No data yet.** With no `stats.json` in the gist, or one with no day, the view says "no data yet" and the other
   views work as before. *AC-5.*

## Gate
- **W07-AC-1** — On the fixture with ledgers, `site.py build` writes `stats.json` valid against `scheduler/site-stats-schema.json`, whose counters for the public repository over the fixture's days give, through C04's formulas, the same figures as `attempt_stats.py --json` for the same range; the private repository appears nowhere in it, and no ledger label, session id or local path appears in any output file. *Verify:* `sh scheduler/site-w07.test.sh`.
- **W07-AC-2** — On W01's fixture (no ledger) the build writes exactly W01's files and no `stats.json`, and a publish of the fixture with ledgers sends `stats.json` in its PATCH; `scheduler/site.test.sh` passes as at the node's base. *Verify:* `sh scheduler/site-w07.test.sh`, `sh scheduler/site.test.sh`.
- **W07-AC-3** — From fixture `stats.json` data, `#/models` shows per role and model the first-attempt pass rate, the pass rates at attempts 1–4, the gate and review fail rates, the shares reaching attempt 4 and stopped and the cost per completed slice equal to the fixture's expected values, each with its counts, and a dash where a count is 0. *Verify:* `site/test/stats.test.mjs` (by `sh site/site.test.sh`).
- **W07-AC-4** — Choosing one repository and a date range in the view changes the figures to the fixture's expected values for that repository and range, and the choice survives a reload through the route's query. *Verify:* `site/test/stats.test.mjs` (by `sh site/site.test.sh`).
- **W07-AC-5** — With a gist that has no `stats.json`, and with one that has no day, the view says "no data yet" and throws no error, and the repositories, throttle and activity views render as at the node's base; every other `site/test/*.test.mjs` passes. *Verify:* `site/test/stats.test.mjs`, `sh site/site.test.sh`.

## Risks
- Daily counters for 90 days, per repository, role and model, stay small, but the gist's file limit is not checked
  here; a gist truncates a large file, which W03's poller reads through `raw_url`.
- The page recomputes C04's formulas in JavaScript: two copies of one definition. W07-AC-1 and W07-AC-3 pin both to
  the same expected figures, so a change to one shows in the other's test.
