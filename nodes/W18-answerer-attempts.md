# W18 — answerer-attempts

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S70, W13 | none | S |

**Owns:** the answerer figures in the stats build of `scheduler/site.py` and `scheduler/site-stats-schema.json`, and in Models & attempts in `site/views.js`; `scheduler/site-w18.test.sh` and `site/test/answerer.test.mjs` (new) and their Makefile entries.
**Resolves:** #498

## Purpose
Models & attempts shows what the answerer did: its runs by model and effort, their cache usage where reported, their decisions and their outcomes.

## Tests
- `scheduler/site-w18.test.sh` (new): published figures from a scratch ledger.
- `site/test/answerer.test.mjs` (new): the rendered figures.

## Changes
1. The public data adds, per repository and day, `answerer` runs by model and effort with cache tokens, decisions (accepted, left to the owner, voided) and outcomes (shadow, posted, overridden), under W12's visibility and publication rules, with no question or answer text. *W18-AC-1.*
2. The page shows them with counts and denominators; unreported cache usage reads as unknown, not zero. *W18-AC-2.*

## Gate
- **W18-AC-1** — Published figures equal the ledger's `answerer` records for public repositories, validate against the schema and hold no question, answer or path text. *Verify:* `sh scheduler/site-w18.test.sh`.
- **W18-AC-2** — The page renders runs, decisions and outcomes, with unknown cache usage marked and hostile values inert. *Verify:* `sh site/site.test.sh`.

## Risks
- The outcome of a posted answer can change after publication when the owner overrides it: the figure follows the ledger.
