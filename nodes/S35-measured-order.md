# S35 — measured-order

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S31, C05 | none | M |

**Owns:** in `scheduler/router.py`, the measured order of a rung's candidates (the settings file
`~/.config/noodlebot/routing`, each candidate's measured key and its `order_key` in `state/routes.jsonl`); in
`scheduler/routing_stats.py`, the input and output tokens carried with the effective cost figure;
`scheduler/router-s35.test.sh` (new), `scheduler/routing-stats-s35.test.sh` (new), `scheduler/readme-s35.test.sh` (new),
the fixtures `scheduler/testdata/router-s35/` (new) and their lines in the `Makefile`'s `TESTS`; in `README.md`, the
measured order in the router's part and the settings file's keys in the Tuning table.
**Resolves:** #345

## Purpose
After this node "best value" within a rung counts what a model has delivered, not only its price and spare allowance.
Once a model has run a role often enough in a recent window, `router.py pick` orders it among the rung's candidates by
its measured effective cost per verified slice for that role (C05's figure), so a cheap model that keeps failing loses
its place to one that verifies for less. A model with too few runs keeps the place S31's order gives it. The router
still only orders the models of the rung the orchestrator asked for: tiers, ladders, rungs, prices and the catalog
stay the owner's, and C05's figures still change none of them.

## Tests
- `scheduler/router-s35.test.sh` (new): `router.py pick` with fixture catalogs, a version 2 policy, profiles, capacity
  readings and fixture routes and role-run ledgers under `scheduler/testdata/router-s35/`, in a scratch runtime root
  with a scratch `~/.config/noodlebot/`:
  - with no ledgers, and with every model below the minimum, the pick and the candidates' order are S31's, each
    candidate's `order_key` is `s31` with its reason (`below minimum: <n> of <min> runs`);
  - two metered models over the minimum: the one with the lower cost per verified slice comes first although its
    blended price is higher, each `order_key` is `measured` with its value and counts;
  - a measured model with no verified slice in the window goes after every other candidate;
  - an unmeasured model between two measured ones keeps its S31 position while the measured ones swap;
  - unknown-cost runs scaled in as Changes 2 says, and a model whose every run has an unknown cost left unmeasured;
  - a subscription model's displaced-allowance key (Changes 3): its tokens priced at the rung's cheapest qualified
    metered model and scaled by its pool's utilization, the same runs at 0.2 and at 0.9 utilization placed before and
    after a metered model, and the 1 USD per Mtok reference on a rung with no metered model;
  - the window: runs older than `MEASURED_WINDOW_DAYS` not counted; the settings file's two keys, their defaults
    without the file, and a value that is not a positive integer replaced by its default with one stderr line;
  - a stats computation that fails: S31's order, every `order_key` `s31` with the reason, one stderr line, exit as S31;
  - for each case, the qualified candidates, the rung, its tiers and effort equal those of the same pick with
    `MEASURED_MIN_RUNS` above every count, and the policy, catalog and settings files are byte-identical afterwards.
- `scheduler/routing-stats-s35.test.sh` (new): on C05's fixture ledgers, the effective cost figure carries the input and
  output tokens of the runs it counts, per role, tier, model and pool, with `--json` and `stats()`.
- `scheduler/readme-s35.test.sh` (new): the README's router part and Tuning table.
- The existing `scheduler/router.test.sh` and `scheduler/routing_stats.test.sh`, unchanged, at the node's base and head:
  every `PASS:` line the same.

## Changes
1. **The settings (`~/.config/noodlebot/routing`).** `KEY=VALUE` lines read at each pick: `MEASURED_MIN_RUNS` (default
   5), the runs of a role a model needs in the window to be measured, and `MEASURED_WINDOW_DAYS` (default 28). A missing
   file gives both defaults; a value that is not a positive integer gives its default and one stderr line. Only the
   owner edits the file. *S35-AC-1.*
2. **The measured key (`scheduler/router.py`).** For a pick's role, the router takes C05's `stats()` over every
   repository for the window ending now, and for each qualified candidate the figures of that role on its model and
   pool: its runs (failed and sideways ones included), verified slices, known cost and runs of unknown cost. A
   candidate with fewer runs than the minimum is unmeasured. Otherwise its key is its effective cost per verified slice:
   the known cost, scaled by runs over known-cost runs when some costs are unknown, divided by the verified slices; a
   model whose every run has an unknown cost is unmeasured, and one with no verified slice has no finite key. A role
   C05 records no runs for (a session role such as `orchestrator`) leaves every candidate unmeasured. Missing ledgers
   count as no runs; a computation that fails leaves every candidate unmeasured, with the reason. *S35-AC-1.*
3. **A subscription's displaced allowance.** A subscription run's cost is the allowance it displaces: its input and
   output tokens priced at the rung's cheapest qualified metered model (by S31's blended price), times its pool's most
   used window's utilization in T06's current reading (0 to 1; 1 without a reading), so an allowance with room costs
   little and a nearly used one costs what the displaced work will pay. With no metered model qualified in the rung,
   the reference price is 1 USD per Mtok for input and output, which orders subscription models among themselves. The
   key is then formed as in Changes 2. *S35-AC-3.*
