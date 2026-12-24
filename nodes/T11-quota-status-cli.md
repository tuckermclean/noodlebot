# T11 — quota-status-cli

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T10, M01 | none | S |

**Owns:** the read-only quota output in `scheduler/capacity.py`, its rendering in `scheduler/loops.sh status`, the CLI usage in `README.md`, and focused offline status tests and fixtures with their Makefile entries.
**Resolves:** #426, #440

## Purpose

The capacity CLI and `loops.sh status` show the persisted quota and admission hold for each pool. An operator can tell which window holds a pool and how old its observation is, including for a pool that has never started a session.

## Tests

- A capacity CLI test uses a fixture with the converted single pool, a multi-pool configuration, a pool in the effective configuration with no ledger entry, and metered, stale and unknown pools.
- A `loops.sh status` command test exercises the rendering of fixture capacity output with no live loop or provider. It checks that pool rows and existing loop status both appear.
- Add coverage in new focused status test files and fixtures. Existing frozen status and spend tests keep their current assertions.

## Changes

1. Provide read-only quota output through `capacity.py` for every pool in the effective configuration, including configured subscription and metered pools and pools without observations. For each window show scope, utilization, reset and observation age where recorded. Show published model limits separately from observed use. Identify missing, stale, expired and unsupported quota and give each pool's current hold reason, if any, using the same policy as admission. Preserve the metered spend reporting. Document the CLI and keep the quota query free of provider calls, model turns, claims and state writes. *T11-AC-1.*
2. Use the capacity output in `loops.sh status` so the same pool, window, age and hold information is readable from the operator's status command alongside the loop summaries. Show unavailable values explicitly even when a pool has no ledger entry. *T11-AC-2.*

## Gate

- **T11-AC-1** — Capacity status includes every effective pool and prints each window's utilization, reset and age where available, with the same hold reason as the admission evaluator. A pool with missing data is still listed. Monthly and model-scoped rows show the same scope and hold reason as admission. Published model dollar equivalents are shown as limits. Metered information remains available. The command makes no provider call and changes no ledger or claims. *Verify:* fixture-driven capacity CLI test with a controlled clock.
- **T11-AC-2** — `loops.sh status` renders the pool and window details, reading age and hold reason for multi-pool and converted single-pool installations alongside the existing loop summaries. *Verify:* command test with fixture capacity output.

## Risks

- A status process may have a different shell environment from the running loops. Reports must use the effective pool configuration and settings of the loops they describe to keep their hold reasons accurate.
