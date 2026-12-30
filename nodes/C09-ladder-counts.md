# C09 — ladder-counts

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C07 | W12 | M |

**Owns:** The shared counting functions and command in `scheduler/attempt_stats.py`, `scheduler/attempt-stats-c09.test.sh`, fixtures, its Makefile entry and the command's README.md text.
**Resolves:** #296

## Purpose

Measure work separately from provider retries across every pool. Give the site daily additive counters without requiring history recovery or a socket.

## Tests

- Fixed-clock unit fixtures include a five-step ladder, difficult fallback, a longer ladder, reviewed retries, interrupted work, legacy 1–4 runs and a slice crossing midnight. Compare hand-counted range results to sums of daily counts.
- Keep C04's command, v1 stats function and Monday report contracts and regression tests. Provide extended figures separately for consumers needing the full ladder.

## Changes

1. Expose full counts via an explicit CLI option in text and JSON and a shared daily reader. Group by canonical repository, role, actual model and pool with totals. Use C04 ownership and inclusive local days. Attribute launches to start day, judgments to the producing attempt's start and slices to last run day using complete histories before filtering. Retain unknown dimensions, count undated evidence separately and deduplicate proven identities. *C09-AC-1.*
2. Count a reviewer decision on its own role and link it to the exact reviewed attempt without inferring an implementer verdict. Count every recorded positive attempt number and difficult fallback distinctly, including reach and stop counts. Count judgments once per logical work attempt on its deciding model and pool. Show passes, gate failures, review rejections, abandonment, tester outcomes and review verdicts with linked change requests per reviewed model. Count route retries, refusals, interrupted launches and missing verdicts apart. Keep explicit denominators and overall counts independent of overlapping dimensions. *C09-AC-2.*
3. Carry known usage and costs for each launch once including failed routes and reviews, with unknown counts, historical and metered bases and subscription coverage separate. Preserve C04 completed-slice attribution and exclude incomplete costs from its mean. Return latest evidenced activity and counts of missing or conflicting evidence per eligible repository for coverage. *C09-AC-3.*

## Gate

- **C09-AC-1** — A cross-day slice counts once, filtered sums equal the full range and no ambiguous owner contributes. Missing dates stay outside dated totals. The existing v1 shape and overview still pass *Verify:* sh scheduler/attempt-stats-c09.test.sh and sh scheduler/report-c04.test.sh.
- **C09-AC-2** — A recorded five-attempt failure followed by a successful difficult fallback shows five ordinary failures and one fallback pass. A refusal then a retry on another model adds one retry and one work verdict. Attempts five, six and difficult remain distinct, each reason and review reconciles to expected counts and an unjudged exit contributes no pass or work failure *Verify:* sh scheduler/attempt-stats-c09.test.sh.
- **C09-AC-3** — The mixed fixture reconciles launch totals and completed slice costs without inventing zeroes, double charging or dating old unmatched rows. Empty, reviewer-only and partially observed inputs remain distinguishable *Verify:* sh scheduler/attempt-stats-c09.test.sh.

## Risks

- Filtering before linking drops earlier spend. A fallback can share a number with an ordinary rung, so keep the explicit fallback distinction.
