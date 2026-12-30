# C10 — ladder-outcomes

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C05, S59 | none | M |

**Owns:** implementation evidence in scheduler/role_runs.py and node dispatch instructions, ladder reporting in scheduler/routing_stats.py, README.md, new ledger fixtures and tests with Makefile entries.
**Resolves:** #414

## Purpose

The owner can compare time and usage through independently verified GREEN across whole slices and see which candidates solve work after earlier failures.

## Tests

- New deterministic role ledger and offline report cases join fixture routes, checks and C06 settlements across refusals, restarts, failed and successful slices and incomplete historical records.
- A wording test checks the owner's comparison rule. Keep existing C05 report and API tests intact.

## Changes

1. Join slice, request, route and attempt identities to record candidate order, tried and selected targets, refusal or fallback reason, effective model and effort with observation source, independent check result and timestamps through review handoff. *C10-AC-1.*
2. Add a read-only ladder report option to the C05 command in text and JSON. Group by ladder configuration, rung and target with prior outcomes. Document comparing matched workloads starting on Haiku 5.5 Max with those offering Luna first. *C10-AC-2.*

## Gate

- **C10-AC-1** — Replayed events count once. A refused route is visible separately from failed work. A self-reported success rejected by independent verification has no GREEN credit. Missing actual effort or usage is explicitly unknown. *Verify:* role ledger fixtures with contradictory verdicts and partial observations.
- **C10-AC-2** — The report shows availability and conditional verified solves with denominators per candidate reached and attempted, unsolved counts, elapsed time from first implementation request through first verified GREEN including waits and retries, subscription window observations and settled metered USD separately including failed starts with charges. A fixture where Luna wins some slices but raises overall time and spend shows the full cohort totals. README retains Luna only with measured overall time or cost improvement over Haiku and directs ordering review by solve rates, subscription use and verified availability. *Verify:* offline fixture totals, unchanged routing state and README sentence check.

## Risks

- Harder slices reach later targets. Show sample counts and prior failures so the owner can interpret conditional rates.
- Shared subscription windows include unrelated work. Label observed usage separately from attributable tokens.