4. **The order.** S31 orders the qualified candidates first (Changes 4 there). Then the measured candidates with a
   finite key are reordered among the positions they hold in that order, lowest key first (ties keep S31's order);
   the measured ones with no finite key move after every other candidate, in S31's order; unmeasured candidates keep
   their positions. The claim then runs over the result as S31's Changes 5 says. *S35-AC-2.*
5. **The record.** Each candidate's entry in its `routes.jsonl` line gains `order_key`: `measured` with the key (or
   `null`), runs, verified slices, runs of unknown cost and the window; or `s31` with S31's key and the reason it was
   not measured. The line gains the settings in force and the pick's own `order_key`. *S35-AC-1.*
6. **Never the owner's settings.** The router changes no tier, ladder, rung, price, catalog entry or policy: the
   candidates that qualify, the rung, its tiers and effort are S31's for the same inputs, and only their order
   differs; no file but `routes.jsonl` and T06's claim is written. *S35-AC-4.*
7. **Tokens with the effective cost (`scheduler/routing_stats.py`).** The effective cost figure carries the input and
   output tokens of the runs it counts (unknown counts apart), in the command's output, `--json` and `stats()`; C05's
   keys and figures are unchanged. *S35-AC-5.*
8. **The README (`README.md`).** The router's part gains the measured order, the displaced-allowance cost and that the
   owner's tiers, ladders and prices are untouched; the Tuning table gains the file and its two keys. *S35-AC-6.*

## Gate
- **S35-AC-1** — The router reads `MEASURED_MIN_RUNS` and `MEASURED_WINDOW_DAYS` from `~/.config/noodlebot/routing` (defaults 5 and 28, an invalid value its default with one stderr line), measures a candidate from C05's figures for the pick's role on its model and pool in the window only when it has the minimum runs, and records each candidate's `order_key` (`measured` with the key and counts, or `s31` with the reason) and the pick's in `routes.jsonl`; with no ledgers, every model below the minimum, or a failed computation, the order and pick are S31's. *Verify:* `sh scheduler/router-s35.test.sh`.
- **S35-AC-2** — Measured candidates with a finite cost per verified slice are reordered among their S31 positions, lowest first; a measured candidate with no verified slice goes last; unmeasured candidates keep their positions. *Verify:* `sh scheduler/router-s35.test.sh`.
- **S35-AC-3** — A subscription model's measured cost is its runs' tokens priced at the rung's cheapest qualified metered model times its pool's utilization (1 USD per Mtok with no metered model in the rung), so the same runs order it before a metered model at low utilization and after it at high. *Verify:* `sh scheduler/router-s35.test.sh`.
- **S35-AC-4** — For every case the qualified candidates, the rung, its tiers and effort equal those of the same pick with nothing measured, and the policy, catalog and settings files are unchanged. *Verify:* `sh scheduler/router-s35.test.sh` and the unchanged `PASS:` lines of `sh scheduler/router.test.sh`.
- **S35-AC-5** — `routing_stats.py` and `stats()` give the input and output tokens with each effective cost figure, and C05's cases pass unchanged. *Verify:* `sh scheduler/routing-stats-s35.test.sh` and the unchanged `PASS:` lines of `sh scheduler/routing_stats.test.sh`.
- **S35-AC-6** — The README's router part names the measured order, its minimum and window, the displaced-allowance cost and that tiers, ladders and prices stay the owner's, and the Tuning table names `~/.config/noodlebot/routing` with both keys and defaults. *Verify:* `sh scheduler/readme-s35.test.sh`.

## Risks
- The minimum counts runs, not verified slices, so a model that keeps failing is measured (with no finite key) and
  moves last; runs in a node still in flight count as unverified until it merges, so a busy model can drop for a while.
  The window and the minimum damp that.
- A model that is never picked is never measured: a cheap failing model loses its place only to models measured beside
  it, and an unmeasured one keeps S31's place until sideways moves or the owner's catalog give it runs.
- Utilization stands in for how much of the allowance will be displaced; an allowance that resets before it is used
  up displaced less than its key says. T06's pace hold still guards the allowance.
- C05 credits a slice to every model that ran in it, so a model that only ran beside a strong one looks cheaper per
  verified slice than alone.
- Each pick computes the figures from the ledgers; a large ledger makes a pick slower, which the window bounds.
