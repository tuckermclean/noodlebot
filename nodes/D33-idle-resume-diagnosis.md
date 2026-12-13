# D33 — idle-resume-diagnosis

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S28, D32 | none | M |

**Owns:** the `idle_nofresh` diagnostic and its setup in `scheduler/loop-s28b.test.sh`; the implicated idle-resume path in `scheduler/loop.sh` and its directly needed helpers or tests, only if diagnosis identifies a loop cause; the diagnosis and run records in the PR.
**Resolves:** #406

## Purpose
The S28 idle-resume check reports whether the first N01 harness line, the preceding Codex exec count, or the FAILED snapshot caused it to fail. Its intermittent failure on main is investigated and an evidenced cause in the loop or test is corrected while retaining the assertion.

## Tests
- `scheduler/loop-s28b.test.sh` remains the end-to-end coverage: its three conditions, expected values, check order and count remain intact. The diagnostic identifies each failed condition, including multiple failures; verify each by a controlled run of the diagnostic with the corresponding input, without weakening the real check.
- If the evidence identifies a loop defect, add a focused deterministic regression test for the implicated behavior where feasible; the existing end-to-end case covers the wiring. Record the loaded runs and CI below.

## Changes
1. Make a failure of `idle_nofresh` report each failed condition and its observed value while retaining its success and failure semantics. Before changing any frozen test line, obtain the owner's approval for the concrete proposed changes. *D33-AC-1.*
2. Record the available CI log for run 49062703396 and any later relevant runs, and up to ten loaded runs of the base test using a documented load and capturing the three observed values at the first resume. Identify the cause from the evidence, or record ten runs without reproduction and any unavailable logs without guessing a cause. *D33-AC-2.*
3. If the cause is in the loop, correct the implicated loop behavior; if in the test, make a narrow correction that preserves the assertion. Obtain owner approval before any frozen-line change, listing the proposed lines and before and after. Record ten consecutive loaded head runs, the quick gate and PR CI; if diagnosis does not reproduce the failure, record the ten runs and leave the cause unclaimed. *D33-AC-2, D33-AC-3.*

## Gate
- **D33-AC-1** — A failing `idle_nofresh` identifies each of the first-line, Codex exec and FAILED conditions that failed with its observed value; the original three requirements, check order and count are preserved. *Verify:* controlled diagnostic cases for each condition and combinations, and comparison with the base assertion.
- **D33-AC-2** — The PR records the available CI evidence and a cause supported by CI or loaded runs, or records ten loaded runs with no reproduction and unavailable logs. Any evidenced loop or test cause is corrected without weakening the check. *Verify:* reviewer checks the logs, diagnosis, correction and regression evidence, or the ten-run no-reproduction record.
- **D33-AC-3** — Ten consecutive loaded head runs of `scheduler/loop-s28b.test.sh`, the quick gate and PR CI pass; the PR records their configuration and results and lists each changed frozen line with its base location and before and after, with owner approval obtained before the change. *Verify:* reviewer checks the run records, frozen-line list and approval; the PR records the CI run URL.

## Risks
- A loaded run may not reproduce a CI-only race; the recorded no-reproduction path avoids inventing a cause.
- Another failure or runner load may obstruct the evidence; record it and seek the owner's decision instead of weakening the check.
