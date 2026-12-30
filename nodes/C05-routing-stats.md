# C05 — routing-stats

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C04, P05, S52 | C10, S35 | M |

**Owns:** `scheduler/routing_stats.py` (new: the figures per role, rung, target, model and pool, the command and its `stats`
function); in `scheduler/role_runs.py`, filling a run's line from its role session's result and route when the run was a
role request (S33); in `scheduler/api.py`, the `GET /v1/routing` and `GET /v1/repos/<owner>/<name>/routing` routes and
their lines in the header comment; the schema `scheduler/api-schema/v1/routing.json` (new); in `scheduler/report.py`,
the status issue's Routing lines; in `README.md`, the command and the routes; `scheduler/routing_stats.test.sh` (new),
`scheduler/role-runs-c05.test.sh` (new), `scheduler/api-c05.test.sh` (new), `scheduler/report-c05.test.sh` (new), the
fixtures `scheduler/testdata/routing-stats/` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #345, #440

## Purpose
After this node the owner can see what the inference market buys. From the routes ledger (S52) and the role-run ledgers
(C03), `routing_stats.py` gives, per role, rung, target, model and pool for a date range: verified throughput, first-pass
success, rework and effective cost. The API serves them and the status issue carries one Routing line per role for the
last 7 days. They are for the owner's decisions on targets, prices and ladder membership.

## Tests
- `scheduler/role-runs-c05.test.sh` (new): a role-run line whose run was a role request is filled from the role
  session's result (target, harness, model, pool, tokens, cost basis, wall time) and its route, and a sideways restart's runs are each counted
  with their own route; historical subagent records remain readable with unknown target and rung.
- `scheduler/routing_stats.test.sh` (new), on fixture ledgers under `scheduler/testdata/routing-stats/`: each figure of
  Changes 1 for a fixture with two pools, three targets over two rungs and the roles tester, implementer and
  slice_reviewer, with merged and unmerged nodes; an unknown cost skipped and counted apart, never as 0; the date range;
  `--json`; a malformed line skipped and counted.
- `scheduler/api-c05.test.sh` (new): both routes, their date options, 400 on a bad date, 404 on an unknown repository,
  the schema at `/v1/schema/routing`.
- `scheduler/report-c05.test.sh` (new): the status issue's Routing lines for the last 7 days, `no routed runs recorded`
  with an empty ledger, and the section posted without them, with one stderr line, when the computation fails.
- The existing `scheduler/attempt_stats.test.sh`, `scheduler/role_runs.test.sh` and `scheduler/api-p05.test.sh`,
  unchanged, at the node's base and head: every `PASS:` line the same.

## Changes
1. **The figures (`scheduler/routing_stats.py`, new).** Per role, tier, model and pool, and over all of them, for the
   runs in the range (as C04 counts a range):
   - **verified throughput**: the slices passed in nodes whose PR has merged, counted for each model that ran a role
     in them, and per week;
   - **first-pass success**: the share of a role's first runs in a slice that succeeded (an implementer `green`, a
     tester `red_ok`, a reviewer with a verdict) with no later run of that role in the slice;
   - **rework**: the runs after the first per slice and role, and the reviewers' `request_changes` per implementer
     model;
   - **effective cost**: the known cost of every run, failed and sideways ones included, per verified slice, with the
     runs of unknown cost counted apart.
   Each figure carries the counts it is made from. `routing_stats.py [--repo] [--since] [--until] [--json]` prints them,
   and `stats(root, repos, since, until)` returns the JSON object. Standard library only. *C05-AC-2.*
2. **Role sessions in the ledger (`scheduler/role_runs.py`).** A run made by a role request is filled from its role
   session's result event and route (S33) with C06 billing evidence. Each route of a sideways restart is its own run. Recorded historical subagent results remain readable. *C05-AC-1.*
3. **The API (`scheduler/api.py`).** `GET /v1/routing` and `GET /v1/repos/<owner>/<name>/routing`, with `?since=` and
   `?until=` (default the last 7 days), from `stats()`, under `scheduler/api-schema/v1/routing.json` served at
   `/v1/schema/routing`; 400 on a bad date and 404 on an unknown repository, as P05. *C05-AC-3.*
4. **The status issue (`scheduler/report.py`).** A Routing part with one line per role for the last 7 days: the model
   and pool with the most verified slices, its first-pass success and effective cost, and the role's rework; or
   `no routed runs recorded`. A failed computation leaves the part out with one stderr line. *C05-AC-4.*
5. **The README (`README.md`).** The command, the routes and the sentence that the command is read-only.
   *C05-AC-5.*
6. **Mixed records.** Use null for a fixed binding’s rung, preserve historical runs using their recorded dimensions, and report subscription window evidence apart from metered amounts. *C05-AC-6.*

## Gate
- **C05-AC-1** — A role-run line of a role request is filled from its role session's result and route, each sideways route counted as its own run, and a historical subagent dispatch remains readable with unknown target and rung. *Verify:* `sh scheduler/role-runs-c05.test.sh`.
- **C05-AC-2** — `routing_stats.py` gives each figure of Changes 1 per role, rung, target, model and pool with its counts for the fixture ledgers and range, skips unknown costs without counting them as 0, and counts malformed lines. *Verify:* `sh scheduler/routing_stats.test.sh`.
- **C05-AC-3** — Both API routes answer the figures with their date options, 400 on a bad date, 404 on an unknown repository, and the schema is served at `/v1/schema/routing`. *Verify:* `sh scheduler/api-c05.test.sh`.
- **C05-AC-4** — The status issue has one Routing line per role for the last 7 days, `no routed runs recorded` with an empty ledger, and no part with one stderr line when the computation fails. *Verify:* `sh scheduler/report-c05.test.sh`.
- **C05-AC-5** — The README names `routing_stats.py`, its options, both routes and that the command is read-only. *Verify:* `grep -n 'routing_stats\|/v1/routing' README.md`, recorded in the PR, with the reviewer's check of each line against the code.
- **C05-AC-6** — Fixed targets use a null rung, and historical runs without a target remain in a historical group. Subscription allowance observations remain distinct from USD totals. *Verify:* routing statistics fixtures with mixed historical, target-priced and subscription entries.

## Risks
- A slice is credited to every model that ran in it, so throughput per model overlaps; the counts make that visible.
- Few runs per target make the rates noisy; each figure's counts are shown so the owner can weigh them.
- A node merged long after its slices ran counts its slices in the range of their last run, as C04 does.
