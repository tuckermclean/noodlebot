# S35 — measured-order

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C05 | none | M |

**Owns:** read-only same-rung measurements in `scheduler/routing_stats.py`, their documented settings and output in `README.md`, and new focused measurement tests, fixtures and Makefile entries.
**Resolves:** #345, #440

## Purpose

The owner can compare same-rung targets by measured effective cost per verified slice and use those figures to revise membership or billing assumptions. Live selection follows the subscription-first and metered-price rules in S51.

## Tests

- A new measurement test covers two metered targets, a subscription target, insufficient samples, a target with no verified slices, missing costs, and the configured time window. Existing `scheduler/router.test.sh` and `scheduler/routing_stats.test.sh` assertions remain intact.
- Add a new README wording case for the read-only report and its settings. No existing frozen tests or fixtures change.

## Changes

1. Use the owner's `MEASURED_MIN_RUNS` and `MEASURED_WINDOW_DAYS` settings in the report, with defaults of 5 runs and 28 days. Include the role, rung, target, known settled USD, sample counts and observation window. Use estimated comparisons only where cost inputs support them. *S35-AC-1.*
2. Present measured metered targets by known effective cost per verified slice with coverage counts. Show insufficient samples, unknown costs and no verified slices explicitly. Present subscription observations and token use without imputing a USD charge. *S35-AC-2, S35-AC-3.*
3. Keep the report read-only. Live route selection has the same input set, ordering and claims before and after a report. *S35-AC-4.*
4. Include input and output counts with the figures and document settings, defaults and cost basis. *S35-AC-5, S35-AC-6.*

## Gate

- **S35-AC-1** — The report uses its configured minimum and recent window, has deterministic defaults, and reports invalid settings. *Verify:* new measurement cases and README wording check.
- **S35-AC-2** — Finite metered figures sort by effective cost in the report, with explicit sample and coverage counts. Insufficient data and no verified slices are recognizable. *Verify:* measurement cases.
- **S35-AC-3** — The report carries subscription tokens and window use independently of metered USD. *Verify:* subscription and expired-window fixtures.
- **S35-AC-4** — Admission order and capacity claims are the same regardless of the measurement outcome. The report makes no claim and changes no effective configuration or route state. *Verify:* route and report fixtures.
- **S35-AC-5** — The text output and JSON carry normalized input and output token counts with unknowns distinguished. *Verify:* measurement fixtures and C05 regression.
- **S35-AC-6** — The README names the report, its settings and cost basis. *Verify:* wording check.

## Risks

- Small samples or shared slice credit can make a target appear more effective than it will be on later work. Counts and window dates let the owner judge that evidence.
