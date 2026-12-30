# C06 — target-accounting

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S50, C03, T08 | C07, S52 | M |

**Owns:** normalized token extraction and result billing in the harness backends and shared harness interface, run accounting and display in `scheduler/capacity.py`, `scheduler/role_runs.py`, `scheduler/report.py` and `scheduler/status.sh`, and the focused tests and fixtures.
**Resolves:** #440

## Purpose

A target run carries billing evidence usable by the monthly and pool spend checks and by operator reports. The result records the target's price at admission so revising a price later leaves settled spend and historical reports reproducible.

## Tests

- Add accounting fixtures for ordinary and cached input, output, repeated events, a partial failed run, missing or ambiguous counts, and a subscription with available and unavailable window observations.
- Extend the cost assertions in `scheduler/role_runs.test.sh` and `scheduler/harness-c02.test.sh` with target-priced counterparts. The old dispatch assertions remain until S52 removes in-harness dispatch. `scheduler/capacity-t08.test.sh`, `scheduler/capacity-t08-month.test.sh`, `scheduler/report-t08.test.sh` and `scheduler/status-t08.test.sh` retain their existing assertions.

## Changes

1. Normalize tokens into disjoint billable buckets. Compute decimal USD for a metered target from the immutable rate card at admission, including configured caching rates. Mark unsettled or unknown values with a reason and retain conservative reservations under the existing ledger policy. Keep provider-reported charges as separate evidence when available. *C06-AC-1.*
2. Settle every started target attempt idempotently, including failed, resumed and sideways attempts with usage. Reports identify each run's target, metered cost and basis, or subscription windows and observation age. Label window readings as shared pool observations. If the provider reports no per-run allowance delta, record that it is unavailable. Preserve historical totals and distinguish them from new target-priced entries. *C06-AC-2, C06-AC-3.*

## Gate

- **C06-AC-1** — Given a known target rate card and complete billable counts the settled value equals the fixture's amount. Replayed totals cannot double count cache or turns. Absent billable evidence leaves spend unknown and cannot release its reservation as zero. *Verify:* offline accounting and T08 regression cases.
- **C06-AC-2** — Starting a session snapshots price, subsequent edits affect future admissions only, and repeated settlement including after a resume is idempotent across the pool and UTC monthly ledger. *Verify:* result and ledger tests with a controlled clock.
- **C06-AC-3** — A subscription shows the observed windows and age or the unavailable state, and new and historical runs stay distinguishable in the report. *Verify:* role-run and operator report fixtures.

## Risks

- The providers may report tokens at different granularities. A total that includes cached tokens needs normalization before rating each bucket.
