# D32 — remaining-ci-waits

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D03, S12, T05, M06, D31 | D33, D39 | M |

**Owns:** the waits and necessary setup of the named checks in `scheduler/loop-s12.test.sh`, `scheduler/loop-t05*.test.sh`, `scheduler/loop.test.sh` and `scheduler/loop-m06-hold.test.sh`; environment isolation in `scheduler/loop-m06-hold.test.sh` and `scheduler/loop-s20.test.sh`; only the helpers those checks need in `scheduler/testdata/lib/`; the deferred-end re-fetch in `scheduler/loop.sh`; the diagnosis and run records in the PR.
**Resolves:** #397

## Purpose
The S12 two end lines, T05-AC-8 priority starts, session-exit wake and M06-AC-4 release starts have failed in CI on changes unrelated to those checks. Each check remains meaningful under a loaded runner, and the two named test files run with inherited scheduler settings scrubbed as issue #393 records.

## Tests
- The existing cases in the named files remain the end-to-end coverage of the named checks; the deferred-end fix adds one scheduler case (`scheduler/loop-d32-deferral.test.sh`): a node session whose `session.rc` lands just after a tick's fetch marker is reported at once, not at the next poll. Record loaded base and head runs and compare their assertion names and expected outcomes.
- Exercise the two environment-isolated files with representative inherited `SCHED_*` settings and verify they also pass with those settings unset.

## Changes
1. Fetch the issue's CI logs where available and record the observed failure and cause for each named check, with up to ten loaded base runs of its file. Record unavailable logs. If a failure does not recur in the logs or the ten runs, record that outcome instead of inventing a cause. *D32-AC-1.*
2. For waits implicated by the evidence, wait for the observed condition within a bound that earlier checks cannot exhaust; do not use fixed sleeps where a condition can be observed. Preserve the wake check's requirement that a session exit wakes the loop well inside its 30-second poll: when the running pass defers a node session's end because its `session.rc` is newer than the tick's fetch marker, the tick skips its pause and runs once more, so the end is judged with lists fetched after it. Scrub inherited `SCHED_*` settings from the S20 and M06 files as the S19 files do. *D32-AC-2, D32-AC-3.*
3. Record ten consecutive loaded head runs of each changed file, the quick gate and CI. List every changed frozen line with its base location, before and after, and ask for the owner's approval; preserve every assertion, expected value, order and count. *D32-AC-2, D32-AC-3.*

## Gate
- **D32-AC-1** — The PR records each named CI failure's available log and the observed cause from it or up to ten loaded base runs per affected file; if no failure is observed, it records the ten runs and unavailable logs instead. *Verify:* reviewer checks the recorded logs, runs and diagnosis.
- **D32-AC-2** — Each evidenced timing failure's check waits for its condition under a bound not consumed by preceding checks, and the wake check retains its timing assertion. Ten consecutive loaded head runs of each changed file pass, the quick gate passes, and the PR CI passes. *Verify:* reviewer checks the diff and recorded runs; the PR records the CI run URL.
- **D32-AC-3** — The named assertions retain their expected values, patterns, order and counts; S20 and M06 files pass with representative inherited scheduler variables and with them unset. The PR lists every changed frozen line with base location and before and after for the owner's approval. *Verify:* compare the base and head assertion lines and run both files under both environments; reviewer checks the frozen-line list.

## Risks
- An unrelated failure in a changed file can obstruct loaded-run evidence; record it and seek the owner's decision rather than weaken its check.
- A loaded run cannot cover every runner load; its configuration and results give the evidence's limit.
