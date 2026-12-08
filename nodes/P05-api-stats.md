# P05 — api-stats

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C04, P01 | none | S |

**Owns:** in `scheduler/api.py`, the `GET /v1/stats` and `GET /v1/repos/<owner>/<name>/stats` routes and their lines in the header comment; the schema `scheduler/api-schema/v1/stats.json` (new); `scheduler/api-p05.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the fixtures `scheduler/testdata/api/p05/` (new); the stats line of the README's API section.
**Resolves:** #296

## Purpose
After this node the API serves the attempt stats (C04), so `nbctl`, scripts and the owner's tools read them over the
socket like every other resource: for every listed repository or one, for any date range, with the same fields as
`attempt_stats.py --json` and a schema like the other resources'.

## Tests
- `scheduler/api-p05.test.sh` (new): the API over its Unix socket on a fixture runtime root with role-run ledgers
  for two repositories (`scheduler/testdata/api/p05/`), as `scheduler/api-t05.test.sh` does.
- The existing `scheduler/api*.test.sh`, unchanged, at the node's base and head.

## Changes
1. **The routes.** `GET /v1/stats` gives the stats of every listed repository, `GET /v1/repos/<owner>/<name>/stats`
   those of one, each with `?since=YYYY-MM-DD` and `?until=YYYY-MM-DD` (default: the last 7 days), computed by
   `attempt_stats.py`'s `stats` function (loaded from its file, as `api.py` loads the harness), with `"version": 1`. A
   bad date is answered 400 and an unknown repository 404, each with a JSON body. The routes read only the ledgers and
   write nothing. *AC-1, AC-2.*
2. **The schema.** `scheduler/api-schema/v1/stats.json` describes the object, served at `/v1/schema/stats`. *AC-3.*
3. **The README.** The API section lists the two routes and their date options. *AC-3.*

## Gate
- **P05-AC-1** — `GET /v1/stats` and `GET /v1/repos/<owner>/<name>/stats` give the same figures as `attempt_stats.py --json` on the same fixture ledgers (all repositories, and that one), for the default range and for a `?since=`/`?until=` range that leaves runs out. *Verify:* `sh scheduler/api-p05.test.sh`.
- **P05-AC-2** — A bad `since` or `until` is answered 400 and an unknown repository 404, each with a JSON body; a repository with no ledger gives empty groups with status 200; no file under the fixture's runtime root changes. *Verify:* `sh scheduler/api-p05.test.sh`.
- **P05-AC-3** — `/v1/schema/stats` serves `scheduler/api-schema/v1/stats.json`, and every stats response of the test is valid against it and has `"version": 1`; `api.py` still imports only the standard library, and the other API tests pass as at the node's base; the README's API section names the routes. *Verify:* `sh scheduler/api-p05.test.sh`, `sh scheduler/api.test.sh`; the README by review.

## Risks
- The stats are computed per request from every ledger: a large ledger makes the request slow. The ledgers grow by a
  few lines per node; a cache waits until a measured request is slow.
