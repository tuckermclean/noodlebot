# W09 — pool-panel

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W03, W06, W08 | W10 | M |

**Owns:** in `site/`, the throttle view's pools part (its rendering in `site/views.js`, its styles in `site/style.css`) and its tests `site/test/pools.test.mjs` (new) with their fixtures `site/test/fixtures/pools/` (new); the pool panel's paragraph in the README's status-site section.
**Resolves:** #364

## Purpose
After this node the status site's throttle view shows every pool W08 published. Each pool is a card with its name and
harness, a badge (eligible, soft hold, hard hold or off) with the reason and a reset countdown, its windows as meters
and its five-hour chart where it has history, and, for a metered pool, its spend against its limit. Above the cards sit
one overall line, "new work can start on: <pools>" or "every pool is held until <time>", and the month's metered spend
against the owner's budget; below them the strip of the pools the last sessions ran on. A gist with no `pools.json`
(one profile, an older gist) shows the view exactly as W06 made it.

## Tests
- `site/test/pools.test.mjs` (new): the throttle view rendered from fixture `pools.json` data (all four states, a
  metered pool, a Codex pool, a pool with no history, no `month`, empty `recent`, an empty `summary.open`), and from
  data with no `pools.json`, with the DOM helpers of `site/test/`, run by `site/site.test.sh`.
- Every existing `site/test/*.test.mjs`, unchanged, at the node's base and head.

## Changes
1. **The cards.** With `pools.json` in the data, `#/throttle` renders one card per pool, in the file's order, each
   with `data-pool=<name>`: the name and harness, a badge whose `data-state` is the pool's state with the reason as
   text and, when `reopens` is set, W06's reset countdown; the pool's windows as W06's meters and its `history` as
   W06's chart (neither when it has none); and, for a pool with `spend`, a meter of its settled, unknown and reserved
   spend against its limit. A subscription pool shows no money figure. Every text is HTML-escaped, as in W03.
   *W09-AC-1, W09-AC-2.*
2. **The overall line and the month.** The first line of the view reads `new work can start on: <names>` from
   `summary.open`, or `every pool is held until <time>` from `summary.reopens` (and `every pool is held` when it is
   null); with `month`, a line gives its month, metered spend, budget and what remains. *W09-AC-3.*
3. **The recent sessions.** A strip lists the pools of `recent`, newest first, each with its harness and age, so a move
   from one pool to another reads along it. *W09-AC-4.*
4. **No `pools.json`.** Without the file the view renders as W06 made it: the plan's windows, the held or open line
   and the chart, with W06's tests passing. *W09-AC-5.*

## Gate
- **W09-AC-1** — From fixture `pools.json` data, `#/throttle` has one `data-pool` card per pool in the file's order, each with its name, harness, badge `data-state`, reason and, where `reopens` is set, a countdown from the page's clock. *Verify:* `site/test/pools.test.mjs` (by `sh site/site.test.sh`).
- **W09-AC-2** — A card shows its windows as meters and its history chart when the pool has them and neither when it has none; a metered pool's card shows its spend against its limit, and a subscription or Codex pool's card shows no money figure; a text holding `<script>` or `"` is shown escaped. *Verify:* `site/test/pools.test.mjs` (by `sh site/site.test.sh`).
- **W09-AC-3** — The overall line says `new work can start on: ` with the open pools' names, or `every pool is held until ` with the earliest reopening time, or `every pool is held` with none; with `month` the month's spend, budget and remainder show, and without it no such line. *Verify:* `site/test/pools.test.mjs` (by `sh site/site.test.sh`).
- **W09-AC-4** — The recent-sessions strip lists the pools of `recent`, newest first, and is absent when `recent` is empty. *Verify:* `site/test/pools.test.mjs` (by `sh site/site.test.sh`).
- **W09-AC-5** — With no `pools.json`, `#/throttle` renders as at the node's base, and every other `site/test/*.test.mjs` passes. *Verify:* `site/test/pools.test.mjs`, `sh site/site.test.sh`.

## Risks
- Four states, a meter, a chart and a countdown per card make a long page with many pools; the cards stack and wrap
  at W06's phone width, and nothing here limits how many pools a machine has.
- The page's clock moves the countdown and the "held until" line between polls, so the overall line can disagree with
  the file for up to a poll interval; the age pill shows how old the data is.
