# W10 — route-trail

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W08, W09, S32 | none | S |

**Owns:** in `scheduler/site.py`, the `routes` part of `pools.json` (reading `state/routes.jsonl`) and its schema, `scheduler/site-routes-schema.json` (new; `site-pools-schema.json` stays W08's, which W08-AC-3 holds exactly); in `site/views.js` and `site/style.css`, the throttle view's route trail; `scheduler/site-w10.test.sh` (new), `site/test/routes.test.mjs` (new) and their fixtures `scheduler/testdata/site-w10/` and `site/test/fixtures/routes/` (new) and the test's line in the `Makefile`'s `TESTS`.
**Resolves:** #364

## Purpose
After this node the pool panel shows where the router sent work. With the routes ledger S31 writes and S32's routed
starts fill, `pools.json` carries the last ten picks (when, which role and rung, which model on which pool) and, for a
pick whose unit last ran on another pool, that pool, so a sideways move to another pool is visible. No unit,
repository or candidate list is published. Without a ledger, or on a machine that does not route, nothing changes.

## Tests
- `scheduler/site-w10.test.sh` (new): `site.py build` on a runtime root whose `state/routes.jsonl` has picks, a `none`
  decision and a sideways move, with W08's capacity fixture; and with no ledger.
- `site/test/routes.test.mjs` (new): the view rendered from `pools.json` with and without `routes`.
- W08's and W09's tests and `scheduler/site.test.sh`, unchanged, at the node's base and head.

## Changes
1. **The routes (`scheduler/site.py`).** When `pools.json` is written and `state/routes.jsonl` has picks, it also
   holds `routes`: the last ten decisions that chose a model, newest first, each with `time`, `role`, `rung`, `model`,
   `pool` and `moved_from`, the pool the same unit's previous pick chose when that differs, else null. A decision with
   no pool (`none`) is left out. The unit, the candidates and their reasons are not published. A ledger that is
   missing, empty or unreadable gives no `routes` and an unchanged file. `scheduler/site-routes-schema.json` names the keys
   and types of `routes`. *W10-AC-1, W10-AC-2.*
2. **The trail (`site/`).** The throttle view lists `routes` under the recent-sessions strip, newest first, marking a
   pick with `moved_from` (`from <pool>`); no `routes` shows no trail. *W10-AC-3.*

## Gate
- **W10-AC-1** — On a fixture ledger with picks, a `none` decision and a unit whose second pick is on another pool, `pools.json` holds the last ten picks newest first with `time`, `role`, `rung`, `model`, `pool` and `moved_from` (the earlier pool for the moved unit, else null), the `none` decision left out, and no unit, candidate or reason text. *Verify:* `sh scheduler/site-w10.test.sh`.
- **W10-AC-2** — With no ledger, an empty one or an unreadable one, `pools.json` is as at W08's head, with no `routes`. *Verify:* `sh scheduler/site-w10.test.sh`.
- **W10-AC-3** — The throttle view lists the picks with their model and pool, marks a moved pick with its earlier pool, and shows no trail without `routes`; W09's tests pass. *Verify:* `site/test/routes.test.mjs` (by `sh site/site.test.sh`).

## Risks
- `routes.jsonl` grows without a bound the ledger's own node sets; the build reads only its tail, as `site.py`
  reads the loop log's.
- A unit's previous pick is found by its unit field in the ledger; a unit whose earlier picks are older than the tail
  read shows no `moved_from`.
